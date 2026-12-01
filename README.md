# moud

Compile-time-first, zero-cost HTML & struct-to-HTML library for Mojo, inspired by Rust's [Maud](https://maud.lambda.xyz/).

`moud` replaces procedural macros with Mojo's native compile-time engine (`comptime`, `StaticString` parameters, `global_constant` `.rodata` baking, heterogeneous variadic packs, `__enum`/`__union` ADTs, `reflect[T]`, and `@__annotation`) — delivering **IDE errors first, hard `comptime` errors second, and zero runtime template parsing**.

---

## Core Design Principles

1. **Zero-Cost `comptime` First**:
   - Opening/closing tags, static attributes, CSS class lists, reflection `<dt>`/`<th>` headers, and parsed Maud-style templates fold at compile time and live directly in binary `.rodata` via `get_static_string` and `global_constant`.
   - Dynamic trees live flat on the stack in heterogeneous `Tuple[*Children]` or tagged `__union` values (`Either[A, B]`) and stream straight into any `Some[Writer]` (`String`, HTTP buffers, files, sockets) through a portable SIMD-accelerated `EscapingWriter` with zero intermediate `String` allocations.
2. **Enums & Unions Everywhere**:
   - Closed HTML5 vocabularies (`ContainerTag`, `VoidTag`, `ValueAttr`, `BoolAttr`, `InputType`, `HttpMethod`, `LinkTarget`, `ButtonType`, `Dir`, `LoadingMode`, `DecodingMode`, `CrossOrigin`, `ReferrerPolicy`, `AriaLive`, `Doctype`, `StructLayout`) are native Mojo `__enum` types (1-byte `UInt8` discriminant, automatic `Equatable`/`Hashable`/`TrivialRegisterPassable`).
   - Contextual member syntax (`el[.article]`, `void[.br]`, `Tag[.h2]`, `attr[.href]`, `input_type[.email]`, `link_target[.blank]`) gives instant IDE autocomplete and red-squiggle validation.
3. **Fail-Fast Error Hierarchy — Never Compile Invalid HTML**:
   - **Stage 1 — IDE / Type-System Errors (First)**: Unknown tags (`.h99`), void elements used as containers (`el[.br]`, `Tag[.br]`), children passed to void elements (`void[.br]("x")`), unknown attributes (`.herf`), or invalid constrained values (`input_type[.emial]`) fail immediately in the LSP / type checker.
   - **Stage 2 — Hard `comptime assert` Errors (Second)**: String-based constructs (Web Component names, `data-*`/`hx-*` suffixes, duplicate attributes, Maud DSL templates, `{field}` lookups, and contradictory `@__annotation`s) are strictly validated at compile time with actionable `line:col` diagnostics.
   - **Stage 3 — Silent Runtime Fallbacks (Forbidden)**: Malformed templates or annotations never produce broken runtime HTML — they refuse to compile.

---

## Architecture

`moud` is organized into five composable layers built over one shared HTML5 vocabulary (`src/vocab/`) and one `Writer`-based rendering core (`src/core/`):

```text
src/
├── vocab/        Layer 0 — Closed HTML5 __enum & __union vocabulary + WHATWG validators
├── core/         Layer 1 — Render trait, SIMD EscapingWriter, RawTextWriter, Markup, Either, Fragment
├── dom/          Layer 2 — Zero-cost typed Element, VoidElement, Static/Dynamic Attrs, when/either/each
├── stream/       Layer 2b — Linear RAII `with`-block streaming cursor (`TagScope` with `deinit self`)
├── template/     Layer 3 — Strict comptime Maud DSL compiler (`Template[T, dsl]`, `html[dsl](...)`)
└── struct_html/  Layer 4 — reflect[T] + `@__annotation` struct-to-HTML engine & `table_of(...)`
```

All layers share **Layer 0** as the single source of truth via `EnumLike._enum_case_names`: tag and attribute wire names (`class_` → `"class"`, `var_` → `"var"`, `aria_label` → `"aria-label"`, `LinkTarget.blank` → `"_blank"`) and DSL reverse lookups derive directly from the same `__enum` definitions and cannot drift.

---

## Requirements & Setup

`moud` targets nightly **Mojo `1.3.0.dev`** (uses native `__enum`, `__union`, stabilized `guard`/`comptime guard`, `deinit self` `__exit__`, `reflect[T]`, and `@__annotation`) and is managed with [Pixi](https://pixi.sh).

```bash
git clone git@github.com:IbarraSamuel/moud.git
cd moud

# Precompile package to package/moud.mojoc
pixi run precompile

# Run all 32 unit tests + 27 compile-fail negative tests
pixi run tests

# Run the end-to-end showcase demo
pixi run demo

# Run the zero-cost rendering benchmark
pixi run bench
```

Or directly with `mojo` on your `PATH`:

```bash
mkdir -p package
mojo precompile src/ -o package/moud.mojoc
mojo run -I package examples/demo.mojo
```

---

## Layer-by-Layer Guide

### 1. Struct-to-HTML via Reflection & `@__annotation` (Layer 4)

Any struct conforming to `Render` gets a zero-boilerplate, `.rodata`-folded `render_to` implementation backed by `reflect[Self]`. Customize it declaratively with typed enum annotations (`Tag[.h2]()`, `Void[.img]()`, `Attr[.href]()`, `Flag[.disabled]()`, `DataAttr[...]`, `Cls[...]`, `Id[...]`, `Layout[...]`, `Skip()`, `SkipIfNone()`, `SkipIfEmpty()`, `Raw()`, `Flatten()`):

```mojo
from moud import (
    Attr, Cls, DataAttr, Flag, Flatten, Id, Raw, Render,
    Skip, SkipIfEmpty, SkipIfNone, Tag, Void, render_to_string,
)

@fieldwise_init
struct Location(Copyable, Movable):
    @__annotation(Tag[.span](), Cls["city"]())
    var city: String
    @__annotation(Tag[.span](), Cls["country"]())
    var country: String

@__annotation(Tag[.article](), Id["featured"](), Cls["user-card"]())
@fieldwise_init
struct UserCard(Copyable, Movable, Render):
    @__annotation(DataAttr["user-id"]())
    var id: Int                            # hoisted to parent opening tag: data-user-id="..."

    @__annotation(Flag[.hidden]())
    var archived: Bool                     # hoisted boolean attr: ` hidden` when True

    @__annotation(Void[.img](), Attr[.src](), Cls["avatar"]())
    var avatar: Optional[String]           # omitted if None; else `<img class="avatar" src="...">`

    @__annotation(Tag[.h2](), Cls["name"]())
    var name: String

    @__annotation(Tag[.p](), Cls["bio"](), SkipIfNone())
    var bio: Optional[String]              # omits entire `<p>` when None

    @__annotation(Tag[.ul](), Cls["skills"]())
    var skills: List[String]               # auto-renders items as `<li>...</li>`

    @__annotation(Tag[.div](), Cls["badge"](), Raw())
    var raw_badge: String                  # emitted verbatim (unescaped)

    @__annotation(Flatten())
    var location: Location                 # inlines child fields without wrapper tag

    @__annotation(Skip())
    var secret_token: String               # excluded completely at compile time
```

#### Built-in `StructLayout` Presets & `table_of(...)`

Use `@__annotation(Layout[...])` for zero-boilerplate structural views (`.semantic`, `.definition_list`, `.table_row`, `.list_items`), or call `struct_to_html(val)` on any plain struct even without `(Render)`:

```mojo
from moud import Cls, Layout, Render, Skip, render_to_string, table_of

@__annotation(Layout[.definition_list](), Cls["metrics"]())
@fieldwise_init
struct ServerMetric(Copyable, Movable, Render):
    var host: String
    var port: Int

# -> <dl class="metrics"><dt>host</dt><dd>api.local</dd><dt>port</dt><dd>8080</dd></dl>

@fieldwise_init
struct RowRecord(Copyable, Movable):
    var id: Int
    var title: String
    @__annotation(Skip())
    var internal_id: Int

var rows = [RowRecord(1, String("Alpha"), 10), RowRecord(2, String("Beta"), 20)]
var html_table = render_to_string(table_of[cls="data-grid"](Span(rows)))
# <thead><tr><th>id</th><th>title</th></tr></thead><tbody>... baked in .rodata!
```

> **Note on recursive structs**: Just like Mojo's stdlib `Writable`, self- or mutually-recursive structs (e.g., `Node` holding `List[Node]`) must override `render_to` explicitly to avoid infinite compile-time monomorphization.

---

### 2. Strict Comptime Maud DSL (`Template` & `html`, Layer 3)

Write concise Maud-like templates that are **lexed, validated, static-coalesced into `.rodata`, and unrolled into native Mojo code completely at compile time** — zero runtime parsing, zero bytecode VM:

```mojo
from moud import Template, html, raw_static, render_to_string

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
    var tags: List[TagItem]

comptime ProfileView = Template[
    Profile,
    """
    article.profile data-id={id} disabled?={disabled} title?={bio} {
        h2 { {name} }
        @if is_admin {
            span.role { "Admin" }
        } @else {
            span.role { "Member" }
        }
        @if bio {
            p.bio { {bio} }
        }
        ul.tags {
            @for tag in tags {
                li title?={tag.tooltip} {
                    {tag.label}
                    @if tag.featured { strong { "*" } }
                }
            }
        }
    }
    """,
]

# Positional Maud-style templates work too:
var snippet = html["""
    @doctype;
    article.card.featured#hero data-kind="user" {
        h1 class="extra" { "Hello, " {} "!" }
        .meta { "Score: " {} }
        br;
        p { @raw {} }
    }
"""](String("Ada <Lovelace>"), 42, raw_static("<em>verified</em>"))
```

#### DSL Grammar Quick Reference

| Construct | Syntax | Compile-Time Guarantees |
| :--- | :--- | :--- |
| Doctype | `@doctype;` | Emits `<!DOCTYPE html>` into `.rodata` |
| Container element | `tag.c1.c2#id attr="v" { ... }` | `tag` validated against `ContainerTag` or WHATWG custom tag; merges `.c1.c2` + static `class="..."` |
| Implicit `<div>` | `.card { ... }` / `#hero { ... }` | Shorthand for `div.card` / `div#hero` |
| Void element | `br;`, `img src={url};` | `tag` validated against `VoidTag`; `{ ... }` body is a hard compile error |
| Static text / raw | `"Hello \"world\""`, `@raw "<b>ok</b>"` | Auto-escaped at comptime (or guarded against `</script` inside `script {}`) |
| Slots | `{}`, `{field}`, `{a.b}`, `@raw {slot}` | Validated against `Ts.length` or `reflect[T]`; auto-escapes `Writable`, renders `Render` |
| Conditional / optional attrs | `disabled?={flag}`, `title?={opt}` | `BoolAttr` checks `Boolable`; `ValueAttr` checks `Optional` (omitted if `None`) |
| Conditionals | `@if flag { ... } @else { ... }` | Checks `conforms_to(FieldType, Boolable)` at compile time |
| Loops | `@for item in list { ... }` | Checks `conforms_to(FieldType, Iterable)` and resolves `{item}` / `{item.sub}` / `@if item.flag` |
| Comments | `// line comment` | Stripped at compile time |
| Non-strict attrs | `Template[T, dsl, strict_attrs=False]` | Opt-in for third-party attrs (e.g. `x-alpine`) while still rejecting illegal HTML5 attr chars |

Use `BoundTemplate[T, dsl](val^)` to embed any struct-bound `Template` directly as a `Render` child inside Layer 2 DOM trees or another template.

---

### 3. Typed Zero-Cost DOM Combinators (Layer 2)

Compose HTML using ordinary Mojo control flow and full IDE autocomplete — static opening tags and attributes fold into one `.rodata` slice at compile time, and duplicate attribute keys fail compilation:

```mojo
from moud import (
    attr, attrs, button_type, cls, custom_el, data, doctype,
    each, either, el, flag, fragment, http_method, hx, id,
    input_type, link_target, loading, opt_attr, render_to_string,
    sattr, sflag, void, when,
)

var form = el[.form](
    attrs(http_method[.post](), sattr[.action, "/submit"]()),
    void[.input](attrs(input_type[.email](), sattr[.name, "email"](), sflag[.required]())),
    void[.img](attrs(sattr[.src, "/logo.png"](), sattr[.alt, "Logo"](), loading[.lazy]())),
    el[.a](attrs(attr[.href](String("/docs")), link_target[.blank]()), "Docs"),
    el[.button](attrs(button_type[.submit](), flag[.disabled](False)), "Send"),
    custom_el["my-badge"](attrs(cls["pill"](), data["id"](7), hx["get"](String("/ping"))), "Live"),
)
```

---

### 4. Linear RAII `with`-Block Streaming (Layer 2b)

For imperative control flow, `html_stream(writer)` streams directly into any `Writer` with move-only `TagScope` handles whose `def __exit__(deinit self)` guarantees closing tags even across early `return`s:

```mojo
from moud import attrs, cls, html_stream, id

var out = String()
var doc = html_stream(out)
doc.doctype()
with doc.open[.html]() as html_el:
    with html_el.open[.body](attrs(cls["page"]())) as body:
        body.el[.h1](attrs(id["title"]()), "Hello <Stream>")
        body.void[.hr]()
        with body.open[.ul]() as ul:
            for item in [String("One"), String("Two & Three")]:
                ul.el[.li](item)
```

---

### 5. Core Escaping & Composition Primitives (Layer 1)

- **`EscapingWriter`**: Portable SIMD scan (`simd_width_of[DType.uint8]()`) flushes clean slices directly to the inner `Writer` and escapes `&`, `<`, `>`, `"`, `'` with zero intermediate allocations.
- **`RawTextWriter[.script]` / `RawTextWriter[.style]`**: Guards against `</script` and `</style` breakout (even split across chunks) by escaping `</` → `<\/` (script) or `\3c /` (style).
- **`PreEscaped` / `Markup` / `raw_static` / `raw_html`**: Pre-escaped HTML emitted verbatim without double-escaping.
- **`Either[A, B]` / `Fragment[*Ts]` / `Optional[T]`**: Zero-heap stack composition of heterogeneous nodes.

---

## Compile-Fail Safety Matrix

Verified automatically by [tests/run_compile_fail.py](tests/run_compile_fail.py) (**27/27 passing**):

| Stage | Invalid Code | Failure Mode |
| :--- | :--- | :--- |
| **Stage 1 (IDE / Type-System)** | `el[.h99]("x")` / `Tag[.bogus]()` | `ContainerTag` has no member `.h99` / `.bogus` |
| **Stage 1 (IDE / Type-System)** | `el[.br]("x")` / `Tag[.br]()` | Void tags live in `VoidTag`, not `ContainerTag` |
| **Stage 1 (IDE / Type-System)** | `void[.div]()` / `void[.br]("child")` | `VoidTag` has no `.div`; `void` accepts no children |
| **Stage 1 (IDE / Type-System)** | `attr[.herf](...)` / `flag[.href](True)` / `input_type[.emial]()` | Closed `__enum` member mismatch in IDE |
| **Stage 2 (`comptime assert`)** | `CustomTag["nohyphen"]()` / `CustomTag["font-face"]()` | Violates WHATWG custom element rules |
| **Stage 2 (`comptime assert`)** | `attrs(id["a"](), id["b"]())` / `data["bad attr"](1)` | Duplicate attribute key / illegal attribute chars |
| **Stage 2 (`comptime assert`)** | `html["divv {}"]()` / `html['br { "x" }']()` / `html["div;"]()` | `[ErrorKind.unknown_tag]`, `[ErrorKind.void_tag_with_children]`, `[ErrorKind.container_tag_missing_body]` |
| **Stage 2 (`comptime assert`)** | `html['a herf="/" {}']()` / `html['p { {} {} }'](1)` | Strict `[ErrorKind.unknown_attr]` / slot count mismatch |
| **Stage 2 (`comptime assert`)** | `Template[User, "p { {typo} }"]` / `@if non_bool` / `@for x in int_field` | Reflection validation fails build with `line:col` |
| **Stage 2 (`comptime assert`)** | `@__annotation(Tag[.h2](), Attr[.href]())` / `Flag` on non-`Boolable` / `SkipIfNone` on non-`Optional` | Conflicting or mistyped struct annotations fail build |

---

## Benchmark Results

Measured with [tests/bench_render.mojo](tests/bench_render.mojo) (`mojo build` release binary, 200,000 iterations rendering an identical 254-byte HTML user card with integer `data-id`, conditional `hidden`, escaped title, optional bio, and 4-item `<ul><li>` list — verified byte-for-byte identical across all 5 methods on Apple Silicon):

| Rendering Method | Time (ns/render) | Throughput | Relative to Hand-Written |
| :--- | ---: | ---: | ---: |
| Hand-written `Writer` baseline | `238.1 ns` | ~1.07 GB/s | `1.00x` |
| Layer 3 `Template[T, dsl]` (Comptime Maud DSL) | `221.8 ns` | ~1.15 GB/s | `1.07x` faster |
| Layer 2b `HtmlStream` (`with` RAII) | `192.2 ns` | ~1.32 GB/s | `1.24x` faster |
| Layer 4 Reflection `Render` + `@__annotation` | `188.2 ns` | ~1.35 GB/s | `1.27x` faster |
| Layer 2 Typed DOM (`el`/`attrs`/`each`) | `174.2 ns` | ~1.46 GB/s | `1.37x` faster |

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
pixi run test-compile-fail

# Run full suite
pixi run tests
```

---

## License

MIT — see [LICENSE](LICENSE).
