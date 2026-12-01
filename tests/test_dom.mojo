"""Tests for Layer 2: zero-cost typed HTML5 element, attribute, and control combinators."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    Element,
    NoAttrs,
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
    referrer_policy,
    render_to_string,
    sattr,
    sdata,
    sflag,
    shx,
    void,
    when,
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
