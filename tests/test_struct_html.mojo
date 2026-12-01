"""Tests for Layer 4: compile-time reflection & `@__annotation` struct-to-HTML engine."""

from std.testing import TestSuite, assert_equal, assert_true

from moud import (
    Attr,
    Cls,
    DataAttr,
    EscapingWriter,
    Flag,
    Flatten,
    Id,
    Layout,
    LinkTarget,
    Raw,
    Render,
    Skip,
    SkipIfEmpty,
    SkipIfNone,
    Tag,
    Void,
    el,
    render_to_string,
    struct_to_html,
    table_of,
)
from moud.struct_html import (
    BareItems,
    Default,
    Field,
    FieldFormatter,
    FieldTag,
    Fmt,
    Html,
    HxAttr,
    Label,
    StaticAttr,
    StaticFlag,
    Text,
)


@fieldwise_init
struct AuthorMeta(Copyable, Movable):
    @__annotation(Tag[.span](), Cls["city"]())
    var city: String

    @__annotation(Tag[.span](), Cls["country"]())
    var country: String


@__annotation(Tag[.article](), Id["featured"](), Cls["user-card"]())
@fieldwise_init
struct UserCard(Copyable, Movable, Render):
    @__annotation(DataAttr["user-id"]())
    var id: Int

    @__annotation(Attr[.title]())
    var tooltip: Optional[String]

    @__annotation(Flag[.hidden]())
    var archived: Bool

    @__annotation(Void[.img](), Attr[.src](), Cls["avatar"]())
    var avatar: Optional[String]

    @__annotation(Tag[.h2](), Cls["name"]())
    var name: String

    @__annotation(Tag[.p](), Cls["bio"](), SkipIfNone())
    var bio: Optional[String]

    @__annotation(Tag[.div](), Cls["note"](), SkipIfEmpty())
    var note: String

    @__annotation(Tag[.div](), Cls["badge"](), Raw())
    var raw_badge: String

    @__annotation(Tag[.ul](), Cls["skills"]())
    var skills: List[String]

    @__annotation(Flatten())
    var meta: AuthorMeta

    @__annotation(Skip())
    var secret_token: String


@__annotation(Layout[.definition_list](), Cls["metrics"]())
@fieldwise_init
struct ServerMetric(Copyable, Movable, Render):
    var host: String
    var port: Int
    var healthy: Bool


@__annotation(Layout[.table_row]())
@fieldwise_init
struct RowRecord(Copyable, Movable, Render):
    var id: Int
    var title: String

    @__annotation(Skip())
    var internal: Int


@__annotation(Layout[.list_items](), Cls["nav"]())
@fieldwise_init
struct SimpleList(Copyable, Movable, Render):
    var first: String
    var second: String


# ===-----------------------------------------------------------------------===#
# Wave 2 test fixtures
# ===-----------------------------------------------------------------------===#


@__annotation(
    Html(.a, cls="nav-link"),
    StaticAttr[.target, "_blank"](),
    StaticAttr[.rel, "noopener"](),
)
@fieldwise_init
struct NavLink(Copyable, Movable, Render):
    @__annotation(Attr[.href]())
    var href: String

    @__annotation(Attr[.class_]())
    var extra_cls: Optional[String]

    @__annotation(Text())
    var label: String


struct UsdFormatter(FieldFormatter):
    @staticmethod
    def format_field[V: AnyType](value: V, mut writer: Some[Writer]):
        comptime assert V == Int
        var cents = rebind[Int](value)
        var dollars = cents // 100
        var rem = cents % 100
        writer.write("$", dollars, ".")
        if rem < 10:
            writer.write("0")
        writer.write(rem)


struct BracketFmt(FieldFormatter):
    @staticmethod
    def format_field[V: AnyType](value: V, mut writer: Some[Writer]):
        comptime assert conforms_to(V, Writable)
        writer.write("[")
        value.write_to(writer)
        writer.write("]")


@__annotation(
    Html(.section, id="product", cls="card"),
    StaticAttr[.role, "region"](),
    StaticFlag[.open](),
)
@fieldwise_init
struct ProductCard(Copyable, Movable, Render):
    @__annotation(HxAttr["get"]())
    var endpoint: String

    @__annotation(Attr[.title](), SkipIfEmpty())
    var tooltip: String

    @__annotation(
        Field(.void(.img), cls="thumb", default="/img/fallback.png"),
        Attr[.src](),
        StaticAttr[.alt, 'Item "Preview"'](),
        StaticAttr[.loading, "lazy"](),
    )
    var image: Optional[String]

    @__annotation(
        Void[.input](),
        Flag[.checked](),
        StaticAttr[.type, "checkbox"](),
        StaticAttr[.name, "selected"](),
    )
    var selected: Bool

    @__annotation(Field(.el(.h3), cls="title"))
    var name: String

    @__annotation(Field(.el(.span), cls="price"), Fmt[UsdFormatter]())
    var price_cents: Int

    @__annotation(Field(.el(.p), default="No description"))
    var description: Optional[String]

    @__annotation(Field(.el(.span), default="—"))
    var stock: Optional[Int]

    @__annotation(Field(.el(.p), skip_if_none=True, skip_if_empty=True))
    var promo: Optional[String]

    @__annotation(Field(skip=True))
    var internal_sku: String


@fieldwise_init
struct SpanFields[o1: ImmOrigin, o2: ImmOrigin](Render):
    @__annotation(Tag[.p](), SkipIfEmpty())
    var sub: StringSpan[Self.o1]

    @__annotation(Tag[.p](), SkipIfEmpty())
    var stat: StaticString

    @__annotation(Tag[.ul](), SkipIfEmpty())
    var items: Span[Int, Self.o2]


@__annotation(Cls["geo"](), StaticAttr[.aria_label, "Location"]())
@fieldwise_init
struct FlatLocation(Copyable, Movable):
    @__annotation(DataAttr["region"]())
    var region: String

    @__annotation(Flag[.inert]())
    var locked: Bool

    @__annotation(Label["Home City"]())
    var city: String

    var country: String


@__annotation(Layout[.definition_list](), Cls["profile"]())
@fieldwise_init
struct FlattenedDL(Copyable, Movable, Render):
    @__annotation(Label["Full <Name>"](), Cls["accent"](), Id["nm"]())
    var name: String

    @__annotation(Flatten())
    var loc: FlatLocation


@__annotation(Layout[.table_row](), Cls["data-row"]())
@fieldwise_init
struct RichTableRow(Copyable, Movable, Render):
    @__annotation(DataAttr["row-id"]())
    var row_id: Int

    @__annotation(Flag[.hidden]())
    var archived: Bool

    @__annotation(Attr[.class_]())
    var state_cls: String

    @__annotation(
        Void[.img](),
        Attr[.src](),
        StaticAttr[.alt, "Av"](),
        Cls["av"](),
    )
    var avatar: Optional[String]

    @__annotation(Tag[.strong](), Cls["nm"](), Label["Member"]())
    var name: String

    @__annotation(Label["Price"](), Fmt[UsdFormatter](), Cls["num"]())
    var cents: Int

    @__annotation(Label["Note"](), Default["—"]())
    var note: Optional[String]

    @__annotation(Flatten())
    var loc: FlatLocation

    @__annotation(Skip())
    var secret: Int


@fieldwise_init
struct ScriptStyleBox(Copyable, Movable, Render):
    @__annotation(Tag[.script]())
    var js: String

    @__annotation(Tag[.script](), Raw())
    var raw_js: String

    @__annotation(Tag[.style]())
    var css: String


__enum OrderStatus:
    case pending
    case in_progress
    case shipped


__enum RoleWritable(Writable):
    case admin
    case viewer


@__annotation(Tag[.span](), Cls["pill"]())
@fieldwise_init
struct Pill(Copyable, Movable, Render):
    @__annotation(Text())
    var text: String


__union BadgeUnion(Copyable, Movable):
    case none()
    case count(Int)
    case pill(Pill)
    case pair(String, Int)


@__annotation(Tag[.div](), Cls["addr"]())
@fieldwise_init
struct AnnotatedWritableAddr(Copyable, Movable, Writable):
    @__annotation(Tag[.span](), Cls["city"]())
    var city: String


@fieldwise_init
struct EnumUnionDictCard(Copyable, Movable, Render):
    @__annotation(DataAttr["role"]())
    var role: RoleWritable

    @__annotation(Attr[.target]())
    var target: LinkTarget

    var status: OrderStatus
    var badge_empty: BadgeUnion
    var badge_count: BadgeUnion
    var badge_pill: BadgeUnion
    var badge_pair: BadgeUnion

    @__annotation(Tag[.dl](), Cls["scores"]())
    var scores: Dict[String, Int]

    var plain_dict: Dict[String, Int]
    var addr: AnnotatedWritableAddr


@__annotation(Html(.li, cls="menu-item"))
@fieldwise_init
struct MenuItem(Copyable, Movable, Render):
    @__annotation(Text())
    var text: String


@fieldwise_init
struct ListControlsBox(Copyable, Movable, Render):
    @__annotation(Tag[.ul](), Cls["menu"]())
    var menu: List[MenuItem]

    @__annotation(Tag[.tbody](), BareItems())
    var rows: List[RowRecord]

    @__annotation(Tag[.div](), Cls["pills"](), BareItems())
    var pills: List[Pill]


struct MoveOnlyCard(Deinitable, Movable, Render):
    @__annotation(Tag[.span]())
    var title: String

    def __init__(out self, var title: String):
        self.title = title^

    def __init__(out self, *, deinit move: Self):
        self.title = move.title^

    def __deinit__(deinit self):
        pass


struct MoveOnlyHolder(Deinitable, Movable, Render):
    @__annotation(Tag[.ul]())
    var items: List[MoveOnlyCard]

    @__annotation(Tag[.div](), BareItems())
    var fixed: Array[MoveOnlyCard, 2]

    def __init__(
        out self,
        var items: List[MoveOnlyCard],
        var fixed: Array[MoveOnlyCard, 2],
    ):
        self.items = items^
        self.fixed = fixed^

    def __init__(out self, *, deinit move: Self):
        self.items = move.items^
        self.fixed = move.fixed^

    def __deinit__(deinit self):
        pass


struct MoveOnlySpanHolder[o: ImmOrigin](Render):
    @__annotation(Tag[.ul]())
    var items: Span[MoveOnlyCard, Self.o]

    def __init__(out self, items: Span[MoveOnlyCard, Self.o]):
        self.items = items


@fieldwise_init
struct FmtAttrAndSemanticCls(Copyable, Movable, Render):
    @__annotation(Attr[.title](), Fmt[BracketFmt]())
    var tag_title: String

    @__annotation(
        Id["sem-f"](), Cls["highlight"](), StaticAttr[.role, "note"]()
    )
    var body: String


struct CopyCountItem(Copyable, Movable, Render):
    var name: String
    var copies: Int

    def __init__(out self, var name: String):
        self.name = name^
        self.copies = 0

    def __init__(out self, *, copy: Self):
        self.name = copy.name.copy()
        self.copies = copy.copies + 1

    def render_to(self, mut writer: Some[Writer]):
        writer.write(self.name, ":", self.copies)


@fieldwise_init
struct ZeroCopyListBox(Copyable, Movable, Render):
    @__annotation(Tag[.ul]())
    var items: List[CopyCountItem]


struct TreeNode(Copyable, Deinitable, Movable, Render):
    @__annotation(Tag[.span]())
    var label: String

    @__annotation(Tag[.ul](), SkipIfEmpty())
    var children: List[Self]

    def __init__(out self, var label: String, var children: List[Self]):
        self.label = label^
        self.children = children^

    def __init__(out self, *, copy: Self):
        self.label = copy.label.copy()
        self.children = copy.children.copy()

    def __init__(out self, *, deinit move: Self):
        self.label = move.label^
        self.children = move.children^

    def __deinit__(deinit self):
        pass


# ===-----------------------------------------------------------------------===#
# Original regression tests (preserved intact)
# ===-----------------------------------------------------------------------===#


def test_annotated_user_card_full() raises:
    var card = UserCard(
        id=42,
        tooltip=String("Senior <Dev>"),
        archived=False,
        avatar=String("/img/ada.png"),
        name=String("Ada & Lovelace"),
        bio=String("First programmer"),
        note=String(""),  # SkipIfEmpty -> omitted!
        raw_badge=String("<strong>VIP</strong>"),
        skills=[String("Math"), String("Mojo <3")],
        meta=AuthorMeta(String("London"), String("UK")),
        secret_token=String("DO_NOT_LEAK"),
    )

    assert_equal(
        render_to_string(card).html,
        (
            '<article id="featured" class="user-card" data-user-id="42"'
            ' title="Senior &lt;Dev&gt;">'
            '<img class="avatar" src="/img/ada.png">'
            '<h2 class="name">Ada &amp; Lovelace</h2>'
            '<p class="bio">First programmer</p>'
            '<div class="badge"><strong>VIP</strong></div>'
            '<ul class="skills"><li>Math</li><li>Mojo &lt;3</li></ul>'
            '<span class="city">London</span>'
            '<span class="country">UK</span>'
            "</article>"
        ),
    )


def test_annotated_user_card_skipped_optionals_and_flag() raises:
    var card = UserCard(
        id=9,
        tooltip=None,
        archived=True,
        avatar=None,
        name=String("Grace"),
        bio=None,
        note=String("Has note"),
        raw_badge=String("<em>OK</em>"),
        skills=[],
        meta=AuthorMeta(String("NYC"), String("USA")),
        secret_token=String("SECRET"),
    )

    assert_equal(
        render_to_string(card).html,
        (
            '<article id="featured" class="user-card" data-user-id="9" hidden>'
            '<h2 class="name">Grace</h2>'
            '<div class="note">Has note</div>'
            '<div class="badge"><em>OK</em></div>'
            '<ul class="skills"></ul>'
            '<span class="city">NYC</span>'
            '<span class="country">USA</span>'
            "</article>"
        ),
    )


def test_layouts_definition_list_table_row_list_items() raises:
    var m = ServerMetric(String("api.local"), 8080, True)
    assert_equal(
        render_to_string(m).html,
        (
            '<dl class="metrics">'
            "<dt>host</dt><dd>api.local</dd>"
            "<dt>port</dt><dd>8080</dd>"
            "<dt>healthy</dt><dd>True</dd>"
            "</dl>"
        ),
    )

    var row = RowRecord(1, String("A & B"), 999)
    assert_equal(
        render_to_string(row).html,
        "<tr><td>1</td><td>A &amp; B</td></tr>",
    )

    var sl = SimpleList(String("Home"), String("About"))
    assert_equal(
        render_to_string(sl).html,
        '<ul class="nav"><li>Home</li><li>About</li></ul>',
    )


def test_struct_to_html_without_render_conformance() raises:
    # Even a plain struct that never declared `(Render)` can be rendered via struct_to_html!
    var meta = AuthorMeta(String("Paris"), String("France"))
    assert_equal(
        struct_to_html(meta).html,
        (
            '<article><span class="city">Paris</span>'
            '<span class="country">France</span></article>'
        ),
    )


def test_table_of_structs_and_composition() raises:
    var rows = [
        RowRecord(1, String("Alpha <1>"), 10),
        RowRecord(2, String("Beta & 2"), 20),
    ]
    var page = el[.section](table_of[cls="data-grid"](Span(rows)))
    assert_equal(
        render_to_string(page).html,
        (
            '<section><table class="data-grid">'
            "<thead><tr><th>id</th><th>title</th></tr></thead>"
            "<tbody>"
            "<tr><td>1</td><td>Alpha &lt;1&gt;</td></tr>"
            "<tr><td>2</td><td>Beta &amp; 2</td></tr>"
            "</tbody></table></section>"
        ),
    )


# ===-----------------------------------------------------------------------===#
# Wave 2 tests: Text, Html/Field, StaticAttr/Flag, HxAttr, Default, Fmt,
# Label, BareItems, Cls+Attr[.class_], Flatten, table_of, raw-text, Dict,
# EnumLike, MoveOnly/zero-copy, double-<li> fix, TreeNode, static_size_hint
# ===-----------------------------------------------------------------------===#


def test_text_link_and_merged_classes() raises:
    var active = NavLink(
        href=String("/docs"),
        extra_cls=String("active"),
        label=String("Mojo <Docs>"),
    )
    assert_equal(
        render_to_string(active).html,
        (
            '<a target="_blank" rel="noopener" class="nav-link active"'
            ' href="/docs">Mojo &lt;Docs&gt;</a>'
        ),
    )

    # None or empty dynamic class emits NO trailing space!
    var plain = NavLink(href=String("/"), extra_cls=None, label=String("Home"))
    assert_equal(
        render_to_string(plain).html,
        '<a target="_blank" rel="noopener" class="nav-link" href="/">Home</a>',
    )
    var empty_cls = NavLink(
        href=String("/"), extra_cls=String(""), label=String("Home")
    )
    assert_equal(
        render_to_string(empty_cls).html,
        '<a target="_blank" rel="noopener" class="nav-link" href="/">Home</a>',
    )


def test_consolidated_html_field_static_attrs_default_fmt_and_skip_empty() raises:
    var p = ProductCard(
        endpoint=String("/api/item/1"),
        tooltip=String(""),  # SkipIfEmpty on parent Attr -> omitted!
        image=None,  # Default on Void[.img] -> fallback src!
        selected=True,  # Void[.input] + Flag[.checked]
        name=String("Widget"),
        price_cents=1205,
        description=None,  # Default on Optional[String]
        stock=Optional[Int](0),  # 0 is NOT empty for Optional[Int]!
        promo=String(""),  # SkipIfNone + SkipIfEmpty on Optional[String]!
        internal_sku=String("SECRET"),
    )
    assert_equal(
        render_to_string(p).html,
        (
            '<section id="product" class="card" role="region" open'
            ' hx-get="/api/item/1">'
            '<img class="thumb" alt="Item &quot;Preview&quot;" loading="lazy"'
            ' src="/img/fallback.png">'
            '<input type="checkbox" name="selected" checked>'
            '<h3 class="title">Widget</h3>'
            '<span class="price">$12.05</span>'
            "<p>No description</p>"
            "<span>0</span>"
            "</section>"
        ),
    )

    var p2 = ProductCard(
        endpoint=String("/api/item/2"),
        tooltip=String("Sale!"),
        image=String("/img/w.png"),
        selected=False,
        name=String("Gadget"),
        price_cents=50,
        description=String("Great"),
        stock=None,  # Default "—" when None
        promo=String("20% off"),
        internal_sku=String("S2"),
    )
    assert_equal(
        render_to_string(p2).html,
        (
            '<section id="product" class="card" role="region" open'
            ' hx-get="/api/item/2" title="Sale!">'
            '<img class="thumb" alt="Item &quot;Preview&quot;" loading="lazy"'
            ' src="/img/w.png">'
            '<input type="checkbox" name="selected">'
            '<h3 class="title">Gadget</h3>'
            '<span class="price">$0.50</span>'
            "<p>Great</p>"
            "<span>—</span>"
            "<p>20% off</p>"
            "</section>"
        ),
    )

    # SkipIfEmpty on StringSpan, StaticString, and Span
    var empty_s = String("")
    var empty_nums = List[Int]()
    var sf = SpanFields(StringSpan(empty_s), StaticString(""), Span(empty_nums))
    assert_equal(render_to_string(sf).html, "<article></article>")


def test_flatten_attr_hoisting_and_layout_inheritance() raises:
    var dl = FlattenedDL(
        name=String("Ada"),
        loc=FlatLocation(
            region=String("EU"),
            locked=True,
            city=String("London"),
            country=String("UK"),
        ),
    )
    assert_equal(
        render_to_string(dl).html,
        (
            '<dl class="profile geo" aria-label="Location"'
            ' data-region="EU" inert>'
            '<dt>Full &lt;Name&gt;</dt><dd id="nm" class="accent">Ada</dd>'
            "<dt>Home City</dt><dd>London</dd>"
            "<dt>country</dt><dd>UK</dd>"
            "</dl>"
        ),
    )


def test_table_of_and_layout_table_row_full_parity() raises:
    var r1 = RichTableRow(
        row_id=7,
        archived=True,
        state_cls=String("selected"),
        avatar=String("/a.png"),
        name=String("Ada"),
        cents=1999,
        note=None,
        loc=FlatLocation(
            region=String("EU"),
            locked=False,
            city=String("London"),
            country=String("UK"),
        ),
        secret=123,
    )
    var r2 = RichTableRow(
        row_id=8,
        archived=False,
        state_cls=String(""),
        avatar=None,
        name=String("Grace"),
        cents=500,
        note=String("VIP"),
        loc=FlatLocation(
            region=String("US"),
            locked=True,
            city=String("NYC"),
            country=String("USA"),
        ),
        secret=456,
    )

    # Direct Layout[.table_row] wraps Tag/Void fields cleanly in <td>...</td>!
    assert_equal(
        render_to_string(r1).html,
        (
            '<tr class="data-row geo selected" data-row-id="7" hidden'
            ' aria-label="Location" data-region="EU">'
            '<td><img class="av" alt="Av" src="/a.png"></td>'
            '<td><strong class="nm">Ada</strong></td>'
            '<td class="num">$19.99</td>'
            "<td>—</td>"
            "<td>London</td>"
            "<td>UK</td>"
            "</tr>"
        ),
    )

    # table_of accepts List directly (no Span() needed), escapes Tailwind cls & id,
    # uses Label[...] headers, flattens columns, hoists row attrs onto <tr>, and
    # renders Void/Tag/Cls/Fmt/Default inside <td>!
    var rows = [r1.copy(), r2.copy()]
    var tbl = table_of[cls="grid [&>tr]:border", id="members"](rows)
    assert_true(type_of(tbl).static_size_hint > 0)
    assert_equal(
        render_to_string(tbl).html,
        (
            '<table id="members" class="grid [&amp;&gt;tr]:border">'
            "<thead><tr>"
            "<th>avatar</th><th>Member</th><th>Price</th>"
            "<th>Note</th><th>Home City</th><th>country</th>"
            "</tr></thead><tbody>"
            '<tr class="data-row geo selected" data-row-id="7" hidden'
            ' aria-label="Location" data-region="EU">'
            '<td><img class="av" alt="Av" src="/a.png"></td>'
            '<td><strong class="nm">Ada</strong></td>'
            '<td class="num">$19.99</td>'
            "<td>—</td><td>London</td><td>UK</td>"
            "</tr>"
            '<tr class="data-row geo" data-row-id="8"'
            ' aria-label="Location" data-region="US" inert>'
            "<td></td>"
            '<td><strong class="nm">Grace</strong></td>'
            '<td class="num">$5.00</td>'
            "<td>VIP</td><td>NYC</td><td>USA</td>"
            "</tr>"
            "</tbody></table>"
        ),
    )

    # Tailwind quote/angle characters in table_of[cls=...] are HTML-escaped (no XSS breakout!)
    var xss_tbl = table_of[cls='grid" onclick="alert(1)'](rows)
    assert_true(
        render_to_string(xss_tbl).html.startswith(
            '<table class="grid&quot; onclick=&quot;alert(1)">'
        )
    )


def test_script_and_style_raw_text_escaping() raises:
    var box = ScriptStyleBox(
        js=String('if (a < b && c > 0) alert("hi");'),
        raw_js=String('var s = "</script><!--<script>alert(1)</script>";'),
        css=String('body > p { content: "</style>"; }'),
    )
    assert_equal(
        render_to_string(box).html,
        (
            "<article><script>if (a < b && c > 0)"
            ' alert("hi");</script><script>var s ='
            ' "<\\/script><\\!--<script>alert(1)<\\/script>";</script><style>body'
            ' > p { content: "\\3c /style>"; }</style></article>'
        ),
    )


def test_enum_union_dict_and_annotated_writable_struct() raises:
    var d1 = Dict[String, Int]()
    d1[String("alice")] = 95
    var d2 = Dict[String, Int]()
    d2[String("bob")] = 87

    var card = EnumUnionDictCard(
        role=.admin,
        target=.blank,
        status=.in_progress,
        badge_empty=.none(),
        badge_count=.count(7),
        badge_pill=.pill(Pill(String("Pro"))),
        badge_pair=.pair(String("lvl"), 3),
        scores=d1^,
        plain_dict=d2^,
        addr=AnnotatedWritableAddr(String("Paris")),
    )
    assert_equal(
        render_to_string(card).html,
        (
            '<article data-role="admin" target="_blank"><div'
            ' class="status">in-progress</div><div'
            ' class="badge_empty">none</div><div'
            ' class="badge_count">7</div><div class="badge_pill"><span'
            ' class="pill">Pro</span></div><div class="badge_pair">lvl'
            ' 3</div><dl class="scores"><dt>alice</dt><dd>95</dd></dl><div'
            ' class="plain_dict"><dl><dt>bob</dt><dd>87</dd></dl></div><div'
            ' class="addr"><div class="addr"><span'
            ' class="city">Paris</span></div></div></article>'
        ),
    )

    # struct_to_html on __enum / __union never leaks __enum_storage!
    assert_equal(struct_to_html(OrderStatus.shipped).html, "shipped")
    assert_equal(struct_to_html(RoleWritable.viewer).html, "viewer")
    assert_equal(struct_to_html(LinkTarget.blank).html, "_blank")
    assert_equal(struct_to_html(BadgeUnion.count(42)).html, "42")


def test_bare_items_and_no_double_li() raises:
    var box = ListControlsBox(
        menu=[MenuItem(String("Home")), MenuItem(String("Docs"))],
        rows=[RowRecord(1, String("A"), 0), RowRecord(2, String("B"), 0)],
        pills=[Pill(String("Mojo")), Pill(String("HTML"))],
    )
    assert_equal(
        render_to_string(box).html,
        (
            "<article>"
            '<ul class="menu">'
            '<li class="menu-item">Home</li>'
            '<li class="menu-item">Docs</li>'
            "</ul>"
            "<tbody>"
            "<tr><td>1</td><td>A</td></tr>"
            "<tr><td>2</td><td>B</td></tr>"
            "</tbody>"
            '<div class="pills">'
            '<span class="pill">Mojo</span>'
            '<span class="pill">HTML</span>'
            "</div>"
            "</article>"
        ),
    )


def test_zero_copy_list_move_only_and_static_size_hint() raises:
    # 1. List[MoveOnly] & Array[MoveOnly, 2] compile and render cleanly!
    var m_items = List[MoveOnlyCard]()
    m_items.append(MoveOnlyCard(String("one")))
    m_items.append(MoveOnlyCard(String("two")))
    var m_fixed: Array[MoveOnlyCard, 2] = [
        MoveOnlyCard(String("x")),
        MoveOnlyCard(String("y")),
    ]
    var holder = MoveOnlyHolder(m_items^, m_fixed^)
    assert_equal(
        render_to_string(holder).html,
        (
            "<article>"
            "<ul>"
            "<li><article><span>one</span></article></li>"
            "<li><article><span>two</span></article></li>"
            "</ul>"
            "<div>"
            "<article><span>x</span></article>"
            "<article><span>y</span></article>"
            "</div>"
            "</article>"
        ),
    )

    # 2. Span[MoveOnly] also works zero-copy!
    var m_span_src = List[MoveOnlyCard]()
    m_span_src.append(MoveOnlyCard(String("sp")))
    var sh = MoveOnlySpanHolder(Span(m_span_src))
    assert_equal(
        render_to_string(sh).html,
        "<article><ul><li><article><span>sp</span></article></li></ul></article>",
    )

    # 3. Fmt[...] on parent Attr + Cls/Id/StaticAttr on undecorated semantic field
    var fas = FmtAttrAndSemanticCls(String('A "B"'), String("Body"))
    assert_equal(
        render_to_string(fas).html,
        (
            '<article title="[A &quot;B&quot;]">'
            '<div id="sem-f" class="body highlight" role="note">Body</div>'
            "</article>"
        ),
    )

    # 4. Zero copies when rendering List[CopyCountItem] (copies == 0!)
    var z_items = List[CopyCountItem]()
    z_items.append(CopyCountItem(String("alpha")))
    z_items.append(CopyCountItem(String("beta")))
    var zbox = ZeroCopyListBox(z_items^)
    assert_equal(
        render_to_string(zbox).html,
        "<article><ul><li>alpha:0</li><li>beta:0</li></ul></article>",
    )

    # 3. Non-recursive static_size_hint > 0 on reflected Render structs
    assert_true(UserCard.static_size_hint > 0)
    assert_true(NavLink.static_size_hint > 0)
    assert_true(TreeNode.static_size_hint > 0)


def test_self_recursive_tree_node_default_render() raises:
    var leaf = TreeNode(String("leaf"), List[TreeNode]())
    var kids = List[TreeNode]()
    kids.append(leaf^)
    var root = TreeNode(String("root"), kids^)
    assert_equal(
        render_to_string(root).html,
        (
            "<article><span>root</span>"
            "<ul><li><article><span>leaf</span></article></li></ul>"
            "</article>"
        ),
    )


@__annotation(Html(.div, cls="wallet"))
@fieldwise_init
struct OptionalFmtWallet(Copyable, Movable, Render):
    @__annotation(DataAttr["cents"](), Fmt[UsdFormatter]())
    var attr_cents: Optional[Int]

    @__annotation(
        Field(.el(.span), cls="balance", default="$0.00"), Fmt[UsdFormatter]()
    )
    var balance: Optional[Int]

    @__annotation(Field(.el(.span), cls="bonus"), Fmt[UsdFormatter]())
    var bonus: Optional[Int]


def test_fmt_on_optional_fields() raises:
    var full = OptionalFmtWallet(
        attr_cents=Optional[Int](1250),
        balance=Optional[Int](905),
        bonus=Optional[Int](50),
    )
    assert_equal(
        render_to_string(full).html,
        (
            '<div class="wallet" data-cents="$12.50">'
            '<span class="balance">$9.05</span>'
            '<span class="bonus">$0.50</span>'
            "</div>"
        ),
    )

    var empty_w = OptionalFmtWallet(
        attr_cents=None,
        balance=None,  # triggers Default["$0.00"]
        bonus=None,  # no Default -> empty <span></span>
    )
    assert_equal(
        render_to_string(empty_w).html,
        (
            '<div class="wallet">'
            '<span class="balance">$0.00</span>'
            '<span class="bonus"></span>'
            "</div>"
        ),
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
