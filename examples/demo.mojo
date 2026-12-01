"""End-to-end showcase combining all composable layers of `moud`."""

from moud import (
    Attr,
    DataAttr,
    Field,
    Html,
    Label,
    Render,
    Skip,
    StaticAttr,
    Template,
    Text,
    attr,
    attrs,
    borrow,
    button_type,
    classes,
    cls,
    cls_if,
    each_el,
    el,
    flag,
    html,
    http_method,
    id,
    input_type,
    render_to_string,
    svg_el,
    svg_sattr,
    table_of,
    void,
)


__enum MemberRole:
    case admin
    case member


@__annotation(
    Html(.a, cls="ext-link"),
    StaticAttr[.target, "_blank"](),
    StaticAttr[.rel, "noopener noreferrer"](),
)
@fieldwise_init
struct DocLink(Copyable, Movable, Render):
    @__annotation(Attr[.href]())
    var url: String

    @__annotation(Text())
    var label: String


@__annotation(Html(.article, cls="user-card"))
@fieldwise_init
struct MemberCard(Copyable, Movable, Render):
    @__annotation(DataAttr["id"]())
    var id: Int

    @__annotation(Field(.el(.h2), cls="name"))
    var name: String

    @__annotation(
        Field(.el(.p), cls="bio", skip_if_none=True, skip_if_empty=True)
    )
    var bio: Optional[String]

    @__annotation(Skip())
    var internal_hash: String


@fieldwise_init
struct MetricRow(Copyable, Movable):
    @__annotation(Label["Metric"]())
    var metric: String

    @__annotation(Label["Result"]())
    var value: String


@fieldwise_init
struct HeaderModel(Copyable, Movable):
    var title: String
    var role: MemberRole
    var featured: Bool
    var show_banner: Bool


comptime BannerView = Template[
    HeaderModel,
    """
    header.banner.featured?={featured} {
        @if show_banner {
            h1 { {title} }
        }
        @match role {
            .admin { span.badge { "Admin" } }
            .member { span.badge { "Member" } }
        }
    }
    """,
]


def main():
    var header = HeaderModel(
        title="Moud Demo — Zero-Cost HTML in Mojo",
        role=.admin,
        featured=True,
        show_banner=True,
    )
    var member = MemberCard(
        id=1,
        name="Ada & Lovelace",
        bio=String("Compile-time-first HTML."),
        internal_hash="secret",
    )
    var metrics = [
        MetricRow("Template parsing at runtime", "0 ns"),
        MetricRow("Static HTML storage", ".rodata"),
    ]
    var highlights = [String("Zero heap allocs"), String("IDE errors first")]
    var docs_link = DocLink("https://mojolang.org", "Mojo Docs")

    var check_icon = el[.svg](
        attrs(
            svg_sattr[.xmlns, "http://www.w3.org/2000/svg"](),
            svg_sattr[.view_box, "0 0 16 16"](),
            cls["icon"](),
        ),
        svg_el[.path](svg_sattr[.d, "M2 8 L6 12 L14 4"]()),
    )

    var form = el[.form](
        attrs(http_method[.post](), attr[.action, "/subscribe"]()),
        void[.input](
            attrs(
                input_type[.email](),
                attr[.name, "email"](),
                flag[.required](),
            )
        ),
        el[.button](
            attrs(
                button_type[.submit](),
                classes("btn", cls_if(True, "btn-primary")),
            ),
            check_icon^,
            "Join",
        ),
        borrow(docs_link),
    )

    var stats_section = el[.section](
        attrs(id["stats"](), cls["panel"]()),
        table_of[id="perf-grid", cls="metrics"](Span(metrics)),
        form^,
    )

    var page = html[
        """
        @doctype;
        html lang="en" {
            head {
                meta charset="utf-8";
                title { {} }
            }
            body.container {
                {}
                main {
                    {}
                    {}
                    {}
                }
            }
        }
        """
    ](
        borrow(header.title),
        BannerView.view(header),
        borrow(member),
        el[.ul](cls["highlights"](), each_el[.li](highlights)),
        stats_section^,
    )

    print(render_to_string(page))
