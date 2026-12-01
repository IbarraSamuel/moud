"""End-to-end showcase combining all composable layers of `moud`."""

from moud import (
    Attr,
    Cls,
    DataAttr,
    Flag,
    Render,
    Skip,
    SkipIfNone,
    Tag,
    Template,
    attrs,
    button_type,
    cls,
    doctype,
    el,
    fragment,
    http_method,
    id,
    input_type,
    link_target,
    render_to_string,
    sattr,
    sflag,
    table_of,
    void,
)


@__annotation(Tag[.article](), Cls["user-card"]())
@fieldwise_init
struct MemberCard(Copyable, Movable, Render):
    @__annotation(DataAttr["id"]())
    var id: Int

    @__annotation(Tag[.h2](), Cls["name"]())
    var name: String

    @__annotation(Tag[.p](), Cls["bio"](), SkipIfNone())
    var bio: Optional[String]

    @__annotation(Skip())
    var internal_hash: String


@fieldwise_init
struct MetricRow(Copyable, Movable):
    var metric: String
    var value: String


@fieldwise_init
struct PageModel(Copyable, Movable):
    var title: String
    var member: MemberCard
    var show_banner: Bool


comptime PageShell = Template[
    PageModel,
    """
    @doctype;
    html lang="en" {
        head {
            meta charset="utf-8";
            title { {title} }
        }
        body.container {
            @if show_banner {
                header.banner { h1 { {title} } }
            }
            main { {member} }
        }
    }
    """,
]


def main():
    var model = PageModel(
        title=String("Moud Demo — Zero-Cost HTML in Mojo"),
        member=MemberCard(
            id=1,
            name=String("Ada & Lovelace"),
            bio=String("Compile-time-first HTML."),
            internal_hash=String("secret"),
        ),
        show_banner=True,
    )

    var metrics = [
        MetricRow(String("Template parsing at runtime"), String("0 ns")),
        MetricRow(String("Static HTML storage"), String(".rodata")),
    ]

    var form = el[.form](
        attrs(http_method[.post](), sattr[.action, "/subscribe"]()),
        void[.input](
            attrs(
                input_type[.email](),
                sattr[.name, "email"](),
                sflag[.required](),
            )
        ),
        el[.button](attrs(button_type[.submit]()), "Join"),
        el[.a](
            attrs(
                sattr[.href, "https://mojolang.org"](), link_target[.blank]()
            ),
            "Mojo Docs",
        ),
    )

    var full = fragment(
        PageShell.render(model),
        el[.section](
            attrs(id["stats"](), cls["panel"]()),
            table_of[cls="metrics"](Span(metrics)),
            form^,
        ),
    )

    print(render_to_string(full).html)
