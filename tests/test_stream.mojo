"""Tests for Layer 2b: linear RAII `with`-block streaming HTML builder."""

from std.testing import TestSuite, assert_equal, assert_raises

from moud import (
    attr,
    attrs,
    cls,
    el,
    html_stream,
    id,
    input_type,
    raw_static,
    sflag,
)
from moud.dom import svg_sattr


def test_streaming_nested_with_blocks() raises:
    var out = String()
    var doc = html_stream(out)
    doc.doctype()
    with doc.open[.html]() as html_el:
        with html_el.open[.body](attrs(cls["page"]())) as body:
            body.el[.h1](attrs(id["title"]()), "Hello <Stream>")
            body.void[.hr]()
            with body.open[.ul]() as ul:
                var names = [String("One"), String("Two & Three")]
                for name in names:
                    ul.el[.li](name)
            body.void[.input](attrs(input_type[.text](), sflag[.required]()))
            body.raw("<!-- ok -->")

    assert_equal(
        out,
        (
            '<!DOCTYPE html><html><body class="page">'
            '<h1 id="title">Hello &lt;Stream&gt;</h1>'
            "<hr>"
            "<ul><li>One</li><li>Two &amp; Three</li></ul>"
            '<input type="text" required>'
            "<!-- ok -->"
            "</body></html>"
        ),
    )


def _early_return_helper(mut out: String, stop_early: Bool):
    var doc = html_stream(out)
    with doc.open[.div](attrs(cls["box"]())) as box:
        box.el[.p]("First")
        if stop_early:
            return
        box.el[.p]("Second")


def test_streaming_raii_closes_on_early_return() raises:
    var out = String()
    _early_return_helper(out, True)
    assert_equal(out, '<div class="box"><p>First</p></div>')


def test_streaming_dynamic_attrs() raises:
    var out = String()
    var doc = html_stream(out)
    var href = String("/a?x=1&y=2")
    with doc.open[.a](attrs(cls["btn"](), attr[.href](href^))) as a:
        a.text("Go")
    assert_equal(out, '<a class="btn" href="/a?x=1&amp;y=2">Go</a>')


def _raising_stream_helper(mut out: String) raises:
    var doc = html_stream(out)
    with doc.open[.div](cls["err"]()) as box:
        box.el[.p]("before")
        raise Error("boom")


def test_streaming_raii_closes_on_raise() raises:
    var out = String()
    with assert_raises[Error]():
        _raising_stream_helper(out)
    assert_equal(out, '<div class="err"><p>before</p></div>')


def test_streaming_raw_text_render_comment_custom_and_svg() raises:
    var out = String()
    var doc = html_stream(out)
    doc.comment[" header "]()
    # Single-attr shorthand on open, el, void
    with doc.open[.section](cls["sec"]()) as sec:
        # Clear .render() API for Layer 2 Render nodes
        sec.render(el[.h2](cls["t"](), "Card & Co"))
        sec.text("Plain <text>")
        # Raw-text <script> & <style>: valid JS preserved, breakouts guarded!
        sec.el[.script]("if (a < b && c > d) alert('hi');")
        sec.el[.script](raw_static("const s = '</script><!--';"))
        sec.el[.script]("const split = '<", "/script>';")
        sec.el[.style]("/* </STYLE> */ a > b")
        # Custom Web Component open & el
        with sec.custom_open["my-card"](cls["elevated"]()) as card:
            card.custom_el["my-badge"](cls["pill"](), "Live")
        # Inline SVG streaming
        with sec.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
            svg.svg_el[.path](svg_sattr[.d, "M0 0"]())

    assert_equal(
        out,
        (
            '<!-- header --><section class="sec"><h2 class="t">Card &amp;'
            " Co</h2>Plain &lt;text&gt;<script>if (a < b && c > d)"
            " alert('hi');</script><script>const s ="
            " '<\\/script><\\!--';</script><script>const split ="
            " '<\\/script>';</script><style>/* \\3c /STYLE> */ a >"
            ' b</style><my-card class="elevated"><my-badge'
            ' class="pill">Live</my-badge></my-card><svg viewBox="0 0 24'
            ' 24"><path d="M0 0"></path></svg></section>'
        ),
    )


def _early_return_svg_helper(mut out: String, stop_early: Bool):
    var doc = html_stream(out)
    with doc.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
        with svg.svg_open[.g](svg_sattr[.fill, "none"]()) as grp:
            grp.svg_el[.path](svg_sattr[.d, "M0 0"]())
            if stop_early:
                return
            grp.svg_el[.circle](svg_sattr[.r, "4"]())


def test_streaming_svg_open_raii() raises:
    var out = String()
    var doc = html_stream(out)
    with doc.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
        with svg.svg_open[.defs]() as defs:
            with defs.svg_open[.linear_gradient](attrs(id["g1"]())) as grad:
                grad.svg_el[.stop](svg_sattr[.offset, "0%"]())
        with svg.svg_open[.g](svg_sattr[.fill, "none"]()) as grp:
            grp.svg_el[.path](svg_sattr[.d, "M0 0"]())

    assert_equal(
        out,
        (
            '<svg viewBox="0 0 24 24">'
            '<defs><linearGradient id="g1"><stop offset="0%"></stop>'
            "</linearGradient></defs>"
            '<g fill="none"><path d="M0 0"></path></g>'
            "</svg>"
        ),
    )

    var early_out = String()
    _early_return_svg_helper(early_out, True)
    assert_equal(
        early_out,
        (
            '<svg viewBox="0 0 24 24"><g fill="none"><path d="M0'
            ' 0"></path></g></svg>'
        ),
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
