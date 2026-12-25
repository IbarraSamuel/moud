"""Hardening tests: SIMD escaping, RawTextWriter torture, cross-slot guards, dual attrs, Flatten, and parity."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    AnyStream,
    AriaCurrent,
    AriaLive,
    Attr,
    BoolAttr,
    ButtonType,
    Cls,
    ContainerTag,
    CrossOrigin,
    DataAttr,
    DecodingMode,
    Dir,
    EncType,
    EscapingWriter,
    FetchPriority,
    Field,
    Flatten,
    Html,
    HttpMethod,
    InputType,
    Layout,
    LinkTarget,
    LoadingMode,
    PopoverMode,
    PreloadMode,
    RawTextWriter,
    ReferrerPolicy,
    Render,
    SkipIfEmpty,
    SkipIfNone,
    SvgAttr,
    SvgTag,
    Template,
    ThScope,
    ValueAttr,
    VoidTag,
    attr,
    attrs,
    classes,
    cls,
    cls_if,
    comptime_escape_raw_text,
    data,
    each,
    each_el,
    each_stream,
    el,
    flag,
    html,
    html_stream,
    id,
    opt_aria,
    opt_attr,
    opt_custom_attr,
    opt_data,
    opt_hx,
    opt_svg_attr,
    raw_static,
    render_to_string,
    svg_el,
    svg_sattr,
    table_of,
)
from moud.template.parser import compile_measure


# ===-----------------------------------------------------------------------===#
# 1. Exhaustive SIMD EscapingWriter boundary & UTF-8 / emoji tests
# ===-----------------------------------------------------------------------===#


def _escape_str(s: String) -> String:
    var out = String()
    var w = EscapingWriter(out)
    w.write_string(s)
    return out^


def test_simd_escaping_exhaustive_boundaries() raises:
    for n in range(0, 67):
        var clean = String()
        for i in range(n):
            clean += String(chr(ord("a") + (i % 26)))
        assert_equal(_escape_str(clean), clean)

        if n > 0:
            # Special char at start
            var at_start = String("&") + clean[byte=1:n]
            assert_equal(
                _escape_str(at_start), String("&amp;") + clean[byte=1:n]
            )
            # Special char at end
            var at_end = clean[byte = 0 : n - 1] + String("<")
            assert_equal(
                _escape_str(at_end), clean[byte = 0 : n - 1] + String("&lt;")
            )

    # Every position across SIMD boundaries (15, 16, 17, 31, 32, 33, 63, 64, 65)
    var base = String(
        "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef01"
    )
    var check_positions: Array[Int, 11] = [
        0,
        14,
        15,
        16,
        17,
        31,
        32,
        33,
        63,
        64,
        65,
    ]
    for pi in range(11):
        var pos = check_positions[pi]
        var s = base[byte=0:pos] + String(">") + base[byte = pos + 1 : 66]
        assert_equal(
            _escape_str(s),
            base[byte=0:pos] + String("&gt;") + base[byte = pos + 1 : 66],
        )

    assert_equal(_escape_str(String("&<>\"'")), "&amp;&lt;&gt;&quot;&#39;")
    assert_equal(
        _escape_str(String("🚀 日本語 & <tag> \"q\" 's'")),
        "🚀 日本語 &amp; &lt;tag&gt; &quot;q&quot; &#39;s&#39;",
    )


# ===-----------------------------------------------------------------------===#
# 2. Byte-at-a-time & chunked RawTextWriter state machine torture
# ===-----------------------------------------------------------------------===#


def _raw_escape_chunked[tag: ContainerTag](src: String, chunk: Int) -> String:
    var out = String()
    var w = RawTextWriter[tag](out)
    var n = src.byte_length()
    var i = 0
    while i < n:
        var end = min(i + chunk, n)
        w.write_string(StringSpan(unsafe_from_utf8=src.as_bytes()[i:end]))
        i = end
    w.flush()
    return out^


def _assert_raw_matches[
    tag: ContainerTag
](src: String, expected: String) raises:
    assert_equal(_raw_escape_chunked[tag](src, src.byte_length() + 1), expected)
    assert_equal(_raw_escape_chunked[tag](src, 1), expected)
    assert_equal(_raw_escape_chunked[tag](src, 2), expected)
    assert_equal(_raw_escape_chunked[tag](src, 3), expected)
    assert_equal(comptime_escape_raw_text[tag](src), expected)


def test_raw_text_writer_byte_at_a_time_torture() raises:
    _assert_raw_matches[.script](String("</script>"), "<\\/script>")
    _assert_raw_matches[.script](String("</ScRiPt>"), "<\\/ScRiPt>")
    _assert_raw_matches[.script](String("<!--"), "<\\!--")
    _assert_raw_matches[.script](String("<</script>"), "<<\\/script>")
    _assert_raw_matches[.script](String("</s</script>"), "</s<\\/script>")
    _assert_raw_matches[.script](String("<!<!--"), "<!<\\!--")
    _assert_raw_matches[.script](
        String("a < /re/ && b </*c*/ d"), "a < /re/ && b </*c*/ d"
    )
    _assert_raw_matches[.script](String("<"), "<")
    _assert_raw_matches[.script](String("</"), "</")
    _assert_raw_matches[.script](String("</s"), "</s")
    _assert_raw_matches[.script](String("</scri"), "</scri")
    _assert_raw_matches[.script](String("<!"), "<!")
    _assert_raw_matches[.script](String("<!-"), "<!-")

    _assert_raw_matches[.style](String("</style>"), "\\3c /style>")
    _assert_raw_matches[.style](String("</StYlE>"), "\\3c /StYlE>")
    _assert_raw_matches[.style](String("<</style>"), "<\\3c /style>")
    _assert_raw_matches[.style](String("</st</style>"), "</st\\3c /style>")
    _assert_raw_matches[.style](String("a < b"), "a < b")
    _assert_raw_matches[.style](String("<"), "<")
    _assert_raw_matches[.style](String("</"), "</")
    _assert_raw_matches[.style](String("</st"), "</st")
    _assert_raw_matches[.style](String("</styl"), "</styl")


# ===-----------------------------------------------------------------------===#
# 3. Cross-boundary <script> & <style> breakout guards across ALL layers
# ===-----------------------------------------------------------------------===#


@fieldwise_init
struct RawGuardModel(Copyable, Movable):
    var a: String
    var b: String
    var tail: String
    var flag: Bool
    var parts: List[String]
    var raw_tail: String
    var css_tail: String


def test_cross_boundary_raw_text_guards_all_layers() raises:
    # Layer 2 DOM
    assert_equal(
        render_to_string(el[.script]("var s = '<", "/script>';")).html,
        "<script>var s = '<\\/script>';</script>",
    )
    assert_equal(
        render_to_string(el[.style]("/* <", "/style> */")).html,
        "<style>/* \\3c /style> */</style>",
    )

    # Layer 2b Stream
    var s_out = String()
    var s = html_stream(s_out)
    s.el[.script]("const a = '<", "/script>';")
    s.el[.style]("/* <", "/style> */")
    assert_equal(
        s_out,
        (
            "<script>const a = '<\\/script>';</script>"
            "<style>/* \\3c /style> */</style>"
        ),
    )

    # Layer 3 Struct Template
    comptime TplStaticTail = Template[RawGuardModel, 'script { "<" {tail} }']
    comptime TplAdjacent = Template[RawGuardModel, "script { {a}{b} }"]
    comptime TplIf = Template[
        RawGuardModel, 'script { "<" @if flag { {tail} } }'
    ]
    comptime TplFor = Template[
        RawGuardModel, "script { @for p in parts { {p} } }"
    ]
    comptime TplRawSlot = Template[
        RawGuardModel, 'script { "<" @raw {raw_tail} }'
    ]
    comptime TplStyle = Template[RawGuardModel, 'style { "<" {css_tail} }']
    comptime TplStaticOnly = Template[
        RawGuardModel, 'script { "<" "/script>" }'
    ]

    var m = RawGuardModel(
        a=String("</scr"),
        b=String("ipt>"),
        tail=String("/script>"),
        flag=True,
        parts=[String("</scr"), String("ipt>")],
        raw_tail=String("/script>"),
        css_tail=String("/style>"),
    )
    assert_equal(TplStaticTail.render(m).html, "<script><\\/script></script>")
    assert_equal(TplAdjacent.render(m).html, "<script><\\/script></script>")
    assert_equal(TplIf.render(m).html, "<script><\\/script></script>")
    assert_equal(TplFor.render(m).html, "<script><\\/script></script>")
    assert_equal(TplRawSlot.render(m).html, "<script><\\/script></script>")
    assert_equal(TplStyle.render(m).html, "<style>\\3c /style></style>")
    assert_equal(TplStaticOnly.render(m).html, "<script><\\/script></script>")

    # Layer 3 Positional html[...]
    assert_equal(
        render_to_string(html['script { "<" {} }'](String("/script>"))).html,
        "<script><\\/script></script>",
    )
    assert_equal(
        render_to_string(
            html["script { {} {} }"](String("<!"), String("--"))
        ).html,
        "<script><\\!--</script>",
    )
    assert_equal(
        render_to_string(html['style { "<" {} }'](String("/STYLE>"))).html,
        "<style>\\3c /STYLE></style>",
    )


# ===-----------------------------------------------------------------------===#
# 4. compound_class double-escape fix & positional dual ?= attributes
# ===-----------------------------------------------------------------------===#


@fieldwise_init
struct CompoundClsModel(Copyable, Movable):
    var size: String


def test_compound_class_no_double_escape() raises:
    comptime Tpl = Template[
        CompoundClsModel, 'div class=("[&>svg]:" {size}) {}'
    ]
    assert_equal(
        Tpl.render(CompoundClsModel(String("w-4"))).html,
        '<div class="[&amp;&gt;svg]:w-4"></div>',
    )
    assert_equal(
        render_to_string(
            html['div class=("[&>svg]:" {}) {}'](String("w-4"))
        ).html,
        '<div class="[&amp;&gt;svg]:w-4"></div>',
    )


def test_positional_dual_attrs() raises:
    assert_equal(
        render_to_string(html["div hidden?={} { {} }"](True, String("x"))).html,
        "<div hidden>x</div>",
    )
    assert_equal(
        render_to_string(
            html["div hidden?={} { {} }"](False, String("x"))
        ).html,
        "<div>x</div>",
    )
    assert_equal(
        render_to_string(
            html["div hidden?={} { {} }"](
                Optional(String("until-found")), String("x")
            )
        ).html,
        '<div hidden="until-found">x</div>',
    )
    assert_equal(
        render_to_string(
            html["div hidden?={} { {} }"](Optional[String](None), String("x"))
        ).html,
        "<div>x</div>",
    )
    assert_equal(
        render_to_string(
            html["div hidden?={} { {} }"](
                Optional(String('a"b&c')), String("x")
            )
        ).html,
        '<div hidden="a&quot;b&amp;c">x</div>',
    )

    assert_equal(
        render_to_string(html["a download?={} { {} }"](True, String("f"))).html,
        "<a download>f</a>",
    )
    assert_equal(
        render_to_string(
            html["a download?={} { {} }"](
                Optional(String("r.csv")), String("f")
            )
        ).html,
        '<a download="r.csv">f</a>',
    )
    assert_equal(
        render_to_string(
            html["div popover?={} { {} }"](True, String("p"))
        ).html,
        "<div popover>p</div>",
    )
    assert_equal(
        render_to_string(
            html["div popover?={} { {} }"](
                Optional(String("manual")), String("p")
            )
        ).html,
        '<div popover="manual">p</div>',
    )
    assert_equal(
        render_to_string(
            html["script crossorigin?={} { {} }"](True, String(""))
        ).html,
        "<script crossorigin></script>",
    )
    assert_equal(
        render_to_string(
            html["script crossorigin?={} { {} }"](
                Optional(String("anonymous")), String("")
            )
        ).html,
        '<script crossorigin="anonymous"></script>',
    )


# ===-----------------------------------------------------------------------===#
# 5. Union arity-0 & arity-2, 4-level nesting, CRLF, edge templates & carets
# ===-----------------------------------------------------------------------===#


union MultiUnion(Copyable, Movable):
    case empty()
    case pair(String, Int)


@fieldwise_init
struct UnionSlotModel(Copyable, Movable):
    var u: MultiUnion


@fieldwise_init
struct NestL3(Copyable, Movable):
    var vals: List[String]


@fieldwise_init
struct NestL2(Copyable, Movable):
    var items: List[NestL3]


@fieldwise_init
struct NestL1(Copyable, Movable):
    var items: List[NestL2]


@fieldwise_init
struct NestRoot(Copyable, Movable):
    var items: List[NestL1]


def test_union_multi_arity_nesting_crlf_and_edge_templates() raises:
    comptime UnionTpl = Template[UnionSlotModel, "p { {u} }"]
    assert_equal(
        UnionTpl.render(UnionSlotModel(MultiUnion.empty())).html,
        "<p>empty</p>",
    )
    assert_equal(
        UnionTpl.render(UnionSlotModel(MultiUnion.pair(String("<a"), 42))).html,
        "<p>&lt;a 42</p>",
    )

    comptime FourNested = Template[
        NestRoot,
        """
        div {
            @for i0, a in items {
                @for i1, b in a.items {
                    @for i2, c in b.items {
                        @for i3, v in c.vals {
                            span { {i0} "-" {i1} "-" {i2} "-" {i3} ":" {v} }
                        }
                    }
                }
            }
        }
        """,
    ]
    var nr = NestRoot(
        items=[NestL1(items=[NestL2(items=[NestL3(vals=[String("ok")])])])]
    )
    assert_equal(
        FourNested.render(nr).html, "<div><span>0-0-0-0:ok</span></div>"
    )

    # CRLF, comment-only, and empty templates
    comptime CrlfTpl = Template[
        CompoundClsModel, "div {\r\n  p { {size} }\r\n}\r\n"
    ]
    assert_equal(
        CrlfTpl.render(CompoundClsModel(String("lg"))).html,
        "<div><p>lg</p></div>",
    )
    assert_equal(
        render_to_string(html["// only comment\n"]()).html,
        "",
    )
    assert_equal(render_to_string(html[""]()).html, "")

    # Multi-byte UTF-8 before syntax error preserves diagnostic line/col
    comptime bad_outcome = compile_measure[
        NoneType, 'p { "café" $ }', True, True
    ]()
    comptime bad_ok = bad_outcome.is_ok()
    comptime bad_diag = bad_outcome.error_message()
    assert_false(bad_ok)
    var diag = String(bad_diag)
    assert_true("unexpected_token" in diag)
    assert_true("^" in diag)


# ===-----------------------------------------------------------------------===#
# 6. Layer 4 Reflection hardening (2-level Flatten, multi dynamic class, vocab enums, empty/table_of)
# ===-----------------------------------------------------------------------===#


@__annotation(Cls["leaf-cls"]())
@fieldwise_init
struct FlatLeaf(Copyable, Movable):
    @__annotation(DataAttr["leaf"]())
    var leaf_id: Int

    @__annotation(Attr[.class_]())
    var leaf_cls: Optional[String]

    @__annotation(Field(.el(.span)))
    var note: String


@fieldwise_init
struct FlatMid(Copyable, Movable):
    @__annotation(DataAttr["mid"]())
    var mid_id: String

    @__annotation(Flatten())
    var leaf: FlatLeaf


@__annotation(Html(.section, layout=.semantic), Cls["root-cls"]())
@fieldwise_init
struct FlatRoot(Copyable, Movable, Render):
    @__annotation(Flatten())
    var mid: FlatMid

    @__annotation(Field(.el(.h2)))
    var heading: String


@__annotation(Html(.div))
@fieldwise_init
struct MultiDynClassStruct(Copyable, Movable, Render):
    @__annotation(Attr[.class_]())
    var c1: String

    @__annotation(Attr[.class_]())
    var c2: Optional[String]

    @__annotation(Field(.el(.span)))
    var body: String


@fieldwise_init
struct FlatDynOnlyChild(Copyable, Movable):
    @__annotation(Attr[.class_]())
    var c_child: Optional[String]


@__annotation(Html(.div))
@fieldwise_init
struct FlatDynOnlyParent(Copyable, Movable, Render):
    @__annotation(Attr[.class_]())
    var c_parent: String

    @__annotation(Flatten())
    var child: FlatDynOnlyChild


@fieldwise_init
struct AllVocabEnums(Copyable, Movable, Render):
    var input_t: InputType
    var target: LinkTarget
    var enc: EncType
    var method: HttpMethod
    var btype: ButtonType
    var dir_v: Dir
    var load: LoadingMode
    var dec: DecodingMode
    var co: CrossOrigin
    var rp: ReferrerPolicy
    var live: AriaLive
    var fp: FetchPriority
    var pl: PreloadMode
    var sc: ThScope
    var pm: PopoverMode
    var ac: AriaCurrent
    var ctag: ContainerTag
    var vtag: VoidTag
    var stag: SvgTag
    var battr: BoolAttr
    var vattr: ValueAttr
    var sattr: SvgAttr


@fieldwise_init
struct EmptyStruct(Copyable, Movable, Render):
    pass


@fieldwise_init
struct SparseRow(Copyable, Movable):
    var id: Int

    @__annotation(SkipIfNone())
    var note: Optional[String]

    @__annotation(SkipIfEmpty())
    var tag: String


def test_layer4_flatten_multidyn_enums_empty_and_table() raises:
    var fr = FlatRoot(
        mid=FlatMid(
            mid_id=String("m1"),
            leaf=FlatLeaf(
                leaf_id=9,
                leaf_cls=Optional(String("active")),
                note=String("hi"),
            ),
        ),
        heading=String("Top"),
    )
    var fr_html = render_to_string(fr).html
    assert_true('class="root-cls leaf-cls active"' in fr_html)
    assert_true('data-mid="m1"' in fr_html)
    assert_true('data-leaf="9"' in fr_html)
    assert_true("<span>hi</span><h2>Top</h2>" in fr_html)

    # Empty static_cls + multiple dynamic Attr[.class_]() on SAME struct
    assert_equal(
        render_to_string(
            MultiDynClassStruct(String(""), Optional[String](None), String("x"))
        ).html,
        "<div><span>x</span></div>",
    )
    assert_equal(
        render_to_string(
            MultiDynClassStruct(String(""), Optional(String("b")), String("x"))
        ).html,
        '<div class="b"><span>x</span></div>',
    )
    assert_equal(
        render_to_string(
            MultiDynClassStruct(String("a"), Optional(String("b")), String("x"))
        ).html,
        '<div class="a b"><span>x</span></div>',
    )

    # Empty static_cls + dynamic Attr[.class_]() across Flatten()
    assert_equal(
        render_to_string(
            FlatDynOnlyParent(
                String(""), FlatDynOnlyChild(Optional[String](None))
            )
        ).html,
        "<div></div>",
    )
    assert_equal(
        render_to_string(
            FlatDynOnlyParent(
                String(""), FlatDynOnlyChild(Optional(String("c2")))
            )
        ).html,
        '<div class="c2"></div>',
    )
    assert_equal(
        render_to_string(
            FlatDynOnlyParent(
                String("c1"), FlatDynOnlyChild(Optional(String("c2")))
            )
        ).html,
        '<div class="c1 c2"></div>',
    )

    # All constrained vocab enums as struct fields
    var all_e = AllVocabEnums(
        input_t=.datetime_local,
        target=.blank,
        enc=.multipart,
        method=.post,
        btype=.submit,
        dir_v=.rtl,
        load=.lazy,
        dec=.async_,
        co=.use_credentials,
        rp=.no_referrer,
        live=.polite,
        fp=.high,
        pl=.metadata,
        sc=.col,
        pm=.manual,
        ac=.page,
        ctag=.var_,
        vtag=.br,
        stag=.linear_gradient,
        battr=.async_,
        vattr=.access_key,
        sattr=.view_box,
    )
    var eh = render_to_string(all_e).html
    assert_true("datetime-local" in eh)
    assert_true("_blank" in eh)
    assert_true("multipart/form-data" in eh)
    assert_true("use-credentials" in eh)
    assert_true("linearGradient" in eh)
    assert_true("accesskey" in eh)
    assert_true("viewBox" in eh)

    # Empty struct (default semantic layout tag is <article>)
    var es_html = render_to_string(EmptyStruct()).html
    assert_equal(es_html, "<article></article>")

    # table_of with 0 rows
    var empty_rows = List[SparseRow]()
    var t0 = render_to_string(table_of(Span(empty_rows))).html
    assert_equal(
        t0,
        (
            "<table><thead><tr><th>id</th><th>note</th><th>tag</th></tr>"
            "</thead><tbody></tbody></table>"
        ),
    )

    # table_of preserves <td></td> cells when SkipIfNone / SkipIfEmpty triggers
    var sparse: Array[SparseRow, 2] = [
        SparseRow(1, None, String("")),
        SparseRow(2, Optional(String("ok")), String("t")),
    ]
    var ts = render_to_string(table_of(sparse)).html
    assert_equal(
        ts,
        (
            "<table><thead><tr><th>id</th><th>note</th><th>tag</th></tr>"
            "</thead><tbody>"
            "<tr><td>1</td><td></td><td></td></tr>"
            "<tr><td>2</td><td>ok</td><td>t</td></tr>"
            "</tbody></table>"
        ),
    )


def _render_arr_li(item: String, mut s: AnyStream):
    s.el[.li](item)


def test_array_overloads_and_opt_none_helpers() raises:
    var items: Array[String, 2] = [String("a"), String("b")]
    assert_equal(render_to_string(each(items)).html, "ab")
    assert_equal(
        render_to_string(each_el[.li](cls["x"](), items)).html,
        '<li class="x">a</li><li class="x">b</li>',
    )
    assert_equal(
        render_to_string(each_stream(items, _render_arr_li)).html,
        "<li>a</li><li>b</li>",
    )

    var node = el[.div](
        attrs(
            opt_aria["label"](Optional(String("ok"))),
            opt_aria["hidden"](None),
            opt_data["d"](None),
            opt_hx["get"](None),
            opt_custom_attr["x-a"](None),
        ),
        el[.svg](
            attrs(
                opt_svg_attr[.fill](Optional(String("red"))),
                opt_svg_attr[.stroke](None),
            ),
            svg_el[.path](svg_sattr[.d, "M0 0"]()),
        ),
    )
    assert_equal(
        render_to_string(node).html,
        (
            '<div aria-label="ok"><svg fill="red"><path d="M0'
            ' 0"></path></svg></div>'
        ),
    )


# ===-----------------------------------------------------------------------===#
# 7. Cross-layer byte-for-byte equivalence
# ===-----------------------------------------------------------------------===#


@__annotation(Html(.article, cls="card"))
@fieldwise_init
struct ParityCard(Copyable, Movable, Render):
    @__annotation(DataAttr["id"]())
    var card_id: Int

    @__annotation(Attr[.class_]())
    var extra_cls: Optional[String]

    @__annotation(Field(.el(.h2)))
    var title: String

    @__annotation(Field(.el(.ul)))
    var tags: List[String]

    @__annotation(Field(.el(.script)))
    var js: String


def test_cross_layer_byte_equivalence() raises:
    var model = ParityCard(
        card_id=42,
        extra_cls=Optional(String("featured")),
        title=String("A & <B>"),
        tags=[String("one"), String("two<3")],
        js=String("if (a < b) '</script>';"),
    )
    var expected = (
        '<article class="card featured" data-id="42">'
        "<h2>A &amp; &lt;B&gt;</h2>"
        "<ul><li>one</li><li>two&lt;3</li></ul>"
        "<script>if (a < b) '<\\/script>';</script>"
        "</article>"
    )

    # Layer 4 reflected Render struct
    assert_equal(render_to_string(model).html, expected)

    # Layer 2 typed DOM
    var dom_out = render_to_string(
        el[.article](
            attrs(
                classes("card", cls_if(True, "featured")),
                data["id"](42),
            ),
            el[.h2](model.title),
            el[.ul](each_el[.li](model.tags)),
            el[.script](model.js),
        )
    ).html
    assert_equal(dom_out, expected)

    # Layer 2b linear streaming
    var stream_out = String()
    var s = html_stream(stream_out)
    with s.open[.article](
        attrs(classes("card", cls_if(True, "featured")), data["id"](42))
    ) as art:
        art.el[.h2](model.title)
        with art.open[.ul]() as ul:
            for t in model.tags:
                ul.el[.li](t)
        art.el[.script](model.js)
    assert_equal(stream_out, expected)

    # Layer 3 struct Template
    comptime ParityTpl = Template[
        ParityCard,
        """
        article.card class?={extra_cls} data-id={card_id} {
            h2 { {title} }
            ul {
                @for t in tags {
                    li { {t} }
                }
            }
            script { {js} }
        }
        """,
    ]
    assert_equal(ParityTpl.render(model).html, expected)

    # Layer 3 positional html[...]
    var pos_out = render_to_string(
        html[
            """
            article.card class?={} data-id={} {
                h2 { {} }
                ul {
                    li { {} }
                    li { {} }
                }
                script { {} }
            }
            """
        ](
            Optional(String("featured")),
            42,
            model.title,
            model.tags[0],
            model.tags[1],
            model.js,
        )
    ).html
    assert_equal(pos_out, expected)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
