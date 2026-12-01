"""Tests for Layer 4: compile-time reflection & `@__annotation` struct-to-HTML engine."""

from std.testing import TestSuite, assert_equal

from moud import (
    Attr,
    Cls,
    DataAttr,
    Flag,
    Flatten,
    Id,
    Layout,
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
