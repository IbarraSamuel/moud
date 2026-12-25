# moud

Compile-time-first, zero-cost HTML & struct-to-HTML library for Mojo, inspired by Rust's [Maud](https://maud.lambda.xyz/).

`moud` replaces procedural macros with Mojo's native compile-time engine (`comptime`, `StaticString` parameters, `global_constant` `.rodata` baking, heterogeneous variadic packs, `enum`/`union` ADTs, linear `not Deinitable` RAII types, `__extension` zero-copy visitors, `reflect[T]`, and `@__annotation`) — delivering **IDE errors first, hard `comptime` errors second, and zero runtime template parsing**.

---

## Core Design Principles

1. **Zero-Cost `comptime` First**:
   - Opening/closing tags, static attributes, CSS class lists, reflection `<dt>`/`<th>` headers, and parsed Maud-style templates fold at compile time and live directly in binary `.rodata` via `get_static_string` and `global_constant`.
   - Dynamic trees live flat on the stack in heterogeneous `Tuple[*Children]` or tagged `union` values (`Either[A, B]`) and stream straight into any `Some[Writer]` (`String`, HTTP buffers, files, sockets) through a portable SIMD-accelerated `EscapingWriter` with zero intermediate `String` allocations.
   - Zero-copy collection iteration (`_RefVisit` `__extension` on `List`/`Span`/`Array`, `Borrow`, `Template.view`, `each_el`) eliminates hidden element copies and supports move-only (`MoveOnly`) collections across Layers 2, 3, and 4.
2. **Enums & Unions Everywhere**:
   - Closed HTML5 & SVG vocabularies (`ContainerTag`, `VoidTag`, `SvgTag`, `ValueAttr`, `BoolAttr`, `SvgAttr`, `InputType`, `HttpMethod`, `LinkTarget`, `ButtonType`, `Dir`, `LoadingMode`, `DecodingMode`, `CrossOrigin`, `ReferrerPolicy`, `AriaLive`, `EncType`, `FetchPriority`, `PreloadMode`, `ThScope`, `PopoverMode`, `AriaCurrent`, `Doctype`, `StructLayout`) are native Mojo `enum` types (1-byte `UInt8` discriminant, automatic `Equatable`/`Hashable`/`TrivialRegisterPassable`, plus runtime HTML wire values via `wire_value(self)` and `Writable`).
   - Contextual member syntax (`el[.article]`, `void[.br]`, `svg_el[.path]`, `Html(.article)`, `attr[.href]`, `input_type[.email]`, `link_target[.blank]`) gives instant IDE autocomplete and red-squiggle validation.
3. **Fail-Fast Error Hierarchy — Never Compile Invalid HTML**:
   - **Stage 1 — IDE / Type-System Errors (First)**: Unknown tags (`.h99`), void elements used as containers (`el[.br]`, `Tag[.br]`), children passed to void elements (`void[.br]("x")`), unknown attributes (`.herf`), invalid constrained values (`input_type[.emial]`), or forgetting `with` on a linear `TagScope` fail immediately in the type checker.
   - **Stage 2 — Hard `comptime assert` Errors (Second)**: String-based constructs (Web Component names, `data-*`/`aria-*`/`hx-*` suffixes, ASCII case-insensitive & nested duplicate attributes, multi-bare-attribute calls without `attrs(...)`, HTML comments with `--`, bare `List`/`Dict`/`Array`/`Span` passed as text, Maud DSL templates, `@match` exhaustiveness, attribute XSS, and misplaced/contradictory `@__annotation`s) are strictly validated at compile time with actionable `line:col` diagnostics.
   - **Stage 3 — Silent Runtime Fallbacks (Forbidden)**: Malformed templates, invalid annotations, or unguarded `</script>`/`<!--`/`</style>` sequences never slip into runtime output.

---

## Architecture

`moud` is organized into five composable layers built over one shared HTML5/SVG vocabulary (`src/vocab/`) and one `Writer`-based rendering core (`src/core/`):

```text
src/
├── _compat/      Isolated private Mojo compiler/stdlib hooks & Optional/Dict reflection helpers (audited by test-compat-audit)
├── vocab/        Layer 0 — Closed HTML5 & SVG enum vocabularies + WHATWG validators
├── core/         Layer 1 — Render trait, SIMD EscapingWriter, WHATWG RawTextWriter, Borrow, Markup, Either, Fragment, zero-copy _RefVisit/_DictVisit
├── dom/          Layer 2 — Zero-cost typed Element, VoidElement, SvgElement, single-attr shorthand, classes/cls_if, opt_aria/opt_svg_attr, when_some/either_lazy/each_el
├── stream/       Layer 2b — Linear `not Deinitable` RAII `with`-block HtmlStream (`TagScope`, `CustomTagScope`, `SvgTagScope`) + opt-in AnyStream bridge (`stream_node`/`each_stream`)
├── template/     Layer 3 — Strict comptime Maud DSL compiler (`Template[T, dsl]`, `Template.view`, `@match`, nested `@for`, `raw_text_block`, `html[dsl](...)`)
└── struct_html/  Layer 4 — reflect[T] + `@__annotation` (`Html`/`Field`/`Text`/`Fmt`/...) struct-to-HTML engine & `table_of(...)`
```

All layers share **Layer 0** as the single source of truth via `EnumLike._enum_case_names`: tag and attribute wire names (`class_` → `"class"`, `var_` → `"var"`, `aria_label` → `"aria-label"`, `SvgAttr.view_box` → `"viewBox"`, `LinkTarget.blank` → `"_blank"`) and DSL reverse lookups derive directly from the same `enum` definitions and cannot drift.

---

## Installation

`moud` is published as a pure-Mojo precompiled `.mojoc` package (zero Python runtime dependencies) targeting **Mojo `1.3.0`**.

### Pixi (`prefix.dev/mojo-forge`)

```toml
[workspace]
channels = ["https://conda.modular.com/max/", "https://prefix.dev/mojo-forge", "conda-forge"]
platforms = ["osx-arm64", "linux-64", "linux-aarch64"]

[dependencies]
mojo = "==1.3.0"
moud = "==1.3.0"
```

### Pixi (Git or Local Path Dependency)

```toml
[workspace]
preview = ["pixi-build"]

[dependencies]
mojo = "==1.3.0"
moud = { git = "https://github.com/IbarraSamuel/moud.git", tag = "v1.3.0" }
# Or for local development:
# moud = { path = "../moud" }
```

### Manual Precompilation

```bash
mkdir -p package
mojo precompile --Werror src/ -o package/moud.mojoc
mojo run --Werror -I package examples/demo.mojo
```

---

## Requirements & Setup

`moud` targets stable **Mojo `1.3.0`** (uses native `enum`, `union`, `not Deinitable` linear types, `__extension`, `reflect[T]`, `@__annotation`, `__accesses(...)`, `ImmSpan`, and unified closures) and is managed with [Pixi](https://pixi.sh).

```bash
git clone git@github.com:IbarraSamuel/moud.git
cd moud

# Precompile package to package/moud.mojoc (--Werror)
pixi run precompile

# Run all 76 unit tests + 97 compile-fail negative tests
pixi run tests

# Run full verification suite (tests + alloc_spy + mojoc consumer + compat audit + examples + bench build)
pixi run test-all

# Run the end-to-end showcase demo
pixi run demo

# Run the zero-cost rendering benchmark
pixi run bench
```

---

## Layer-by-Layer Guide

### 1. Struct-to-HTML via Reflection & `@__annotation` (Layer 4)

Any struct conforming to `Render` gets a zero-boilerplate, `.rodata`-folded `render_to` implementation backed by `reflect[Self]` (with non-recursive comptime `static_size_hint`). Customize it declaratively with either **consolidated `Html(...)` / `Field(...)` annotations** or **individual marker annotations** (`Tag`, `Void`, `Text`, `Attr`, `Flag`, `DataAttr`, `HxAttr`, `StaticAttr`, `StaticFlag`, `Cls`, `Id`, `Layout`, `Label`, `Default`, `Fmt[FieldFormatter]`, `BareItems`, `Skip`, `SkipIfNone`, `SkipIfEmpty`, `Raw`, `Flatten`):

```mojo
from moud import (
    Attr, BareItems, Cls, DataAttr, Default, Field, FieldFormatter, Flag,
    Flatten, Fmt, Html, HxAttr, Id, Label, Raw, Render, Skip, StaticAttr,
    StaticFlag, Tag, Text, Void, render_to_string,
)

# Bare inner text with Text() + static attrs -> <a class="ext-link" target="_blank" rel="noopener" href="...">Docs</a>
@__annotation(
    Html(.a, cls="ext-link"),
    StaticAttr[.target, "_blank"](),
    StaticAttr[.rel, "noopener"](),
)
@fieldwise_init
struct NavLink(Copyable, Movable, Render):
    @__annotation(Attr[.href]())
    var href: String
    @__annotation(Text())
    var label: String

# Zero-cost compile-time formatting hook
struct UsdFmt(FieldFormatter):
    @staticmethod
    def format_field[V: AnyType](value: V, mut writer: Some[Writer]):
        comptime assert V == Int
        var cents = rebind[Int](value)
        writer.write("$", cents // 100, ".", cents % 100)

@fieldwise_init
struct Location(Copyable, Movable):
    @__annotation(Field(.el(.span), cls="city"))
    var city: String
    @__annotation(Field(.el(.span), cls="country"))
    var country: String

@__annotation(Html(.article, id="featured", cls="user-card"), StaticAttr[.role, "region"]())
@fieldwise_init
struct UserCard(Copyable, Movable, Render):
    @__annotation(DataAttr["user-id"]())
    var id: Int                            # hoisted to parent opening tag: data-user-id="..."

    @__annotation(Attr[.class_]())
    var extra_cls: Optional[String]        # space-merged with struct cls="user-card ..."

    @__annotation(Flag[.hidden]())
    var archived: Bool                     # hoisted boolean attr: ` hidden` when True

    @__annotation(Field(.void(.img), cls="avatar"), Attr[.src](), StaticAttr[.alt, "Avatar"](), StaticAttr[.loading, "lazy"]())
    var avatar: Optional[String]           # omitted if None; else `<img class="avatar" alt="Avatar" loading="lazy" src="...">`

    @__annotation(Field(.el(.h2), cls="name"))
    var name: String

    @__annotation(Field(.el(.p), cls="bio", skip_if_none=True, skip_if_empty=True))
    var bio: Optional[String]              # omits `<p>` when None or empty

    @__annotation(Field(.el(.span), cls="balance", default="$0.00"), Fmt[UsdFmt]())
    var cents: Optional[Int]

    @__annotation(Field(.el(.ul), cls="skills"))
    var skills: List[String]               # zero-copy _RefVisit; auto-renders `<li>...</li>` (use BareItems() to suppress)

    @__annotation(Flatten())
    var location: Location                 # hoists child attrs to parent & inherits parent Layout

    @__annotation(Skip())
    var secret_token: String               # excluded completely at compile time
```

- **Native Mojo types**: `List[T]`/`Span[T]`/`Array[T, N]` (including `MoveOnly` elements!) iterate with **0 copies** via `_RefVisit`; `Dict[K, V]` renders `<dl><dt>k</dt><dd>v</dd></dl>`; `enum` renders clean wire/case names (never `__enum_storage` or `Enum.case`); `union` dispatches active case payloads cleanly; `Tag[.script]`/`Tag[.style]` route through `RawTextWriter`.
- **Built-in `StructLayout` Presets & `table_of`**: Use `Layout[.semantic | .definition_list | .table_row | .list_items]` or call `struct_to_html(val)` on plain structs without `(Render)`. Use `validate_struct_html_annotations[T]()` to verify annotations explicitly at comptime.

```mojo
from moud import Label, Layout, Render, Skip, render_to_string, table_of

@__annotation(Layout[.definition_list](), Cls["metrics"]())
@fieldwise_init
struct ServerMetric(Copyable, Movable, Render):
    @__annotation(Label["Host Name"]())
    var host: String
    var port: Int

@fieldwise_init
struct RowRecord(Copyable, Movable):
    @__annotation(Label["ID"]())
    var id: Int
    @__annotation(Label["Title"]())
    var title: String
    @__annotation(Skip())
    var internal_id: Int

var rows = [RowRecord(1, "Alpha", 10), RowRecord(2, "Beta", 20)]
var html_table = render_to_string(table_of[id="grid", cls="data-grid"](Span(rows)))
# <table id="grid" class="data-grid"><thead><tr><th>ID</th><th>Title</th></tr></thead><tbody>...
```

> **Note on self-recursive structs**: Self-recursive structs (e.g., `TreeNode` containing `List[TreeNode]`) work directly with `@fieldwise_init` and the default reflected `Render` implementation (no manual `__deinit__` required); `Render.static_size_hint` is non-recursive and safe on recursive types.

---

### 2. Strict Comptime Maud DSL (`Template` & `html`, Layer 3)

Write concise Maud-like templates that are **lexed, validated, static-coalesced into `.rodata`, and unrolled into native Mojo code completely at compile time** — zero runtime parsing, zero bytecode VM:

```mojo
from moud import Template, html, raw_static, render_to_string

enum Role:
    case admin
    case member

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
    var role: Role
    var disabled: Bool
    var extra_cls: Optional[String]
    var tags: List[TagItem]

comptime ProfileView = Template[
    Profile,
    r"""
    article.profile.disabled?={disabled} class?={extra_cls} data-id={id} disabled?={disabled} title?={bio} {
        h2 { {name} }
        @match role {
            .admin { span.role { "Admin" } }
            .member { span.role { "Member" } }
        }
        @if not disabled {
            a href=("/users/" {id} "/edit") { "Edit" }
        }
        @if bio {
            p.bio { {bio} }
        } @else {
            p.muted { "No bio yet." }
        }
        ul.tags {
            @for i, tag in tags {
                li data-idx={i} title?={tag.tooltip} {
                    {tag.label}
                    @if tag.featured { strong { "*" } }
                }
            } @empty {
                li.empty { "No tags" }
            }
        }
    }
    """,
]

# Render directly to Markup, stream into a Writer, or borrow zero-copy into DOM / another Template:
var markup = ProfileView.render(profile)       # owned Markup
ProfileView.render_to(profile, out_buf)        # stream into any Writer
var view_node = ProfileView.view(profile)      # zero-copy BorrowedTemplate (Render)
var owned_node = ProfileView.bind(profile^)    # owned BoundTemplate (Render)

# Positional Maud-style templates support `?=` conditional/optional attrs and `{0}` slot reuse:
var snippet = html[r"""
    @doctype;
    article.card.featured#hero data-kind="user" {
        h1 class="extra" { "Hello, " {0} "! (" {0} ")" }
        button disabled?={1} { "Score: " {2} }
        br;
        p { @raw {3} }
    }
"""](String("Ada <Lovelace>"), False, 42, raw_static("<em>verified</em>"))
```

> **Tip (`r"""..."""` raw strings)**: Always use raw string literals (`r"""..."""`) when your template contains escaped quotes like `"Hello \"world\""` or regex/CSS backslashes — regular Mojo string literals interpret `\"` before the DSL parser sees it.

#### DSL Grammar Quick Reference

| Construct | Syntax | Compile-Time Guarantees |
| :--- | :--- | :--- |
| Doctype | `@doctype;` | Emits `<!DOCTYPE html>` into `.rodata` |
| Container element | `tag.c1.c2#id attr="v" { ... }` | `tag` validated against `ContainerTag`, `SvgTag` (inside `svg`), or WHATWG custom tag; merges `.c1.c2` + `class="..."` in any attr order |
| Implicit `<div>` | `.card { ... }` / `#hero { ... }` | Shorthand for `div.card` / `div#hero`; supports Tailwind `[...]` & `."p-2.5"` class tokens |
| Class toggling & merging | `.card.active?={flag}`, `.card class={extra}`, `.card class?={opt}` | Zero-heap streaming class merge with automatic space separation |
| Compound attributes | `href=("/users/" {id} "?tab=" {tab})` | Mixes `.rodata` fragments and escaped dynamic slots in one attribute |
| Void element & bare bools | `br;`, `input type="email" required;`, `form novalidate { ... }` | `tag` validated against `VoidTag`; `{ ... }` body is a hard compile error |
| Static text / raw | `"Hello"`, `'world'`, `@raw "<b>ok</b>"` | Auto-escaped at comptime; adjacent literals inside `script`/`style` coalesced before `comptime_escape_raw_text` |
| Slots & deep paths | `{}`, `{0}`, `{field}`, `{a.b.c.d}`, `@raw {slot}` | Validated against `Ts.length` or `reflect[T]`; `attr={slot}` forbids unescaped `Render`; dynamic `script`/`style` bodies wrap in `raw_text_block` so one `RawTextWriter` guards across slot boundaries |
| Conditional / optional attrs | `disabled?={flag}`, `title?={a.b}`, `hidden?={}` | `BoolAttr` requires `Boolable` (`bool_attr={flag}` is a hard error!); `ValueAttr` requires `Optional`; positional dual attrs (`hidden`, `download`, `popover`, `crossorigin`) accept `Boolable` or `Optional` |
| Conditionals | `@if [not] path { ... } @elif path { ... } @else { ... }` | Checks `conforms_to(FieldType, Boolable)` across root & loop paths |
| Loops | `@for [i,] x in path { ... } @empty { ... }` | Zero-copy `_RefVisit` (`List`/`Span`/`Array`, incl. `MoveOnly`) + `Iterable` fallback; up to 4 nested loops |
| Pattern matching | `@match path { .a { ... } .b(v) { {v} } _ { ... } }` | Exhaustive compile-time matching over `enum`, `union`, and `Optional[T]` |
| Comments | `// line comment` | Stripped at compile time |
| Non-strict attrs | `Template[T, dsl, strict_attrs=False]` | Opt-in for third-party attrs (`x-data`, `@click`, `:class`) while still rejecting illegal HTML5 attr chars |

---

### 3. Typed Zero-Cost DOM Combinators (Layer 2)

Compose HTML & inline SVG using ordinary Mojo control flow and full IDE autocomplete — single attributes need no `attrs(...)` wrapper, nested `AttrPack`s fold into one `.rodata` slice, and ASCII case-insensitive duplicate keys fail compilation:

```mojo
from moud import (
    InputType, LinkTarget, aria, attr, attrs, borrow, button_type, classes,
    cls, cls_if, comment, custom_attr, custom_el, data, dir, doctype, each,
    each_el, either, either_lazy, el, empty, enctype, flag, fragment,
    http_method, hx, id, input_type, link_target, loading, opt_attr, opt_data,
    opt_hx, render_to_string, svg_attr, svg_el, svg_sattr, void, when,
    when_lazy, when_some,
)

var kind = InputType.email
var tgt = LinkTarget.blank
var is_active = True
var tags = [String("Mojo"), String("Zero-Cost")]
var maybe_note: Optional[String] = String("Beta")

var form = el[.form](
    attrs(http_method[.post](), enctype[.multipart](), attr[.action, "/submit"]()),
    comment[" primary email field "](),
    void[.input](attrs(input_type(kind), attr[.name, "email"](), flag[.required]())),
    void[.img](attrs(attr[.src, "/logo.png"](), attr[.alt, "Logo"](), loading[.lazy]())),
    el[.a](attrs(attr[.href]("/docs"), link_target(tgt), opt_attr[.title](None)), "Docs"),
    el[.button](
        attrs(
            button_type[.submit](),
            classes("btn", cls_if(is_active, "btn-primary"), cls_if(True, "[&>svg]:w-4")),
            flag[.disabled](False),
        ),
        el[.svg](
            attrs(svg_sattr[.xmlns, "http://www.w3.org/2000/svg"](), svg_sattr[.view_box, "0 0 16 16"]()),
            svg_el[.path](svg_sattr[.d, "M2 8 L6 12 L14 4"]()),
        ),
        "Send",
    ),
    el[.ul](cls["tags"](), each_el[.li](cls["tag"](), tags)),
    el[.p](t"Active={is_active}"),  # Mojo 1.3 t-strings stream zero-copy & auto-escaped!
    custom_el["my-badge"](
        attrs(cls["pill"](), data["id"](7), opt_data["note"](maybe_note^), hx["get"]("/ping"), custom_attr["x-state", "open"]()),
        "Live",
    ),
)
print(render_to_string(form))  # Markup conforms to Writable — no .html needed
```

- **Zero-copy borrowing & loops**:
  - `borrow(x)` borrows any non-`ImplicitlyCopyable` `Render`, `Optional`, or `Writable` struct into `el[...]`/`fragment(...)` with 0 copies.
  - `each(items)` streams a `List`/`Span`/`Array[T, N]` of `Render` structs with 0 callbacks & 0 copies; `each_el[.li](cls["row"](), items)` wraps every item in `.rodata`-folded tags (and `table_of` accepts `Array[T, N]` in Layer 4); `each(items, render_fn)` supports custom typed callbacks; `when_some` / `when_lazy` / `either_lazy` avoid evaluating untaken branches.
  - `opt_aria`, `opt_svg_attr`, `opt_data`, `opt_hx`, and `opt_custom_attr` all support bare `None` (`NoneType`) convenience overloads.
  - Static aliases `sattr`, `sflag`, `sdata`, `shx`, `saria`, `scustom_attr`, `dir_` remain supported alongside the unified `attr`/`flag`/`data`/`hx`/`aria`/`custom_attr`/`dir` overloads.

---

### 4. Linear RAII `with`-Block Streaming (Layer 2b)

For imperative control flow, `html_stream(writer)` streams directly into any `Writer` with **truly linear (`not Deinitable`)** `TagScope` / `CustomTagScope` / `SvgTagScope` handles: forgetting `with` is a hard Stage-1 compile error, and `__exit__(deinit self)` guarantees closing tags on normal exit, early `return`, and raised `Error`s.

```mojo
from moud import (
    AnyStream, HtmlStream, attrs, cls, each_stream, el, html_stream, id,
    stream_node, svg_sattr,
)

def render_nav(mut s: HtmlStream[_, _]):
    with s.open[.nav](cls["top-nav"]()) as nav:
        nav.el[.a](cls["brand"](), "moud")

var out = String()
var doc = html_stream(out)
doc.doctype()
doc.comment[" main shell "]()
with doc.open[.html]() as html_el:
    with html_el.open[.body](cls["page"]()) as body:
        render_nav(body)
        body.el[.h1](id["title"](), "Hello <Stream>")
        body.render(el[.p](cls["lead"](), "Compose any Render node with .render()"))
        body.el[.script]("if (a < b) console.log('safe </script> guarded');")
        body.void[.hr]()
        with body.custom_open["my-card"](cls["elevated"]()) as card:
            card.custom_el["my-badge"](cls["pill"](), "Live")
        with body.open[.svg](svg_sattr[.view_box, "0 0 24 24"]()) as svg:
            with svg.svg_open[.g](svg_sattr[.fill, "none"]()) as grp:
                grp.svg_el[.path](svg_sattr[.d, "M0 0 L24 24"]())
        body.raw("<!-- trusted raw -->")
```

- **Opt-in DOM ↔ Stream bridge**: Embed imperative streaming closures inside a Layer 2 DOM tree via zero-heap `stream_node(fn)` and `each_stream(items, fn)` (accepting `List`/`Span`/`Array[T, N]`, no nested `Element[...]` return type required).

---

### 5. Core Escaping & Composition Primitives (Layer 1)

- **`EscapingWriter(out)`**: Portable SIMD scan (`simd_width_of[DType.uint8]()`) flushes clean slices directly to the inner `Writer` and escapes `&`, `<`, `>`, `"`, `'` with zero intermediate allocations.
- **`RawTextWriter[.script](out)` / `RawTextWriter[.style](out)` & `write_raw_text_value`**: WHATWG-accurate 8-byte stack state machine escaping case-insensitive `</script` → `<\/script`, `<!--` → `<\!--`, and `</style` → `\3c /style` across arbitrary chunk splits without mangling valid JS (`a < /re/`, `a </*c*/ b`), with automatic `__deinit__` flush.
- **`PreEscaped` / `Markup` / `raw_static` / `raw_html`**: Pre-escaped HTML emitted verbatim without double-escaping. `Markup` supports `== StringSpan`, `len(m)`, `Bool(m)`, `Writable`, and zero-copy `m^.into_string()`.
- **`Borrow` / `Either[A, B]` / `Fragment[*Ts]` / `EmptyNode` / `CommentNode` / `Optional[T]`**: Zero-heap stack composition (`Either` is conditionally `Copyable`; bare `List`/`Array`/`Dict`/`Span`/`Set`/`Deque` are rejected in `write_html_value` with an actionable hint instead of silently emitting debug repr).

---

## Compile-Fail Safety Matrix

Verified automatically by [tests/run_compile_fail.py](tests/run_compile_fail.py) (**97/97 passing**, guarding against both silent miscompiles and compiler crashes):

| Stage | Invalid Code | Failure Mode |
| :--- | :--- | :--- |
| **Stage 1 (IDE / Type-System)** | `el[.h99]("x")` / `Tag[.bogus]()` / `svg_el[.bogus]()` | Closed `enum` has no member `.h99` / `.bogus` |
| **Stage 1 (IDE / Type-System)** | `el[.br]("x")` / `void[.div]()` / `void[.br]("child")` | Void vs container separation enforced in signature |
| **Stage 1 (IDE / Type-System)** | `attr[.herf](...)` / `flag[.href](True)` / `input_type[.emial]()` | Closed attribute & constrained-value `enum` mismatch |
| **Stage 1 (Linear RAII)** | `var s = doc.open[.div]()` / `doc.custom_open["x"]()` / `svg.svg_open[.g]()` *(missing `with`)* | Abandoned without being destroyed: `TagScope` / `CustomTagScope` / `SvgTagScope` must be used inside a `with` block |
| **Stage 2 (`comptime assert`)** | `CustomTag["nohyphen"]()` / `CustomTag["font-face"]()` / `custom_attr["a\u0080b"](...)` | Violates WHATWG custom element / attribute rules (incl. C1 controls) |
| **Stage 2 (`comptime assert`)** | `attrs(cls["a"](), custom_attr["CLASS"]("b"))` / nested dupe / `el[.div](cls["a"](), id["x"]())` | Case-insensitive duplicate attribute / `"wrap multiple attributes in attrs(...)"` |
| **Stage 2 (`comptime assert`)** | `el[.ul]([String("a")])` / `Set` / `Deque` / `comment["a -- b"]()` | Bare collections rejected (hint `each`/`@for`) / invalid HTML5 comment |
| **Stage 2 (`comptime assert`)** | `RawTextWriter[.div](out)` / `doc.open[.script]()` | Enforces raw-text `</script>`/`</style>` guarding |
| **Stage 2 (`comptime assert`)** | `html["divv {}"]()` / `html['br { "x" }']()` / `button disabled={flag} {}` / `div title={markup} {}` | Strict DSL `ErrorKind` (`unknown_tag`, `void_tag_with_children`, `bool_attr_value_slot`, `unrenderable_attr_field`, `max_nesting_exceeded`, `max_scope_depth_exceeded`) with source caret |
| **Stage 2 (`comptime assert`)** | `Template[User, "@match role { .admin {} }"]` / `{typo}` / `@if non_bool` | Non-exhaustive `@match`, unknown field, non-`Boolable` / non-`Iterable` fails build with `line:col` |
| **Stage 2 (`comptime assert`)** | `DataAttr['x="1" onclick="x']()` / `table_of[cls="bad\n"]` / `Flatten()` dup attrs / `Html(.div, layout=.semantic)` + `Layout[.table_row]()` | Centralized `validate_struct_html_annotations` blocks XSS, cross-`Flatten()` collisions & misplaced/duplicate annotations |

---

## Benchmark Results

Measured with [tests/bench_render.mojo](tests/bench_render.mojo) (`mojo build -O3` release binary, median of 3 runs × 200,000 iterations rendering an identical 254-byte HTML user card with integer `data-id`, conditional `hidden`, escaped title, optional bio, and 4-item `<ul><li>` list — verified zero-copy and byte-for-byte identical across all 5 methods on Apple Silicon):

| Rendering Method | Time (ns/render) | Throughput | Relative to Hand-Written |
| :--- | ---: | ---: | ---: |
| Layer 3 `Template[T, dsl]` (Comptime Maud DSL) | `145.6 ns` | ~1.74 GB/s | `1.01x` faster |
| Hand-written zero-copy `Writer` baseline | `147.0 ns` | ~1.73 GB/s | `1.00x` |
| Layer 2 Typed DOM (`el`/`attrs`/`borrow`/`each_el`) | `158.3 ns` | ~1.60 GB/s | `0.93x` |
| Layer 2b `HtmlStream` (Linear RAII `with`) | `160.0 ns` | ~1.59 GB/s | `0.92x` |
| Layer 4 Reflection `Render` + `@__annotation` | `160.2 ns` | ~1.59 GB/s | `0.92x` |

---

## Testing & Development

```bash
# Format all Mojo sources
pixi run format

# Run individual test suites
pixi run test-vocab
pixi run test-core
pixi run test-dom
pixi run test-stream
pixi run test-template
pixi run test-struct-html
pixi run test-hardening
pixi run test-compile-fail

# Run specialized verification gates
pixi run test-alloc-spy      # 0 steady-state heap allocs via LD_PRELOAD/DYLD interposition
pixi run test-mojoc          # Standalone consumer against isolated package/moud.mojoc (--Werror & -O3)
pixi run test-compat-audit   # Verifies private std.builtin/std.sys._ hooks stay in src/_compat/
pixi run test-asan           # ASan/LSan suite across all 7 Mojo test files
pixi run test-pixi-build     # Builds .conda artifact & verifies clean consumer install

# Run standard test suite (76 unit tests + 97 compile-fail)
pixi run tests

# Run full verification suite (tests + alloc_spy + mojoc + compat audit + examples + bench build)
pixi run test-all
```

---

## License

MIT — see [LICENSE](LICENSE).
