"""Zero-cost rendering benchmark comparing all `moud` layers against hand-written `Writer` code."""

from std.time import perf_counter_ns

from moud import (
    Cls,
    DataAttr,
    EscapingWriter,
    Flag,
    Render,
    SkipIfNone,
    Tag,
    Template,
    attrs,
    borrow,
    cls,
    data,
    each_el,
    el,
    flag,
    html_stream,
    render_to,
    when,
)


@__annotation(Tag[.article](), Cls["user-card"]())
@fieldwise_init
struct BenchUser(Copyable, Movable, Render):
    @__annotation(DataAttr["id"]())
    var id: Int

    @__annotation(Flag[.hidden]())
    var hidden: Bool

    @__annotation(Tag[.h2](), Cls["name"]())
    var name: String

    @__annotation(Tag[.p](), Cls["bio"](), SkipIfNone())
    var bio: Optional[String]

    @__annotation(Tag[.ul](), Cls["tags"]())
    var tags: List[String]


def _render_handwritten(user: BenchUser, mut out: String):
    out.write_string(StaticString('<article class="user-card" data-id="'))
    var esc = EscapingWriter(out)
    user.id.write_to(esc)
    out.write_string(StaticString('"'))
    if user.hidden:
        out.write_string(StaticString(" hidden"))
    out.write_string(StaticString('><h2 class="name">'))
    user.name.write_to(esc)
    out.write_string(StaticString("</h2>"))
    if case .Some(ref b) = user.bio:
        out.write_string(StaticString('<p class="bio">'))
        b.write_to(esc)
        out.write_string(StaticString("</p>"))
    out.write_string(StaticString('<ul class="tags">'))
    for i in range(len(user.tags)):
        out.write_string(StaticString("<li>"))
        user.tags[i].write_to(esc)
        out.write_string(StaticString("</li>"))
    out.write_string(StaticString("</ul></article>"))


comptime BenchTemplate = Template[
    BenchUser,
    """
    article.user-card data-id={id} hidden?={hidden} {
        h2.name { {name} }
        @if bio {
            p.bio { {bio} }
        }
        ul.tags {
            @for tag in tags {
                li { {tag} }
            }
        }
    }
    """,
]


def _render_stream(user: BenchUser, mut out: String):
    var s = html_stream(out)
    with s.open[.article](
        attrs(
            cls["user-card"](),
            data["id"](user.id),
            flag[.hidden](user.hidden),
        )
    ) as card:
        card.el[.h2](cls["name"](), user.name)
        if case .Some(ref b) = user.bio:
            card.el[.p](cls["bio"](), b)
        with card.open[.ul](cls["tags"]()) as ul:
            for i in range(len(user.tags)):
                ul.el[.li](user.tags[i])


def _render_dom(user: BenchUser, mut out: String):
    var node = el[.article](
        attrs(
            cls["user-card"](),
            data["id"](user.id),
            flag[.hidden](user.hidden),
        ),
        el[.h2](cls["name"](), borrow(user.name)),
        when(
            user.bio is not None,
            el[.p](cls["bio"](), borrow(user.bio)),
        ),
        el[.ul](cls["tags"](), each_el[.li](user.tags)),
    )
    render_to(node, out)


def main():
    var user = BenchUser(
        id=1042,
        hidden=False,
        name=String("Ada Lovelace & Friends"),
        bio=String("Author of the first algorithm for the Analytical Engine."),
        tags=[
            String("Mojo"),
            String("HTML5"),
            String("Comptime"),
            String("SIMD"),
        ],
    )

    # Verify all 5 implementations emit byte-for-byte identical HTML!
    var h_out = String()
    var t_out = String()
    var s_out = String()
    var r_out = String()
    var d_out = String()
    _render_handwritten(user, h_out)
    BenchTemplate.render_to(user, t_out)
    _render_stream(user, s_out)
    render_to(user, r_out)
    _render_dom(user, d_out)

    if h_out != t_out or h_out != s_out or h_out != r_out or h_out != d_out:
        print("MISMATCH!")
        print("handwritten:", h_out)
        print("template:   ", t_out)
        print("stream:     ", s_out)
        print("reflect:    ", r_out)
        print("dom:        ", d_out)
        return

    comptime iters = 200_000
    var buf = String(capacity_bytes=512)
    var sink: Int = 0

    var t0 = perf_counter_ns()
    for _ in range(iters):
        buf.resize(0)
        _render_handwritten(user, buf)
        sink += buf.byte_length()
    var dt_hand = Float64(perf_counter_ns() - t0) / Float64(iters)

    t0 = perf_counter_ns()
    for _ in range(iters):
        buf.resize(0)
        BenchTemplate.render_to(user, buf)
        sink += buf.byte_length()
    var dt_tmpl = Float64(perf_counter_ns() - t0) / Float64(iters)

    t0 = perf_counter_ns()
    for _ in range(iters):
        buf.resize(0)
        render_to(user, buf)
        sink += buf.byte_length()
    var dt_reflect = Float64(perf_counter_ns() - t0) / Float64(iters)

    t0 = perf_counter_ns()
    for _ in range(iters):
        buf.resize(0)
        _render_stream(user, buf)
        sink += buf.byte_length()
    var dt_stream = Float64(perf_counter_ns() - t0) / Float64(iters)

    t0 = perf_counter_ns()
    for _ in range(iters):
        buf.resize(0)
        _render_dom(user, buf)
        sink += buf.byte_length()
    var dt_dom = Float64(perf_counter_ns() - t0) / Float64(iters)

    var payload_bytes = h_out.byte_length()
    print(
        t"Output: {payload_bytes} bytes (verified byte-for-byte identical"
        t" across all 5 methods; sink={sink})"
    )
    print(t"  Hand-written Writer:        {dt_hand} ns/render")
    print(t"  Layer 3 Template[T, dsl]:   {dt_tmpl} ns/render")
    print(t"  Layer 4 Reflect Render:     {dt_reflect} ns/render")
    print(t"  Layer 2b HtmlStream (with): {dt_stream} ns/render")
    print(t"  Layer 2 Typed DOM tree:     {dt_dom} ns/render")
