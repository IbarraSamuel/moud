"""Tests for Layer 1: SIMD escaping, RawTextWriter, Render dispatch, Either, and Fragment."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    Either,
    EscapingWriter,
    Markup,
    PreEscaped,
    RawTextWriter,
    Render,
    doctype,
    fragment,
    raw_html,
    raw_static,
    render_to_string,
)
from moud.core import (
    _DictVisit,
    _DictVisitor,
    _ItemVisitor,
    _RefVisit,
    borrow,
    comment,
    comptime_escape_raw_text,
    comptime_escape_static,
    empty,
    write_raw_text_value,
)


@fieldwise_init
struct Badge(Copyable, Movable, Render):
    comptime static_size_hint = 28

    var label: String

    def render_to(self, mut writer: Some[Writer]):
        writer.write_string(StaticString('<span class="badge">'))
        var esc = EscapingWriter(Pointer(to=writer))
        self.label.write_to(esc)
        writer.write_string(StaticString("</span>"))


def test_escaping_basic_and_xss() raises:
    var out = render_to_string(String("<script>alert(\"x\" & 'y')</script>"))
    assert_equal(
        out.html,
        "&lt;script&gt;alert(&quot;x&quot; &amp; &#39;y&#39;)&lt;/script&gt;",
    )


def test_escaping_simd_boundaries_and_utf8() raises:
    # Exercise lengths straddling SIMD chunk widths (0, 15, 16, 17, 31, 32, 33, 65)
    assert_equal(render_to_string(String("")).html, "")
    var clean_65 = String(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abc"
    )
    assert_equal(render_to_string(clean_65).html, clean_65)

    var at_16 = String("0123456789abcdef<tag>0123456789abcdef&end")
    assert_equal(
        render_to_string(at_16).html,
        "0123456789abcdef&lt;tag&gt;0123456789abcdef&amp;end",
    )

    var utf8 = String("Héllo 世界 — café & <tea>")
    assert_equal(
        render_to_string(utf8).html,
        "Héllo 世界 — café &amp; &lt;tea&gt;",
    )


def test_comptime_escaping() raises:
    comptime escaped = comptime_escape_static['A & "B" < C']()
    assert_equal(escaped, "A &amp; &quot;B&quot; &lt; C")


def test_raw_text_writer_guards_split_closing_tag() raises:
    var js_out = String()
    var js_w = RawTextWriter[.script](Pointer(to=js_out))
    js_w.write_string("const s = '<")
    js_w.write_string("/script>'; if (a < b) { }")
    js_w.flush()
    assert_equal(js_out, "const s = '<\\/script>'; if (a < b) { }")

    var css_out = String()
    var css_w = RawTextWriter[.style](Pointer(to=css_out))
    css_w.write_string("body { content: '</style>'; }")
    css_w.flush()
    assert_equal(css_out, "body { content: '\\3c /style>'; }")

    # Trailing '<' without '/' must still flush cleanly
    var trail_out = String()
    var trail_w = RawTextWriter[.script](Pointer(to=trail_out))
    trail_w.write_string("x <")
    trail_w.flush()
    assert_equal(trail_out, "x <")


def test_render_vs_writable_and_no_double_escape() raises:
    var b = Badge(String("A & B"))
    var m = render_to_string(b)
    assert_equal(m.html, '<span class="badge">A &amp; B</span>')

    # Re-rendering Markup or PreEscaped does NOT double-escape
    assert_equal(
        render_to_string(m).html, '<span class="badge">A &amp; B</span>'
    )
    assert_equal(render_to_string(raw_static("<b>ok</b>")).html, "<b>ok</b>")
    var dyn = String("<i>hi</i>")
    assert_equal(render_to_string(raw_html(dyn)).html, "<i>hi</i>")

    # Primitives auto-render via Writable
    assert_equal(render_to_string(42).html, "42")
    assert_equal(render_to_string(True).html, "True")


def test_optional_rendering() raises:
    var present: Optional[String] = String("<ok>")
    var absent: Optional[String] = None
    assert_equal(render_to_string(present).html, "&lt;ok&gt;")
    assert_equal(render_to_string(absent).html, "")

    var opt_badge: Optional[Badge] = Badge(String("VIP"))
    assert_equal(
        render_to_string(opt_badge).html,
        '<span class="badge">VIP</span>',
    )


def test_either_fragment_and_doctype() raises:
    var left_node: Either[Badge, String] = .left(Badge(String("Pro")))
    var right_node: Either[Badge, String] = .right(String("<guest>"))
    assert_equal(
        render_to_string(left_node).html,
        '<span class="badge">Pro</span>',
    )
    assert_equal(render_to_string(right_node).html, "&lt;guest&gt;")

    var frag = fragment(
        doctype(),
        raw_static("<p>"),
        String("Score: "),
        100,
        raw_static("</p>"),
    )
    assert_equal(
        render_to_string(frag).html,
        "<!DOCTYPE html><p>Score: 100</p>",
    )


struct _CopyCountNode(Copyable, Movable, Render):
    var label: String
    var copies: Int

    def __init__(out self, var label: String):
        self.label = label^
        self.copies = 0

    def __init__(out self, *, copy: Self):
        self.label = copy.label
        self.copies = copy.copies + 1

    def render_to(self, mut writer: Some[Writer]):
        writer.write(self.label, ":", self.copies)


struct _MoveOnlyItem(Movable):
    var val: Int

    def __init__(out self, val: Int):
        self.val = val


struct _TestSeqVisitor(_ItemVisitor):
    var sum: Int
    var copies: Int

    def __init__(out self):
        self.sum = 0
        self.copies = 0

    def visit[Item: AnyType](mut self, item: Item):
        comptime if Item == _MoveOnlyItem:
            self.sum += rebind[_MoveOnlyItem](item).val
        elif Item == _CopyCountNode:
            ref c = rebind[_CopyCountNode](item)
            self.sum += 1
            self.copies += c.copies


struct _TestDictVisitor(_DictVisitor):
    var count: Int
    var copies: Int

    def __init__(out self):
        self.count = 0
        self.copies = 0

    def visit_entry[K: AnyType, V: AnyType](mut self, key: K, value: V):
        self.count += 1
        comptime if V == _CopyCountNode:
            self.copies += rebind[_CopyCountNode](value).copies


def _write_unflushed_script(mut out: String):
    var rw = RawTextWriter[.script](out)
    rw.write_string("const re = a < /foo/.source; /* </* ok */ const x = '<")
    rw.write_string("/ScRiPt>'; const c = '<")
    rw.write_string("!--'; trailing </scr")


def _write_unflushed_style(mut out: String):
    var cw = RawTextWriter[.style](out)
    cw.write_string("/* </ST")
    cw.write_string("YLE> */ a < b")


def test_raw_text_writer_whatwg_deinit_and_value() raises:
    # ref[origin] constructors + auto-flush in __deinit__ without calling .flush()
    var auto_out = String()
    _write_unflushed_script(auto_out)
    assert_equal(
        auto_out,
        (
            "const re = a < /foo/.source; /* </* ok */ const x = '<\\/ScRiPt>';"
            " const c = '<\\!--'; trailing </scr"
        ),
    )

    var esc_out = String()
    var ew = EscapingWriter(esc_out)
    ew.write_string("A & <B>")
    assert_equal(esc_out, "A &amp; &lt;B&gt;")

    var css_out = String()
    _write_unflushed_style(css_out)
    assert_equal(css_out, "/* \\3c /STYLE> */ a < b")

    # comptime_escape_raw_text matches runtime RawTextWriter
    comptime js_static = comptime_escape_raw_text[.script](
        "a < /re/; '</SCRIPT><!--'"
    )
    assert_equal(js_static, "a < /re/; '<\\/SCRIPT><\\!--'")
    comptime css_static = comptime_escape_raw_text[.style]("x </Style>")
    assert_equal(css_static, "x \\3c /Style>")

    # write_raw_text_value unwraps Optional and guards PreEscaped without entity-escaping
    var raw_out = String()
    var none_js: Optional[String] = None
    var some_js: Optional[String] = String("if (a < b && c > d) '</script>';")
    write_raw_text_value[.script](none_js, raw_out)
    assert_equal(raw_out, "")
    write_raw_text_value[.script](some_js, raw_out)
    assert_equal(raw_out, "if (a < b && c > d) '<\\/script>';")

    var raw_out2 = String()
    write_raw_text_value[.script](raw_static("<!-- </script>"), raw_out2)
    assert_equal(raw_out2, "<\\!-- <\\/script>")


def test_borrow_empty_comment_either_copy_and_markup() raises:
    var node = _CopyCountNode(String("zero"))
    assert_equal(render_to_string(borrow(node)).html, "zero:0")

    var opt_node: Optional[_CopyCountNode] = _CopyCountNode(String("opt"))
    assert_equal(render_to_string(borrow(opt_node)).html, "opt:0")

    assert_equal(render_to_string(empty()).html, "")
    assert_equal(type_of(empty()).static_size_hint, 0)

    var c = comment[" hero section "]()
    assert_equal(render_to_string(c).html, "<!-- hero section -->")
    assert_equal(type_of(c).static_size_hint, 21)

    # Either conditional Copyable
    var e1: Either[Badge, String] = .left(Badge(String("Copy")))
    var e2 = e1.copy()
    assert_equal(render_to_string(e2).html, '<span class="badge">Copy</span>')

    # Markup ergonomics
    var m = render_to_string(Badge(String("Hi")))
    assert_true(m == '<span class="badge">Hi</span>')
    assert_false(m == "other")
    assert_equal(len(m), 29)
    assert_equal(m.byte_length(), 29)
    assert_true(Bool(m))
    assert_false(Bool(Markup()))
    var s = m^.into_string()
    assert_equal(s, '<span class="badge">Hi</span>')


def test_ref_visit_zero_copy_and_move_only() raises:
    var move_list = List[_MoveOnlyItem]()
    move_list.append(_MoveOnlyItem(10))
    move_list.append(_MoveOnlyItem(25))
    var v1 = _TestSeqVisitor()
    move_list._visit_items(v1)
    assert_equal(v1.sum, 35)

    var v2 = _TestSeqVisitor()
    Span(move_list)._visit_items(v2)
    assert_equal(v2.sum, 35)

    var move_arr: Array[_MoveOnlyItem, 2] = [
        _MoveOnlyItem(4),
        _MoveOnlyItem(6),
    ]
    var v3 = _TestSeqVisitor()
    move_arr._visit_items(v3)
    assert_equal(v3.sum, 10)

    var copy_list = [
        _CopyCountNode(String("a")),
        _CopyCountNode(String("b")),
    ]
    var v4 = _TestSeqVisitor()
    copy_list._visit_items(v4)
    assert_equal(v4.sum, 2)
    assert_equal(v4.copies, 0)

    var d = Dict[String, _CopyCountNode]()
    d["k1"] = _CopyCountNode(String("v1"))
    d["k2"] = _CopyCountNode(String("v2"))
    var vd = _TestDictVisitor()
    d._visit_entries(vd)
    assert_equal(vd.count, 2)
    assert_equal(vd.copies, 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
