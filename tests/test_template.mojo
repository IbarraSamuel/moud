"""Tests for Layer 3: strict comptime-compiled Maud DSL (`Template`, `BoundTemplate`, `html`)."""

from std.testing import TestSuite, assert_equal

from moud import (
    BoundTemplate,
    Template,
    el,
    html,
    raw_static,
    render_to_string,
)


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
