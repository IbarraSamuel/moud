"""Standalone consumer smoke test compiled strictly against `moud.mojoc`."""

from std.testing import assert_equal, assert_true

from moud import (
    AnyStream,
    AriaLive,
    Attr,
    BoolAttr,
    ContainerTag,
    DataAttr,
    Doctype,
    Either,
    EscapingWriter,
    Field,
    Flatten,
    Html,
    InputType,
    LinkTarget,
    Markup,
    PreEscaped,
    RawTextWriter,
    Render,
    SvgAttr,
    SvgTag,
    Template,
    ValueAttr,
    VoidTag,
    aria,
    attr,
    attrs,
    borrow,
    classes,
    cls,
    cls_if,
    comment,
    custom_el,
    data,
    each,
    each_el,
    each_stream,
    el,
    empty,
    flag,
    fragment,
    html,
    html_stream,
    hx,
    id,
    input_type,
    link_target,
    opt_aria,
    opt_attr,
    opt_data,
    opt_hx,
    opt_svg_attr,
    raw_static,
    render_to_string,
    stream_node,
    struct_to_html,
    svg_el,
    svg_sattr,
    table_of,
    void,
)


struct MoveOnlyLabel(Movable, Writable):
    var text: String

    def __init__(out self, var text: String):
        self.text = text^

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.text)


enum ConsumerRole:
    case admin
    case guest


struct ConsumerModel(Movable):
    var title: String
    var role: ConsumerRole
    var show: Bool
    var items: List[MoveOnlyLabel]
    var script_tail: String

    def __init__(
        out self,
        var title: String,
        role: ConsumerRole,
        show: Bool,
        var items: List[MoveOnlyLabel],
        var script_tail: String,
    ):
        self.title = title^
        self.role = role
        self.show = show
        self.items = items^
        self.script_tail = script_tail^


comptime ConsumerTpl = Template[
    ConsumerModel,
    """
    section.consumer {
        h1 { {title} }
        @match role {
            .admin { span.role { "Admin" } }
            .guest { span.role { "Guest" } }
        }
        @if show {
            ul {
                @for item in items {
                    li { {item} }
                }
            }
        }
        script { "<" {script_tail} }
    }
    """,
]


@fieldwise_init
struct ConsumerMeta(Copyable, Movable):
    @__annotation(DataAttr["env"]())
    var env: String


@__annotation(Html(.article, cls="card"))
@fieldwise_init
struct ConsumerCard(Copyable, Movable, Render):
    @__annotation(Flatten())
    var meta: ConsumerMeta

    @__annotation(Field(.el(.h2)))
    var title: String

    @__annotation(Field(.el(.div)))
    var counts: Dict[String, Int]


@fieldwise_init
struct ConsumerRow(Copyable, Movable):
    var k: String
    var v: Int


def _render_item(item: MoveOnlyLabel, mut s: AnyStream):
    s.el[.span](item.text)


def _render_str(item: String, mut s: AnyStream):
    s.el[.span](item)


def main() raises:
    # Layer 0: enum vocab & Writable wire names
    assert_equal(String(ContainerTag.var_), "var")
    assert_equal(String(VoidTag.br), "br")
    assert_equal(String(SvgTag.linear_gradient), "linearGradient")
    assert_equal(String(ValueAttr.access_key), "accesskey")
    assert_equal(String(BoolAttr.async_), "async")
    assert_equal(String(SvgAttr.view_box), "viewBox")
    assert_equal(String(InputType.datetime_local), "datetime-local")
    assert_equal(String(LinkTarget.blank), "_blank")
    assert_equal(String(AriaLive.polite), "polite")
    assert_equal(String(Doctype.html5), "<!DOCTYPE html>")

    # Layer 1: escaping, RawTextWriter, PreEscaped, Markup, Either, fragment
    var esc_out = String()
    var ew = EscapingWriter(esc_out)
    ew.write_string("a & <b")
    assert_equal(esc_out, "a &amp; &lt;b")

    var js_out = String()
    var jw = RawTextWriter[.script](js_out)
    jw.write_string("'<")
    jw.write_string("/script>'")
    jw.flush()
    assert_equal(js_out, "'<\\/script>'")

    var css_out = String()
    var cw = RawTextWriter[.style](css_out)
    cw.write_string("</style>")
    cw.flush()
    assert_equal(css_out, "\\3c /style>")

    assert_equal(PreEscaped[ImmStaticOrigin].static_size_hint, 0)
    assert_equal(Markup.static_size_hint, 0)
    var either_n: Either[Markup, String] = .right(String("<x>"))
    var frag = fragment(
        comment[" ok "](),
        empty(),
        raw_static("<b>1</b>"),
        either_n^,
    )
    assert_equal(render_to_string(frag).html, "<!-- ok --><b>1</b>&lt;x&gt;")

    # Layer 2: DOM + opt_aria / opt_svg_attr / None + Array & MoveOnly List _RefVisit
    var move_items = List[MoveOnlyLabel]()
    move_items.append(MoveOnlyLabel(String("A")))
    move_items.append(MoveOnlyLabel(String("B&C")))
    var arr_items: Array[String, 2] = [String("x"), String("y")]

    var dom_node = el[.div](
        attrs(
            id["root"](),
            classes("box", cls_if(True, "on")),
            attr[.title]("hi"),
            flag[.hidden](False),
            data["k"](1),
            hx["get"]("/u"),
            aria["label"]("lbl"),
            opt_attr[.lang](None),
            opt_data["d"](None),
            opt_hx["post"](None),
            opt_aria["live"](Optional(String("polite"))),
            opt_aria["describedby"](None),
        ),
        void[.input](attrs(input_type[.email](), flag[.required]())),
        el[.a](attrs(attr[.href]("/"), link_target[.blank]()), "Go"),
        el[.svg](
            attrs(
                svg_sattr[.view_box, "0 0 10 10"](),
                opt_svg_attr[.fill](Optional(String("#fff"))),
                opt_svg_attr[.stroke](None),
            ),
            svg_el[.path](svg_sattr[.d, "M0 0"]()),
        ),
        custom_el["my-pill"](cls["p"](), "ok"),
        el[.ul](each_el[.li](cls["m"](), move_items)),
        el[.ul](each_el[.li](Span(arr_items))),
        el[.ul](each_el[.li](arr_items)),
        each(arr_items),
        borrow(arr_items[0]),
    )
    var dom_html = render_to_string(dom_node).html
    assert_true('aria-live="polite"' in dom_html)
    assert_true('fill="#fff"' in dom_html)
    assert_true('<li class="m">A</li><li class="m">B&amp;C</li>' in dom_html)
    assert_true("<li>x</li><li>y</li>" in dom_html)

    # Layer 2b: streaming + svg_open + custom_open + stream_node + each_stream(Array)
    var stream_out = String()
    var s = html_stream(stream_out)

    def _emit_hi(mut st: AnyStream):
        st.el[.b]("hi")

    with s.open[.div](cls["s"]()) as root:
        with root.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
            with svg.svg_open[.g](svg_sattr[.fill, "none"]()) as grp:
                grp.svg_el[.path](svg_sattr[.d, "M1 1"]())
        with root.custom_open["my-box"]() as bx:
            bx.render(stream_node(_emit_hi))
            bx.render(each_stream(arr_items, _render_str))
    assert_equal(
        stream_out,
        (
            '<div class="s"><svg viewBox="0 0 24 24"><g fill="none"><path d="M1'
            ' 1"></path></g></svg><my-box><b>hi</b><span>x</span><span>y</span>'
            "</my-box></div>"
        ),
    )

    # Layer 3: Template (MoveOnly List @for, view, bind, cross-slot <script>) + positional dual ?= & <style>
    var tpl_items = List[MoveOnlyLabel]()
    tpl_items.append(MoveOnlyLabel(String("One")))
    tpl_items.append(MoveOnlyLabel(String("Two")))
    var model = ConsumerModel(
        title=String("Mojo <1.3>"),
        role=.admin,
        show=True,
        items=tpl_items^,
        script_tail=String("/script>"),
    )
    var expected_tpl = (
        '<section class="consumer"><h1>Mojo &lt;1.3&gt;</h1>'
        '<span class="role">Admin</span>'
        "<ul><li>One</li><li>Two</li></ul>"
        "<script><\\/script></script></section>"
    )
    assert_equal(ConsumerTpl.render(model).html, expected_tpl)
    assert_equal(render_to_string(ConsumerTpl.view(model)).html, expected_tpl)
    var bound = ConsumerTpl.bind(model^)
    assert_equal(render_to_string(bound).html, expected_tpl)

    var pos_b = html['div hidden?={} { style { "<" {} } }'](
        True, String("/STYLE>")
    )
    assert_equal(
        render_to_string(pos_b).html,
        "<div hidden><style>\\3c /STYLE></style></div>",
    )
    var pos_opt = html['div hidden?={} { "ok" }'](
        Optional(String("until-found"))
    )
    assert_equal(
        render_to_string(pos_opt).html, '<div hidden="until-found">ok</div>'
    )

    # Layer 4: Flatten() + Dict (_DictVisit across .mojoc!) + table_of(Array) + struct_to_html
    var counts = Dict[String, Int]()
    counts["hits"] = 7
    var card = ConsumerCard(
        meta=ConsumerMeta(env=String("prod")),
        title=String("Status"),
        counts=counts^,
    )
    var card_html = render_to_string(card).html
    assert_true('data-env="prod"' in card_html)
    assert_true("<dt>hits</dt><dd>7</dd>" in card_html)

    var rows: Array[ConsumerRow, 2] = [
        ConsumerRow(String("a"), 1),
        ConsumerRow(String("b"), 2),
    ]
    var tbl_html = render_to_string(table_of[cls="t"](rows)).html
    assert_true("<td>a</td><td>1</td>" in tbl_html)
    assert_true("<td>b</td><td>2</td>" in tbl_html)

    var plain_html = render_to_string(
        struct_to_html(ConsumerRow(String("z"), 9))
    ).html
    assert_equal(
        plain_html,
        '<article><div class="k">z</div><div class="v">9</div></article>',
    )

    print("OK: test_mojoc_consumer passed all checks against moud.mojoc.")
