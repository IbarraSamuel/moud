"""Tests for Layer 3: strict comptime-compiled Maud DSL (`Template`, `BorrowedTemplate`, `BoundTemplate`, `html`)."""

from std.collections import Set
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    BorrowedTemplate,
    BoundTemplate,
    ErrorKind,
    Field,
    Html,
    InputType,
    LinkTarget,
    Markup,
    Render,
    Template,
    cls,
    el,
    fragment,
    html,
    raw_static,
    render_to,
    render_to_string,
)
from moud.template.parser import compile_measure


# ===-----------------------------------------------------------------------===#
# Test Models
# ===-----------------------------------------------------------------------===#


@fieldwise_init
struct Address(Copyable, Movable):
    var city: String
    var country: String


@fieldwise_init
struct TagItem(Copyable, Movable):
    var label: String
    var featured: Bool
    var tooltip: Optional[String]


@fieldwise_init
struct Profile(Copyable, Movable):
    var id: Int
    var name: String
    var bio: Optional[String]
    var is_admin: Bool
    var disabled: Bool
    var address: Address
    var tags: List[TagItem]
    var raw_badge: String


struct CopyCounter(Copyable, Movable, Writable):
    var label: String
    var copies: Int

    def __init__(out self, var label: String):
        self.label = label^
        self.copies = 0

    def __init__(out self, *, copy: Self):
        self.label = copy.label.copy()
        self.copies = copy.copies + 1

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.label, "(copies=", self.copies, ")")


struct MoveOnlyTag(Movable):
    var name: String

    def __init__(out self, var name: String):
        self.name = name^


struct MoveOnlyGroup(Movable):
    var title: String
    var tags: List[MoveOnlyTag]

    def __init__(out self, var title: String, var tags: List[MoveOnlyTag]):
        self.title = title^
        self.tags = tags^


__enum OrderStatus:
    case active
    case in_progress
    case archived


__enum Priority(Writable):
    case low
    case high


__union ContentBlock(Movable):
    case text(String)
    case items(List[MoveOnlyTag])
    case empty()


__union AttrTag(Copyable, Movable):
    case named(String)
    case none()


@fieldwise_init
struct DeepL4(Copyable, Movable):
    var code: String
    var enabled: Bool
    var note: Optional[String]


@fieldwise_init
struct DeepL3(Copyable, Movable):
    var l4: DeepL4


@fieldwise_init
struct DeepL2(Copyable, Movable):
    var l3: DeepL3
    var tags: List[String]


@fieldwise_init
struct DeepRoot(Copyable, Movable):
    var l2: DeepL2


@fieldwise_init
struct ScriptStyleModel(Copyable, Movable):
    var js_val: String
    var raw_js: String
    var css_font: String
    var raw_css: String


def _dummy_cb(x: Int) -> Int:
    return x


@fieldwise_init
struct StructWithFnField(Copyable, Movable):
    var cb: def(Int) thin -> Int
    var title: String


@fieldwise_init
struct ShadowModel(Copyable, Movable):
    var tag: Bool
    var tags: List[String]
    var flags: List[Bool]


@fieldwise_init
struct ClassModel(Copyable, Movable):
    var active: Bool
    var err: Bool
    var extra: String
    var opt_cls: Optional[String]
    var theme: String
    var id: Int
    var tab: String


@fieldwise_init
struct ElifModel(Copyable, Movable):
    var is_admin: Bool
    var is_mod: Bool
    var is_muted: Bool


@fieldwise_init
struct EnumSlotModel(Copyable, Movable):
    var status: OrderStatus
    var priority: Priority
    var target: LinkTarget
    var input_kind: InputType
    var attr_tag: AttrTag


struct MatchPage(Movable):
    var status: OrderStatus
    var block: ContentBlock
    var opt_tags: Optional[List[String]]

    def __init__(
        out self,
        status: OrderStatus,
        var block: ContentBlock,
        var opt_tags: Optional[List[String]],
    ):
        self.status = status
        self.block = block^
        self.opt_tags = opt_tags^


@fieldwise_init
struct CopyListModel(Copyable, Movable):
    var items: List[CopyCounter]
    var fixed: Array[CopyCounter, 2]


struct MoveOnlyPage(Movable):
    var heading: String
    var groups: List[MoveOnlyGroup]

    def __init__(
        out self, var heading: String, var groups: List[MoveOnlyGroup]
    ):
        self.heading = heading^
        self.groups = groups^


@fieldwise_init
struct SetModel(Copyable, Movable):
    var keys: Set[String]


@fieldwise_init
struct SpanMoveModel[mut: Bool, //, origin: Origin[mut=mut]](Copyable, Movable):
    var items: Span[MoveOnlyTag, Self.origin]


@fieldwise_init
struct BadAttrModel(Copyable, Movable):
    var markup: Markup
    var flag: Bool
    var items: List[String]


# ===-----------------------------------------------------------------------===#
# Original core tests (preserved byte-for-byte)
# ===-----------------------------------------------------------------------===#


def test_positional_html_template() raises:
    var name = String("Ada <Lovelace>")
    var count = 42
    var node = html[
        """
        @doctype;
        // Maud-style comments & CSS selectors
        article.card.featured#hero data-kind="user" {
            h1 class="extra" { "Hello, " {} "!" }
            .meta { "Posts: " {} }
            br;
            p { @raw {} }
        }
    """
    ](name^, count, raw_static("<em>verified</em>"))

    assert_equal(
        render_to_string(node).html,
        (
            "<!DOCTYPE html>"
            '<article id="hero" class="card featured" data-kind="user">'
            '<h1 class="extra">Hello, Ada &lt;Lovelace&gt;!</h1>'
            '<div class="meta">Posts: 42</div>'
            "<br>"
            "<p><em>verified</em></p>"
            "</article>"
        ),
    )


def test_class_merging_and_static_escaping() raises:
    var node = html[
        r"""
        div.a.b class="c d" title="X & Y" {
            "1 < 2 & \"3\""
            script { "const s = '</script>';" }
        }
    """
    ]()

    assert_equal(
        render_to_string(node).html,
        (
            '<div class="a b c d" title="X &amp; Y">'
            "1 &lt; 2 &amp; &quot;3&quot;"
            "<script>const s = '<\\/script>';</script>"
            "</div>"
        ),
    )


def test_struct_template_full_features() raises:
    comptime ProfileView = Template[
        Profile,
        """
        article.profile data-id={id} disabled?={disabled} title?={bio} {
            h2 { {name} }
            span.loc { {address.city} ", " {address.country} }
            @if is_admin {
                span.role { "Admin" }
            } @else {
                span.role { "Member" }
            }
            @if bio {
                p.bio { {bio} }
            }
            .badge { @raw {raw_badge} }
            ul.tags {
                @for tag in tags {
                    li title?={tag.tooltip} {
                        {tag.label}
                        @if tag.featured {
                            strong { "*" }
                        }
                    }
                }
            }
        }
        """,
    ]

    var p1 = Profile(
        id=7,
        name=String("Grace & Hopper"),
        bio=String("Compiler <pioneer>"),
        is_admin=True,
        disabled=False,
        address=Address(String("New York"), String("USA")),
        tags=[
            TagItem(String("COBOL"), True, String("Classic")),
            TagItem(String("Mojo"), False, None),
        ],
        raw_badge=String("<b>MVP</b>"),
    )

    assert_equal(
        ProfileView.render(p1).html,
        (
            '<article class="profile" data-id="7" title="Compiler'
            ' &lt;pioneer&gt;">'
            "<h2>Grace &amp; Hopper</h2>"
            '<span class="loc">New York, USA</span>'
            '<span class="role">Admin</span>'
            '<p class="bio">Compiler &lt;pioneer&gt;</p>'
            '<div class="badge"><b>MVP</b></div>'
            '<ul class="tags">'
            '<li title="Classic">COBOL<strong>*</strong></li>'
            "<li>Mojo</li>"
            "</ul>"
            "</article>"
        ),
    )

    var p2 = Profile(
        id=9,
        name=String("Alan"),
        bio=None,
        is_admin=False,
        disabled=True,
        address=Address(String("London"), String("UK")),
        tags=[],
        raw_badge=String("<i>OK</i>"),
    )

    assert_equal(
        ProfileView.render(p2).html,
        (
            '<article class="profile" data-id="9" disabled>'
            "<h2>Alan</h2>"
            '<span class="loc">London, UK</span>'
            '<span class="role">Member</span>'
            '<div class="badge"><i>OK</i></div>'
            '<ul class="tags"></ul>'
            "</article>"
        ),
    )


def test_bound_template_composes_with_dom() raises:
    var addr = Address(String("Austin"), String("USA"))
    var bound = BoundTemplate[Address, 'span.addr { {city} " / " {country} }'](
        addr^
    )
    var wrapped = el[.footer](bound^)
    assert_equal(
        render_to_string(wrapped).html,
        '<footer><span class="addr">Austin / USA</span></footer>',
    )


def test_custom_element_and_non_strict_attrs() raises:
    var node = html[
        (
            'my-widget x-alpine="open" hx-get="/api" { input type="email"'
            " required; }"
        ),
        strict_attrs=False,
    ]()
    assert_equal(
        render_to_string(node).html,
        (
            '<my-widget x-alpine="open" hx-get="/api">'
            '<input type="email" required>'
            "</my-widget>"
        ),
    )


# ===-----------------------------------------------------------------------===#
# P0 Security, Soundness & Zero-Copy Tests
# ===-----------------------------------------------------------------------===#


def test_script_and_style_dynamic_slots_and_split_literals() raises:
    comptime View = Template[
        ScriptStyleModel,
        """
        script { "const ok = a < /re/; const v = '" {js_val} "'; " @raw {raw_js} }
        style { "body { font: " {css_font} "; } " @raw {raw_css} }
        script { "<" "/script>" "<!--" }
        style { "<" "/style>" }
        """,
    ]

    var m = ScriptStyleModel(
        js_val=String("a < b && 'd' </script> <!--"),
        raw_js=String("alert('</SCRIPT><script>pwn()')"),
        css_font=String("'Helvetica'"),
        raw_css=String("/* </STYLE> */"),
    )
    assert_equal(
        View.render(m).html,
        (
            "<script>const ok = a < /re/; const v = 'a < b && 'd'"
            " <\\/script> <\\!--'; alert('<\\/SCRIPT><script>pwn()')</script>"
            "<style>body { font: 'Helvetica'; } /* \\3c /STYLE> */</style>"
            "<script><\\/script><\\!--</script>"
            "<style>\\3c /style></style>"
        ),
    )

    # Positional html[...] inside <script> also guards raw-text slots cleanly
    var pos_js = html['script { "const x = " {} ";" }'](String("'</script>'"))
    assert_equal(
        render_to_string(pos_js).html,
        "<script>const x = '<\\/script>';</script>",
    )


def test_class_merge_order_escapes_and_non_struct_fields() raises:
    # `class="..."` AFTER another attribute still merges with `.card`!
    var merged = html['div.card id="hero" class="featured" { "hi" }']()
    assert_equal(
        render_to_string(merged).html,
        '<div class="card featured" id="hero">hi</div>',
    )

    # Unknown escapes in string literals are preserved (regex `\d`, CSS `\2022`)
    var re_node = html[r"""script { "const re = /\d+\s+/;" }"""]()
    assert_equal(
        render_to_string(re_node).html,
        "<script>const re = /\\d+\\s+/;</script>",
    )

    # Single-quoted DSL strings allow unescaped `"` inside regular `"""..."""`
    var sq = html["""p { 'Hello "world" & Mojo' }"""]()
    assert_equal(
        render_to_string(sq).html,
        "<p>Hello &quot;world&quot; &amp; Mojo</p>",
    )

    # Struct containing an unused function-pointer field compiles cleanly
    comptime FnView = Template[StructWithFnField, "h1 { {title} }"]
    var s = StructWithFnField(_dummy_cb, String("Safe"))
    assert_equal(FnView.render(s).html, "<h1>Safe</h1>")

    # Dual bool/value HTML5 attrs (`download`, `crossorigin`, `popover`)
    var dual = html[
        """
        a href="/f" download { "DL" }
        a href="/f" download="r.pdf" { "DL2" }
        script src="/a.js" crossorigin {}
        div popover {}
        div popover="manual" {}
        """
    ]()
    assert_equal(
        render_to_string(dual).html,
        (
            '<a href="/f" download>DL</a>'
            '<a href="/f" download="r.pdf">DL2</a>'
            '<script src="/a.js" crossorigin></script>'
            "<div popover></div>"
            '<div popover="manual"></div>'
        ),
    )


def test_loop_shadowing_and_bare_loop_var_conditions() raises:
    comptime View = Template[
        ShadowModel,
        """
        ul {
            @for tag in tags {
                @if tag {
                    li { {tag} }
                }
            }
        }
        div {
            @for f in flags {
                button disabled?={f} { "Btn" }
            }
        }
        """,
    ]
    var m = ShadowModel(
        tag=False,
        tags=[String("hello"), String(""), String("world")],
        flags=[True, False],
    )
    assert_equal(
        View.render(m).html,
        (
            "<ul><li>hello</li><li>world</li></ul>"
            "<div><button disabled>Btn</button><button>Btn</button></div>"
        ),
    )


def test_zero_copy_for_loop_and_move_only_collections() raises:
    # 1. Verify copies == 0 on List[CopyCounter] and Array[CopyCounter, 2]
    comptime CopyView = Template[
        CopyListModel,
        """
        ul { @for it in items { li { {it} } } }
        ol { @for it in fixed { li { {it} } } }
        """,
    ]
    var xs = List[CopyCounter]()
    xs.append(CopyCounter(String("alpha")))
    xs.append(CopyCounter(String("beta")))
    var cm = CopyListModel(
        items=xs^,
        fixed=[CopyCounter(String("f1")), CopyCounter(String("f2"))],
    )
    assert_equal(
        CopyView.render(cm).html,
        (
            "<ul><li>alpha(copies=0)</li><li>beta(copies=0)</li></ul>"
            "<ol><li>f1(copies=0)</li><li>f2(copies=0)</li></ol>"
        ),
    )

    # 2. Verify MoveOnly nested List[MoveOnlyGroup] -> List[MoveOnlyTag] + index + @empty
    comptime MoveView = Template[
        MoveOnlyPage,
        """
        section {
            h1 { {heading} }
            @for gi, grp in groups {
                article data-g={gi} {
                    h2 { {grp.title} }
                    ul {
                        @for ti, tg in grp.tags {
                            li data-i={ti} { {tg.name} }
                        } @empty {
                            li.empty { "none" }
                        }
                    }
                }
            } @empty {
                p { "no groups" }
            }
        }
        """,
    ]
    var t1 = List[MoveOnlyTag]()
    t1.append(MoveOnlyTag(String("mojo")))
    t1.append(MoveOnlyTag(String("html")))
    var t2 = List[MoveOnlyTag]()
    var grps = List[MoveOnlyGroup]()
    grps.append(MoveOnlyGroup(String("Core"), t1^))
    grps.append(MoveOnlyGroup(String("Empty"), t2^))
    var mp = MoveOnlyPage(String("Board"), grps^)
    assert_equal(
        MoveView.render(mp).html,
        (
            "<section><h1>Board</h1>"
            '<article data-g="0"><h2>Core</h2><ul>'
            '<li data-i="0">mojo</li><li data-i="1">html</li>'
            "</ul></article>"
            '<article data-g="1"><h2>Empty</h2><ul>'
            '<li class="empty">none</li>'
            "</ul></article>"
            "</section>"
        ),
    )

    # 3. Verify empty outer list hits @empty
    var empty_page = MoveOnlyPage(String("Zero"), List[MoveOnlyGroup]())
    assert_equal(
        MoveView.render(empty_page).html,
        "<section><h1>Zero</h1><p>no groups</p></section>",
    )

    # 4. Verify Span[MoveOnlyTag] works zero-copy!
    var backing = List[MoveOnlyTag]()
    backing.append(MoveOnlyTag(String("s1")))
    backing.append(MoveOnlyTag(String("s2")))
    var sm = SpanMoveModel(Span(backing))
    comptime SpanView = Template[
        type_of(sm),
        "ul { @for x in items { li { {x.name} } } }",
    ]
    assert_equal(SpanView.render(sm).html, "<ul><li>s1</li><li>s2</li></ul>")

    # 5. Verify Iterable fallback on Set[String]
    var s = Set[String]()
    s.add(String("only"))
    comptime SetView = Template[
        SetModel,
        "ul { @for k in keys { li { {k} } } }",
    ]
    assert_equal(SetView.render(SetModel(s^)).html, "<ul><li>only</li></ul>")


def test_user_enum_and_union_slots() raises:
    comptime View = Template[
        EnumSlotModel,
        """
        a target={target} data-status={status} data-prio={priority} data-tag={attr_tag} {
            input type={input_kind};
            span { {status} " / " {priority} " / " {attr_tag} }
        }
        """,
    ]
    var m = EnumSlotModel(
        status=.in_progress,
        priority=.high,
        target=.blank,
        input_kind=.datetime_local,
        attr_tag=AttrTag.named(String("beta")),
    )
    assert_equal(
        View.render(m).html,
        (
            '<a target="_blank" data-status="in-progress" data-prio="high"'
            ' data-tag="beta">'
            '<input type="datetime-local">'
            "<span>in-progress / high / beta</span>"
            "</a>"
        ),
    )


# ===-----------------------------------------------------------------------===#
# P1 Unified FieldPath, Control Flow, Class Toggling, Compound Attrs, View, SVG
# ===-----------------------------------------------------------------------===#


def test_deep_paths_if_not_elif_and_nested_for_in_path() raises:
    comptime DeepView = Template[
        DeepRoot,
        """
        div data-code={l2.l3.l4.code} disabled?={l2.l3.l4.enabled} title?={l2.l3.l4.note} {
            @if l2.l3.l4.enabled {
                span { {l2.l3.l4.code} }
            }
            @if not l2.l3.l4.enabled {
                span { "OFF" }
            }
            ul {
                @for t in l2.tags {
                    li { {t} }
                }
            }
        }
        """,
    ]
    var r = DeepRoot(
        DeepL2(
            DeepL3(DeepL4(String("X42"), True, String("tip"))),
            [String("t1"), String("t2")],
        )
    )
    assert_equal(
        DeepView.render(r).html,
        (
            '<div data-code="X42" disabled title="tip">'
            "<span>X42</span>"
            "<ul><li>t1</li><li>t2</li></ul>"
            "</div>"
        ),
    )

    # @elif chain + @if not
    comptime RoleView = Template[
        ElifModel,
        """
        @if is_admin {
            span { "Admin" }
        } @elif is_mod {
            span { "Mod" }
        } @elif not is_muted {
            span { "Member" }
        } @else {
            span { "Muted" }
        }
        """,
    ]
    assert_equal(
        RoleView.render(ElifModel(True, False, False)).html,
        "<span>Admin</span>",
    )
    assert_equal(
        RoleView.render(ElifModel(False, True, False)).html,
        "<span>Mod</span>",
    )
    assert_equal(
        RoleView.render(ElifModel(False, False, False)).html,
        "<span>Member</span>",
    )
    assert_equal(
        RoleView.render(ElifModel(False, False, True)).html,
        "<span>Muted</span>",
    )


def test_class_toggling_merging_tailwind_and_compound_attrs() raises:
    comptime View = Template[
        ClassModel,
        """
        article.card.active?={active}.err?={err} class={extra} {
            a.nav class?={opt_cls} href=("/users/" {id} "/edit?tab=" {tab}) { "Edit" }
            div.only-dyn.active?={active} {}
            span.bg-[#1da1f2].text-[1.5rem]."p-2.5" class=("theme-" {theme}) { "TW" }
        }
        """,
    ]

    var m1 = ClassModel(
        active=True,
        err=False,
        extra=String("shadow-md"),
        opt_cls=String("selected"),
        theme=String("dark"),
        id=42,
        tab=String("bio&info"),
    )
    assert_equal(
        View.render(m1).html,
        (
            '<article class="card active shadow-md"><a class="nav selected"'
            ' href="/users/42/edit?tab=bio&amp;info">Edit</a><div'
            ' class="only-dyn active"></div><span class="bg-[#1da1f2]'
            ' text-[1.5rem] p-2.5 theme-dark">TW</span></article>'
        ),
    )

    # Empty extra / None opt_cls / False active -> no trailing spaces!
    var m2 = ClassModel(
        active=False,
        err=False,
        extra=String(""),
        opt_cls=None,
        theme=String("light"),
        id=1,
        tab=String("home"),
    )
    assert_equal(
        View.render(m2).html,
        (
            '<article class="card"><a class="nav"'
            ' href="/users/1/edit?tab=home">Edit</a><div'
            ' class="only-dyn"></div><span class="bg-[#1da1f2] text-[1.5rem]'
            ' p-2.5 theme-light">TW</span></article>'
        ),
    )

    # Dynamic-only conditional class emits NO empty `class=""` when all False
    comptime BareCond = Template[
        ClassModel, "div.active?={active}.err?={err} {}"
    ]
    assert_equal(BareCond.render(m2).html, "<div></div>")
    assert_equal(BareCond.render(m1).html, '<div class="active"></div>')


def test_template_view_bind_size_hints_and_positional_parity() raises:
    comptime AddrView = Template[
        Address,
        'span.addr { {city} " / " {country} }',
    ]
    assert_true(AddrView.static_size_hint > 0)

    # Template.view borrows `addr` with 0 copies and keeps `addr` alive!
    var addr = Address(String("Berlin"), String("DE"))
    var v = AddrView.view(addr)
    assert_true(type_of(v).static_size_hint == AddrView.static_size_hint)
    var doc = el[.footer](v)
    assert_equal(
        render_to_string(doc).html,
        '<footer><span class="addr">Berlin / DE</span></footer>',
    )
    # `addr` is still owned and valid here!
    assert_equal(addr.city, "Berlin")

    # Template.view also works on MoveOnly structs!
    comptime MoveHeading = Template[MoveOnlyPage, "h2 { {heading} }"]
    var mp = MoveOnlyPage(String("Borrowed"), List[MoveOnlyGroup]())
    assert_equal(
        render_to_string(fragment(MoveHeading.view(mp))).html,
        "<h2>Borrowed</h2>",
    )
    assert_equal(mp.heading, "Borrowed")

    # Template.bind takes ownership without duplicating DSL + has static_size_hint > 0
    var b = AddrView.bind(addr^)
    assert_true(type_of(b).static_size_hint == AddrView.static_size_hint)
    assert_equal(
        render_to_string(b).html,
        '<span class="addr">Berlin / DE</span>',
    )

    # Positional html[...]: indexed slot reuse `{0}`, `?=`, `.active?={}`, compound attrs, `static_size_hint > 0`
    var pnode = html[
        """
        a.btn.active?={1} href=("/u/" {0}) title?={2} { "Go " {0} }
        button disabled?={3} { "Save" }
        """
    ](String("ada"), True, Optional[String](String("Profile")), False)
    assert_true(type_of(pnode).static_size_hint > 0)
    assert_equal(
        render_to_string(pnode).html,
        (
            '<a class="btn active" href="/u/ada" title="Profile">Go ada</a>'
            "<button>Save</button>"
        ),
    )


def test_inline_svg_and_relaxed_alpine_attrs() raises:
    # Strict mode accepts inline <svg> + SvgTag + SvgAttr (including camelCase viewBox!)
    var icon = html[
        """
        svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" {
            g stroke="currentColor" stroke-width="2" {
                path d="M5 12h14";
                circle cx="12" cy="12" r="9";
            }
        }
        """
    ]()
    assert_equal(
        render_to_string(icon).html,
        (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"'
            ' fill="none">'
            '<g stroke="currentColor" stroke-width="2">'
            '<path d="M5 12h14"></path>'
            '<circle cx="12" cy="12" r="9"></circle>'
            "</g></svg>"
        ),
    )

    # strict_attrs=False accepts Alpine/Vue `@click`, `:class`, and dotted `x-on:click.prevent`
    var alpine = html[
        (
            'button @click="go()" :disabled="busy" x-on:click.prevent="save()"'
            ' { "Go" }'
        ),
        strict_attrs=False,
    ]()
    assert_equal(
        render_to_string(alpine).html,
        (
            '<button @click="go()" :disabled="busy"'
            ' x-on:click.prevent="save()">Go</button>'
        ),
    )


# ===-----------------------------------------------------------------------===#
# P2 Native `@match` on `__enum`, `__union`, and `Optional[List[T]]`
# ===-----------------------------------------------------------------------===#


def test_native_match_enum_union_and_optional_list() raises:
    comptime View = Template[
        MatchPage,
        """
        section {
            @match status {
                .active { span.st { "Active" } }
                .in_progress { span.st { "Working" } }
                .archived { span.st { "Done" } }
            }
            @match status {
                .active { b { "LIVE" } }
                _ { i { "OTHER" } }
            }
            @match block {
                .text(msg) { p { {msg} } }
                .items(xs) {
                    ul {
                        @for i, it in xs {
                            li data-idx={i} { {it.name} }
                        }
                    }
                }
                .empty { span.none { "empty" } }
            }
            @match opt_tags {
                .some(list) {
                    ol { @for t in list { li { {t} } } }
                }
                .none {
                    p.no-tags { "none" }
                }
            }
        }
        """,
    ]

    var tags = List[MoveOnlyTag]()
    tags.append(MoveOnlyTag(String("fast")))
    tags.append(MoveOnlyTag(String("safe")))
    var opt_list: List[String] = [String("a"), String("b")]
    var p1 = MatchPage(
        status=.active,
        block=ContentBlock.items(tags^),
        opt_tags=opt_list^,
    )
    assert_equal(
        View.render(p1).html,
        (
            "<section>"
            '<span class="st">Active</span>'
            "<b>LIVE</b>"
            '<ul><li data-idx="0">fast</li><li data-idx="1">safe</li></ul>'
            "<ol><li>a</li><li>b</li></ol>"
            "</section>"
        ),
    )

    var p2 = MatchPage(
        status=.archived,
        block=ContentBlock.text(String("Hello <world>")),
        opt_tags=None,
    )
    assert_equal(
        View.render(p2).html,
        (
            "<section>"
            '<span class="st">Done</span>'
            "<i>OTHER</i>"
            "<p>Hello &lt;world&gt;</p>"
            '<p class="no-tags">none</p>'
            "</section>"
        ),
    )

    var p3 = MatchPage(
        status=.in_progress,
        block=ContentBlock.empty(),
        opt_tags=None,
    )
    assert_equal(
        View.render(p3).html,
        (
            "<section>"
            '<span class="st">Working</span>'
            "<i>OTHER</i>"
            '<span class="none">empty</span>'
            '<p class="no-tags">none</p>'
            "</section>"
        ),
    )


# ===-----------------------------------------------------------------------===#
# Compile-time diagnostics verification (`compile_measure` non-raising checks)
# ===-----------------------------------------------------------------------===#


def test_compile_diagnostics_and_safety_checks() raises:
    # 1. Attribute XSS via Render type rejected
    var o_attr_xss = compile_measure[
        BadAttrModel, 'div title={markup} { "x" }', False, True
    ]()
    assert_false(o_attr_xss.is_ok())
    assert_true("unrenderable_attr_field" in o_attr_xss.error_message())

    # 2. Boolean attribute with `=` slot rejected with `?=` hint
    var o_bool_eq = compile_measure[
        BadAttrModel, 'button disabled={flag} { "x" }', False, True
    ]()
    assert_false(o_bool_eq.is_ok())
    assert_true("bool_attr_value_slot" in o_bool_eq.error_message())
    assert_true("disabled?=" in o_bool_eq.error_message())

    # 3. Bare collection in `{items}` rejected with `@for` hint
    var o_coll = compile_measure[BadAttrModel, "ul { {items} }", False, True]()
    assert_false(o_coll.is_ok())
    assert_true("unrenderable_field" in o_coll.error_message())
    assert_true("@for" in o_coll.error_message())

    # 4. Case-insensitive duplicate attribute rejected (both strict data-* and non-strict CLASS/class)
    var o_ci_dup = compile_measure[
        NoneType, 'div data-X="a" data-x="b" {}', True, True
    ]()
    assert_false(o_ci_dup.is_ok())
    assert_true("duplicate_attr" in o_ci_dup.error_message())
    var o_ci_cls = compile_measure[
        NoneType, 'div CLASS="a" class="b" {}', True, False
    ]()
    assert_false(o_ci_cls.is_ok())
    assert_true("duplicate_attr" in o_ci_cls.error_message())

    # 5. Non-exhaustive @match rejected naming missing case
    var o_match_ne = compile_measure[
        MatchPage,
        "@match status { .active { p {} } .in_progress { p {} } }",
        False,
        True,
    ]()
    assert_false(o_match_ne.is_ok())
    assert_true("non_exhaustive_match" in o_match_ne.error_message())
    assert_true(".archived" in o_match_ne.error_message())

    # 6. Unknown @match case rejected
    var o_match_unk = compile_measure[
        MatchPage,
        "@match status { .bogus { p {} } _ { p {} } }",
        False,
        True,
    ]()
    assert_false(o_match_unk.is_ok())
    assert_true("unknown_match_case" in o_match_unk.error_message())

    # 7. Caret `^` and offending line shown in multiline diagnostic
    var o_caret = compile_measure[
        NoneType,
        """
        div {
            badtag {}
        }
        """,
        True,
        True,
    ]()
    assert_false(o_caret.is_ok())
    var msg = o_caret.error_message()
    assert_true("badtag" in msg)
    assert_true("^" in msg)
    assert_true(" | " in msg)

    # 8. Unescaped quote inside Mojo `"""..."""` gives `r"""..."""` hint
    var o_quote_hint = compile_measure[
        NoneType,
        """p { "Hello \"world\"" }""",
        True,
        True,
    ]()
    assert_false(o_quote_hint.is_ok())
    assert_true('r"""' in o_quote_hint.error_message())

    # 9. Root dotted `disabled?={a.typo}` no longer silently compiles!
    var o_dotted_typo = compile_measure[
        Profile,
        'button disabled?={address.typo} { "x" }',
        False,
        True,
    ]()
    assert_false(o_dotted_typo.is_ok())
    assert_true("unknown_field" in o_dotted_typo.error_message())


@__annotation(Html(.aside))
@fieldwise_init
struct RenderAuthor(Copyable, Movable, Render):
    @__annotation(Field(.el(.span)))
    var name: String


@fieldwise_init
struct PageShellModel[B: Render & Movable & Deinitable](Movable):
    var title: String
    var author: RenderAuthor
    var meta_pair: Tuple[Int, String]
    var body: Self.B


def test_template_with_dom_element_fragment_and_render_struct_fields() raises:
    # 1. Generic model holding an Element[...] (with internal Tuple[*]) + Tuple field + user Render struct
    var card = el[.div](cls["card"](), "hello")
    var m1 = PageShellModel(
        String("Home"),
        RenderAuthor(String("Ada")),
        (1, String("v")),
        card^,
    )
    comptime Shell1 = Template[
        type_of(m1),
        """
        main {
            h1 { {title} " by " {author.name} }
            {author}
            section { {body} }
        }
        """,
    ]
    assert_equal(
        Shell1.render(m1).html,
        (
            "<main>"
            "<h1>Home by Ada</h1>"
            "<aside><span>Ada</span></aside>"
            '<section><div class="card">hello</div></section>'
            "</main>"
        ),
    )

    # 2. Generic model holding a Fragment[...] (heterogeneous Tuple[*] children)
    var frag = fragment(el[.p]("one"), el[.p]("two"))
    var m2 = PageShellModel(
        String("List"),
        RenderAuthor(String("Grace")),
        (2, String("w")),
        frag^,
    )
    comptime Shell2 = Template[
        type_of(m2),
        "article { header { {title} } {body} }",
    ]
    assert_equal(
        Shell2.render(m2).html,
        "<article><header>List</header><p>one</p><p>two</p></article>",
    )


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
