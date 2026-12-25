"""Zero-allocation steady-state verification across all `moud` rendering layers using `alloc_spy`."""

from std.testing import assert_equal, assert_true

from support.alloc_spy_guard import AllocSpy
from moud import (
    AnyStream,
    Attr,
    DataAttr,
    EscapingWriter,
    Field,
    FieldFormatter,
    Flatten,
    Fmt,
    Html,
    RawTextWriter,
    Render,
    Template,
    attr,
    attrs,
    borrow,
    classes,
    cls,
    cls_if,
    data,
    each_el,
    each_stream,
    el,
    flag,
    html,
    html_stream,
    id,
    opt_aria,
    opt_svg_attr,
    render_to,
    stream_node,
    svg_el,
    svg_sattr,
    table_of,
    void,
)


struct _IntFmt(FieldFormatter):
    @staticmethod
    def format_field[V: AnyType](value: V, mut writer: Some[Writer]):
        comptime assert V == Int
        writer.write(rebind[Int](value))


enum _SpyRole:
    case admin
    case user


@fieldwise_init
struct _SpyMeta(Copyable, Movable):
    @__annotation(DataAttr["env"]())
    var env: String


@__annotation(Html(.article, cls="card"))
@fieldwise_init
struct _SpyCard(Copyable, Movable, Render):
    @__annotation(Flatten())
    var meta: _SpyMeta

    @__annotation(Attr[.class_]())
    var extra_cls: Optional[String]

    @__annotation(Field(.el(.h2)))
    var title: String

    @__annotation(Field(.el(.span)), Fmt[_IntFmt]())
    var score: Int

    @__annotation(Field(.el(.ul)))
    var tags: List[String]

    @__annotation(Field(.el(.div)))
    var kv: Dict[String, Int]

    @__annotation(Field(.el(.script)))
    var js: String


@fieldwise_init
struct _SpyTplModel(Copyable, Movable):
    var role: _SpyRole
    var show: Bool
    var extra_cls: Optional[String]
    var slug: String
    var tags: List[String]
    var script_tail: String


comptime _SpyTpl = Template[
    _SpyTplModel,
    """
    section.box class?={extra_cls} {
        @match role {
            .admin { h1 { "Admin" } }
            .user { h1 { "User" } }
        }
        @if show {
            a href=("/u/" {slug}) { "Go" }
            ul {
                @for t in tags {
                    li { {t} }
                }
            }
        }
        script { "<" {script_tail} }
    }
    """,
]


@fieldwise_init
struct _SpyRow(Copyable, Movable):
    var name: String
    var val: Int


def _render_spy_span(item: String, mut s: AnyStream):
    s.el[.span](item)


def _assert_zero_alloc(
    spy: AllocSpy, label: StaticString, buf: String, expected: String
) raises:
    var tc = spy.thread_count()
    if tc != 0:
        spy.dump_recent()
        raise Error(
            String(
                "Expected 0 allocations for ",
                label,
                ", got thread_count=",
                tc,
            )
        )
    assert_equal(buf, expected)


def main() raises:
    var spy = AllocSpy()
    assert_true(spy.active)

    # 1. Positive sanity check: prove alloc_spy intercepts real heap allocations
    spy.reset()
    var probe = List[Int](capacity=64)
    for i in range(64):
        probe.append(i)
    assert_true(len(probe) == 64)
    assert_true(spy.thread_count() >= 1)
    assert_true(spy.count() >= 1)

    # Pre-build all test inputs and output buffer before steady-state checks
    var buf = String(capacity_bytes=4096)
    var clean_ascii = String(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
    )
    var dirty_html = String("A & <B> \"C\" 'D' 0123456789abcdef & end")
    var dirty_expected = String(
        "A &amp; &lt;B&gt; &quot;C&quot; &#39;D&#39; 0123456789abcdef &amp; end"
    )

    var tags: List[String] = [String("alpha"), String("beta<2")]
    var arr_tags: Array[String, 2] = [String("x"), String("y")]
    var rows: Array[_SpyRow, 2] = [
        _SpyRow(String("r1"), 1),
        _SpyRow(String("r2"), 2),
    ]
    var kv = Dict[String, Int]()
    kv["k"] = 9

    var card = _SpyCard(
        meta=_SpyMeta(env=String("prod")),
        extra_cls=Optional(String("hot")),
        title=String("Title & More"),
        score=42,
        tags=tags.copy(),
        kv=kv^,
        js=String("var x = '</script>';"),
    )
    var tpl_model = _SpyTplModel(
        role=.admin,
        show=True,
        extra_cls=Optional(String("wide")),
        slug=String("ada"),
        tags=tags.copy(),
        script_tail=String("/script>"),
    )
    var opt_lbl: Optional[String] = String("lbl")
    var opt_fill: Optional[String] = String("#000")
    var js_part1 = String("const s = '<")
    var js_part2 = String("/script>';")
    var css_part1 = String("/* <")
    var css_part2 = String("/STYLE> */")

    var expected_js = String("const s = '<\\/script>';")
    var expected_css = String("/* \\3c /STYLE> */")
    var expected_dom = String(
        '<div id="app" class="shell on" data-k="1" aria-label="lbl">'
        "<input disabled>"
        '<svg viewBox="0 0 10 10" fill="#000"><path d="M0 0"></path></svg>'
        "<ul><li>alpha</li><li>beta&lt;2</li></ul>"
        "<ul><li>x</li><li>y</li></ul>"
        "</div>"
    )
    var expected_stream = String(
        '<div class="s"><svg viewBox="0 0 24 24"><g fill="none"><path d="M1'
        ' 1"></path></g></svg><my-w><b>ok</b><span>x</span><span>y</span></my-w><input'
        " required></div>"
    )
    var expected_tpl = String(
        '<section class="box wide">'
        "<h1>Admin</h1>"
        '<a href="/u/ada">Go</a>'
        "<ul><li>alpha</li><li>beta&lt;2</li></ul>"
        "<script><\\/script></script>"
        "</section>"
    )
    var expected_pos = String(
        '<p class="p" hidden>ok</p><script><\\/script></script>'
    )
    var expected_card = String(
        '<article class="card hot" data-env="prod">'
        "<h2>Title &amp; More</h2>"
        "<span>42</span>"
        "<ul><li>alpha</li><li>beta&lt;2</li></ul>"
        "<div><dl><dt>k</dt><dd>9</dd></dl></div>"
        "<script>var x = '<\\/script>';</script>"
        "</article>"
    )
    var expected_tbl = String(
        "<table><thead><tr><th>name</th><th>val</th></tr></thead>"
        "<tbody><tr><td>r1</td><td>1</td></tr><tr><td>r2</td><td>2</td></tr>"
        "</tbody></table>"
    )

    # 2. Warmup pass (one-time init if any)
    buf.resize(0)
    var ww = EscapingWriter(buf)
    ww.write_string(clean_ascii)
    buf.resize(0)
    _SpyTpl.render_to(tpl_model, buf)
    buf.resize(0)
    render_to(card, buf)

    # 3. EscapingWriter (clean ASCII > 32B & dirty HTML)
    buf.resize(0)
    spy.reset()
    var ew1 = EscapingWriter(buf)
    ew1.write_string(clean_ascii)
    _assert_zero_alloc(spy, "EscapingWriter(clean)", buf, clean_ascii)

    buf.resize(0)
    spy.reset()
    var ew2 = EscapingWriter(buf)
    ew2.write_string(dirty_html)
    _assert_zero_alloc(spy, "EscapingWriter(dirty)", buf, dirty_expected)

    # 4. RawTextWriter (.script & .style split closing tags)
    buf.resize(0)
    spy.reset()
    var jw = RawTextWriter[.script](buf)
    jw.write_string(js_part1)
    jw.write_string(js_part2)
    jw.flush()
    _assert_zero_alloc(spy, "RawTextWriter[.script]", buf, expected_js)

    buf.resize(0)
    spy.reset()
    var cw = RawTextWriter[.style](buf)
    cw.write_string(css_part1)
    cw.write_string(css_part2)
    cw.flush()
    _assert_zero_alloc(spy, "RawTextWriter[.style]", buf, expected_css)

    # 5. Layer 2 DOM
    buf.resize(0)
    spy.reset()
    var dom_node = el[.div](
        attrs(
            id["app"](),
            classes("shell", cls_if(True, "on")),
            data["k"](1),
            opt_aria["label"](opt_lbl^),
        ),
        void[.input](flag[.disabled]()),
        el[.svg](
            attrs(
                svg_sattr[.view_box, "0 0 10 10"](),
                opt_svg_attr[.fill](opt_fill^),
            ),
            svg_el[.path](svg_sattr[.d, "M0 0"]()),
        ),
        el[.ul](each_el[.li](tags)),
        el[.ul](each_el[.li](arr_tags)),
    )
    render_to(dom_node, buf)
    _assert_zero_alloc(spy, "Layer 2 DOM", buf, expected_dom)

    # 6. Layer 2b HtmlStream
    def _emit_ok(mut st: AnyStream):
        st.el[.b]("ok")

    buf.resize(0)
    spy.reset()
    var s = html_stream(buf)
    with s.open[.div](cls["s"]()) as root:
        with root.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
            with svg.svg_open[.g](svg_sattr[.fill, "none"]()) as grp:
                grp.svg_el[.path](svg_sattr[.d, "M1 1"]())
        with root.custom_open["my-w"]() as mw:
            mw.render(stream_node(_emit_ok))
            mw.render(each_stream(arr_tags, _render_spy_span))
        root.void[.input](flag[.required]())
    _assert_zero_alloc(spy, "Layer 2b HtmlStream", buf, expected_stream)

    # 7. Layer 3 Template, Template.view, and positional html[...]
    buf.resize(0)
    spy.reset()
    _SpyTpl.render_to(tpl_model, buf)
    _assert_zero_alloc(spy, "Layer 3 Template.render_to", buf, expected_tpl)

    buf.resize(0)
    spy.reset()
    render_to(_SpyTpl.view(tpl_model), buf)
    _assert_zero_alloc(spy, "Layer 3 Template.view", buf, expected_tpl)

    var p_ok = String("ok")
    var p_tail = String("/script>")
    buf.resize(0)
    spy.reset()
    var pos_node = html['p.p hidden?={} { {} } script { "<" {} }'](
        True, borrow(p_ok), StringSpan(p_tail)
    )
    render_to(pos_node, buf)
    _assert_zero_alloc(spy, "Layer 3 positional html[...]", buf, expected_pos)

    # 8. Layer 4 reflected struct & table_of
    buf.resize(0)
    spy.reset()
    render_to(card, buf)
    _assert_zero_alloc(spy, "Layer 4 reflected struct", buf, expected_card)

    buf.resize(0)
    spy.reset()
    render_to(table_of(rows), buf)
    _assert_zero_alloc(spy, "Layer 4 table_of", buf, expected_tbl)

    print(
        "OK: test_alloc_spy verified 0 steady-state allocations across all"
        " layers."
    )
