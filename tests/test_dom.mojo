"""Tests for Layer 2: zero-cost typed HTML5 element, attribute, and control combinators."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    Dir,
    Element,
    InputType,
    LinkTarget,
    NoAttrs,
    Render,
    aria_live,
    attr,
    attrs,
    button_type,
    cls,
    crossorigin,
    custom_attr,
    custom_el,
    data,
    decoding,
    dir_,
    doctype,
    each,
    either,
    el,
    flag,
    fragment,
    http_method,
    hx,
    id,
    input_type,
    link_target,
    loading,
    opt_attr,
    raw_static,
    referrer_policy,
    render_to_string,
    sattr,
    sdata,
    sflag,
    shx,
    void,
    when,
)
from moud.core import borrow
from moud.dom import (
    aria,
    aria_current,
    classes,
    cls_if,
    dir,
    each_el,
    either_lazy,
    enctype,
    fetch_priority,
    opt_custom_attr,
    opt_data,
    opt_hx,
    popover_mode,
    preload,
    saria,
    scustom_attr,
    svg_attr,
    svg_el,
    svg_sattr,
    th_scope,
    when_lazy,
    when_some,
)
from moud.stream import AnyStream, each_stream, stream_node
from moud.vocab import (
    AriaCurrent,
    EncType,
    FetchPriority,
    PopoverMode,
    PreloadMode,
    ThScope,
)


def test_static_folding_and_void_elements() raises:
    var a = attrs(
        id["hero"](),
        cls["card flex"](),
        sdata["role", "admin"](),
        sflag[.hidden](),
    )
    # Verify all static attrs folded into a single comptime `.rodata` string!
    assert_false(type_of(a).has_dynamic)
    assert_equal(
        type_of(a).folded_static_html,
        ' id="hero" class="card flex" data-role="admin" hidden',
    )

    var node = el[.article](a^, el[.h2]("Title & <More>"), void[.br]())
    assert_equal(
        render_to_string(node).html,
        (
            '<article id="hero" class="card flex" data-role="admin"'
            " hidden><h2>Title &amp; &lt;More&gt;</h2><br></article>"
        ),
    )


def test_constrained_enum_attributes() raises:
    var form = el[.form](
        attrs(http_method[.post](), sattr[.action, "/submit"]()),
        void[.input](
            attrs(
                input_type[.email](),
                sattr[.name, "email"](),
                sflag[.required](),
            )
        ),
        void[.img](
            attrs(
                sattr[.src, "/logo.png"](),
                sattr[.alt, 'A "Logo"'](),
                loading[.lazy](),
                decoding[.async_](),
                crossorigin[.anonymous](),
                referrer_policy[.no_referrer](),
            )
        ),
        el[.a](
            attrs(
                sattr[.href, "https://mojolang.org"](), link_target[.blank]()
            ),
            "Docs",
        ),
        el[.button](attrs(button_type[.submit]()), "Send"),
        el[.div](attrs(dir_[.ltr](), aria_live[.polite]()), "Ready"),
    )
    assert_equal(
        render_to_string(form).html,
        (
            '<form method="post" action="/submit"><input type="email"'
            ' name="email" required><img src="/logo.png" alt="A'
            ' &quot;Logo&quot;" loading="lazy" decoding="async"'
            ' crossorigin="anonymous" referrerpolicy="no-referrer"><a'
            ' href="https://mojolang.org" target="_blank">Docs</a><button'
            ' type="submit">Send</button><div dir="ltr"'
            ' aria-live="polite">Ready</div></form>'
        ),
    )


def test_dynamic_and_optional_attributes() raises:
    var url = String('/search?q="a"&b=1')
    var title_some: Optional[String] = String("Go <now>")
    var title_none: Optional[String] = None
    var disabled_on = True
    var disabled_off = False

    var a1 = el[.a](
        attrs(
            cls["link"](),
            attr[.href](url^),
            opt_attr[.title](title_some^),
            data["id"](42),
            hx["get"](String("/items")),
            shx["swap", "outerHTML"](),
            custom_attr["x-state"](String("open")),
        ),
        "Click",
    )
    assert_true(type_of(a1.attrs).has_dynamic)
    assert_equal(
        render_to_string(a1).html,
        (
            '<a class="link" hx-swap="outerHTML"'
            ' href="/search?q=&quot;a&quot;&amp;b=1" title="Go &lt;now&gt;"'
            ' data-id="42" hx-get="/items" x-state="open">Click</a>'
        ),
    )

    var b1 = el[.button](
        attrs(opt_attr[.title](title_none^), flag[.disabled](disabled_on)),
        "Off",
    )
    assert_equal(render_to_string(b1).html, "<button disabled>Off</button>")

    var b2 = el[.button](attrs(flag[.disabled](disabled_off)), "On")
    assert_equal(render_to_string(b2).html, "<button>On</button>")


def test_custom_web_component_and_raw_text() raises:
    var comp = custom_el["my-card"](attrs(cls["elevated"]()), el[.span]("Body"))
    assert_equal(
        render_to_string(comp).html,
        '<my-card class="elevated"><span>Body</span></my-card>',
    )

    var js = el[.script](String("const x = '</script>';"))
    assert_equal(
        render_to_string(js).html,
        "<script>const x = '<\\/script>';</script>",
    )


def test_control_flow_combinators() raises:
    var items = [String("Ada"), String("Grace <H>"), String("Linus")]

    def render_item(name: String) -> Element[.li, NoAttrs, String]:
        return el[.li](name.copy())

    var page = fragment(
        doctype(),
        el[.main](
            when(True, el[.h1]("Team")),
            when(False, el[.p]("Hidden")),
            either(True, el[.p]("Active"), el[.span]("Inactive")),
            either(False, el[.p]("Active"), el[.span]("Inactive")),
            el[.ul](each(Span(items), render_item)),
        ),
    )
    assert_equal(
        render_to_string(page).html,
        (
            "<!DOCTYPE html><main>"
            "<h1>Team</h1>"
            "<p>Active</p>"
            "<span>Inactive</span>"
            "<ul><li>Ada</li><li>Grace &lt;H&gt;</li><li>Linus</li></ul>"
            "</main>"
        ),
    )


struct _DomCard(Copyable, Movable, Render):
    var label: String
    var copies: Int

    def __init__(out self, var label: String):
        self.label = label^
        self.copies = 0

    def __init__(out self, *, copy: Self):
        self.label = copy.label
        self.copies = copy.copies + 1

    def render_to(self, mut writer: Some[Writer]):
        writer.write('<span data-c="', self.copies, '">', self.label, "</span>")


def test_single_attr_nested_packs_and_unified_overloads() raises:
    # Single attribute directly without attrs(...)
    var single = el[.div](cls["card"](), "hello")
    assert_equal(render_to_string(single).html, '<div class="card">hello</div>')
    assert_equal(
        render_to_string(void[.input](input_type[.email]())).html,
        '<input type="email">',
    )
    assert_equal(
        render_to_string(custom_el["my-pill"](cls["pill"](), "ok")).html,
        '<my-pill class="pill">ok</my-pill>',
    )

    # Nested AttrPack folding into .rodata
    var base = attrs(id["hero"](), data["role", "admin"]())
    var merged = attrs(cls["card"](), base^, flag[.hidden]())
    assert_false(type_of(merged).has_dynamic)
    assert_equal(
        type_of(merged).folded_static_html,
        ' class="card" id="hero" data-role="admin" hidden',
    )
    assert_equal(
        render_to_string(el[.div](merged^, "ok")).html,
        '<div class="card" id="hero" data-role="admin" hidden>ok</div>',
    )

    # Unified static + dynamic overloads & new helpers
    var dyn_cls = String("extra")
    var dyn_id = String("u1")
    var opt_some: Optional[String] = String("yes")
    var opt_none: Optional[String] = None
    var node = el[.a](
        attrs(
            attr[.href, "/home"](),
            cls(dyn_cls),
            id(dyn_id),
            hx["swap", "outerHTML"](),
            aria["label", "Go Home"](),
            saria["atomic", "true"](),
            scustom_attr["x-init", "ok"](),
            opt_attr[.title](None),
            opt_data["tag"](opt_some^),
            opt_hx["vals"](opt_none^),
            opt_custom_attr["x-opt"](Optional[String](String("v"))),
        ),
        "Home",
    )
    assert_equal(
        render_to_string(node).html,
        (
            '<a href="/home" hx-swap="outerHTML" aria-label="Go Home"'
            ' aria-atomic="true" x-init="ok" class="extra" id="u1"'
            ' data-tag="yes" x-opt="v">Home</a>'
        ),
    )


def test_classes_tailwind_and_runtime_constrained_enums() raises:
    # Zero-alloc dynamic/conditional class list + Tailwind escaping
    var dyn_extra = String("shadow-sm")
    var opt_cls: Optional[String] = String("ring-2")
    var opt_none: Optional[String] = None
    var btn = el[.button](
        classes(
            "btn",
            cls_if(True, "active"),
            cls_if(False, "hidden"),
            cls_if(True, "[&>svg]:w-4"),
            StringSpan(dyn_extra),
            opt_cls^,
            opt_none^,
            String(""),
        ),
        "Save",
    )
    assert_equal(
        render_to_string(btn).html,
        (
            '<button class="btn active [&amp;&gt;svg]:w-4 shadow-sm'
            ' ring-2">Save</button>'
        ),
    )

    # All-inactive classes() omits class="..." completely
    var plain = el[.div](
        classes(cls_if(False, "a"), Optional[String](None)), "x"
    )
    assert_equal(render_to_string(plain).html, "<div>x</div>")

    # Tailwind in static cls[...]
    var tw = el[.div](cls["[&>svg]:w-4 before:content-['*']"](), "tw")
    assert_equal(
        render_to_string(tw).html,
        '<div class="[&amp;&gt;svg]:w-4 before:content-[&#39;*&#39;]">tw</div>',
    )

    # Runtime constrained enums + 6 new constrained enums
    var kind = InputType.datetime_local
    var tgt = LinkTarget.blank
    var d = Dir.rtl
    var enc = EncType.multipart
    var ac = AriaCurrent.true
    var form = el[.form](
        attrs(enctype(enc), dir(d), popover_mode[.manual]()),
        void[.input](input_type(kind)),
        el[.a](attrs(link_target(tgt), aria_current(ac)), "Go"),
        el[.th](th_scope[.col](), "Name"),
        el[.video](attrs(preload[.metadata](), fetch_priority[.high]())),
    )
    assert_equal(
        render_to_string(form).html,
        (
            '<form popover="manual" enctype="multipart/form-data" dir="rtl">'
            '<input type="datetime-local">'
            '<a target="_blank" aria-current="true">Go</a>'
            '<th scope="col">Name</th>'
            '<video preload="metadata" fetchpriority="high"></video>'
            "</form>"
        ),
    )


def test_inline_svg_and_raw_text_script() raises:
    var stroke_w = 2
    var icon = el[.svg](
        attrs(
            svg_sattr[.xmlns, "http://www.w3.org/2000/svg"](),
            svg_sattr[.view_box, "0 0 24 24"](),
            cls["w-5 h-5"](),
        ),
        svg_el[.g](
            svg_attr[.stroke_width](stroke_w),
            svg_el[.path](svg_sattr[.d, "M0 0 L24 24"]()),
        ),
    )
    assert_equal(
        render_to_string(icon).html,
        (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"'
            ' class="w-5 h-5"><g stroke-width="2">'
            '<path d="M0 0 L24 24"></path></g></svg>'
        ),
    )

    # Raw-text <script>: Optional(None) -> empty, split </script> guarded, JS regex preserved
    var none_js: Optional[String] = None
    assert_equal(
        render_to_string(el[.script](none_js^)).html, "<script></script>"
    )
    assert_equal(
        render_to_string(
            el[.script]("const s = '<", "/script>'; a < /re/;")
        ).html,
        "<script>const s = '<\\/script>'; a < /re/;</script>",
    )
    assert_equal(
        render_to_string(
            el[.script](when(True, raw_static("if (a < b) '<!--';")))
        ).html,
        "<script>if (a < b) '<\\!--';</script>",
    )


def test_zero_copy_each_lazy_and_stream_bridge() raises:
    # Monomorphized zero-callback each(List) with 0 copies
    var cards = [_DomCard(String("A")), _DomCard(String("B"))]
    assert_equal(
        render_to_string(el[.div](each(cards))).html,
        '<div><span data-c="0">A</span><span data-c="0">B</span></div>',
    )

    # Zero-callback each_el[.li](List) and each_el[.li](attrs, List)
    var tags = [String("Mojo"), String("HTML & 5")]
    assert_equal(
        render_to_string(el[.ul](each_el[.li](cls["tag"](), tags))).html,
        '<ul><li class="tag">Mojo</li><li class="tag">HTML &amp; 5</li></ul>',
    )

    # Lazy conditionals: untaken branches never run
    var calls_a = 0
    var calls_b = 0

    def expensive_a() {mut calls_a} -> Element[.p, NoAttrs, String]:
        calls_a += 1
        return el[.p]("A")

    def expensive_b() {mut calls_b} -> Element[.span, NoAttrs, String]:
        calls_b += 1
        return el[.span]("B")

    assert_equal(render_to_string(when_lazy(False, expensive_a)).html, "")
    assert_equal(calls_a, 0)
    assert_equal(
        render_to_string(either_lazy(False, expensive_a, expensive_b)).html,
        "<span>B</span>",
    )
    assert_equal(calls_a, 0)
    assert_equal(calls_b, 1)

    var opt_none: Optional[_DomCard] = None
    var opt_some: Optional[_DomCard] = _DomCard(String("VIP"))

    def show_card(c: _DomCard) -> Element[.div, NoAttrs, String]:
        return el[.div](String(t"{c.label}:{c.copies}"))

    assert_equal(render_to_string(when_some(opt_none, show_card)).html, "")
    assert_equal(
        render_to_string(when_some(opt_some, show_card)).html,
        "<div>VIP:0</div>",
    )

    # Opt-in stream_node & each_stream bridge
    var active = String("Mojo")

    def render_tag(tag: String, mut s: AnyStream) {imm active}:
        if tag == active:
            s.el[.li](cls["active"](), tag)
        else:
            s.el[.li](tag)

    assert_equal(
        render_to_string(el[.ul](each_stream(tags, render_tag))).html,
        '<ul><li class="active">Mojo</li><li>HTML &amp; 5</li></ul>',
    )

    def render_block(mut s: AnyStream) {imm active}:
        with s.open[.section](cls["s"]()) as sec:
            sec.el[.p](active)

    assert_equal(
        render_to_string(el[.main](stream_node(render_block))).html,
        '<main><section class="s"><p>Mojo</p></section></main>',
    )

    # Improved static_size_hint for text children & When
    var h1 = el[.h1]("Title")
    assert_true(type_of(h1).static_size_hint > 9)
    assert_equal(render_to_string(h1).html, "<h1>Title</h1>")
    var w = when(True, el[.p]("Body"))
    assert_true(type_of(w).static_size_hint > 7)
    assert_equal(render_to_string(w).html, "<p>Body</p>")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
