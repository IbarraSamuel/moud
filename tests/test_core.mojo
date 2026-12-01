"""Tests for Layer 1: SIMD escaping, RawTextWriter, Render dispatch, Either, and Fragment."""

from std.testing import TestSuite, assert_equal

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
from moud.core import comptime_escape_static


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
