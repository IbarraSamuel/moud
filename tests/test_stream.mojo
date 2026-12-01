"""Tests for Layer 2b: linear RAII `with`-block streaming HTML builder."""

from std.testing import TestSuite, assert_equal

from moud import (
    attr,
    attrs,
    cls,
    html_stream,
    id,
    input_type,
    sflag,
)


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
