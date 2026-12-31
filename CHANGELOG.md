# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.3.2] - 2026-12-31

### Changed

- **Move package sources from `src/` to `src/moud/`**: Relocated `__init__.mojo`, `_compat/`, `core/`, `dom/`, `stream/`, `struct_html/`, `template/`, and `vocab/` under `src/moud/` and updated `pixi.toml`, `conda.recipe/recipe.yaml`, `test-compat-audit`, and docs accordingly.
  - **Why**: Mojo currently hits a compiler/package collision when two `.mojoc` packages are precompiled from the same source folder name (`src/`) and define `enum`/`union`/struct types with the same names (e.g., `Mode`, `Result`, `Kind`, `KindTag`, `CaseStyle`, `OneOf`). Using `src/moud/` gives `moud` a unique directory/module root so packages can be imported together safely.

## [1.3.0] - 2026-12-25

### Added

- **Pure-Mojo Pixi & Conda packaging**: Replaced `pyproject.toml` with pure-Mojo `pixi.toml` (`pixi-build-mojo >=0.3.0,<1`, precompiled `.mojoc` with `--Werror`, zero Python runtime dependencies, pinned `mojo ==1.3.0` / `mojo-compiler ==1.3.0`), added `conda.recipe/recipe.yaml` for `prefix.dev/mojo-forge` publishing, and locked `osx-arm64`, `linux-64`, and `linux-aarch64` in `pixi.lock`.
- **CI, Release & Dependabot automation**: Added `.github/workflows/ci.yml` (3-OS matrix running `test-all`, `test-asan`, `test-pixi-build`, and `rattler-build`), `.github/workflows/release.yml` (trusted OIDC publishing to `prefix.dev/mojo-forge` and attested GitHub Releases), `.github/release.yml`, and `.github/dependabot.yml`.
- **Compiler/stdlib compatibility isolation**: Added `src/_compat/__init__.mojo` isolating all private `std.builtin.*` / `std.sys._*` imports and centralizing `Optional`/`Dict` reflection helpers, enforced by `pixi run test-compat-audit`.
- **Idiomatic Mojo 1.3.0 traits & visitors**:
  - Unified-closure `_DictVisit._visit_entries` replacing `_DictVisitor`.
  - `_WireWritable` marker trait and `Writable` conformance on `ContainerTag`, `VoidTag`, `Doctype`, `BoolAttr`, `ValueAttr`, and constrained value enums.
  - Explicit `static_size_hint` declarations on `PreEscaped`, `Markup`, `EachDirect`, `EachEl`, `Each`, `StreamNode`, and `EachStream`.
  - SIMD `<` scanning (`_find_next_lt`) in `RawTextWriter.write_string`.
- **New DOM, Streaming & Reflection APIs**:
  - Linear `SvgTagScope` (`not Deinitable`) and `HtmlStream.svg_open` overloads for nested inline SVG elements.
  - `opt_aria`, `opt_svg_attr`, and `NoneType` convenience overloads across `opt_aria`, `opt_svg_attr`, `opt_data`, `opt_hx`, and `opt_custom_attr`.
  - `Array[T, N]` overloads for `each`, `each_el`, `each_stream`, and `table_of`.
  - Positional dual `?=` attributes (`hidden?={}`, `download?={}`, `popover?={}`, `crossorigin?={}`) accepting either `Boolable` or `Optional`.
- **Comprehensive verification suite**:
  - Standalone `.mojoc` consumer smoke test (`tests/test_mojoc_consumer.mojo`).
  - Hardening suite (`tests/test_hardening.mojo`) covering exhaustive SIMD boundaries, byte-at-a-time `RawTextWriter` chunking, cross-slot `<script>`/`<style>` guards across all layers, `compound_class` escaping, dual `?=` attributes, multi-arity unions, 4-level loop nesting, CRLF/edge templates, 2-level `Flatten()`, multi-dynamic class merging, vocab enums, and cross-layer byte equivalence.
  - Zero-allocation steady-state suite (`tests/test_alloc_spy.mojo`) with C interposition library (`tests/support/alloc_spy.c`, `tests/support/alloc_spy_guard.mojo`).
  - Expanded negative compile-fail matrix (`tests/run_compile_fail.py`).

### Fixed

- **Cross-boundary `<script>` / `<style>` breakout guarding**: Wrapped dynamic raw-text bodies in Layer 3 `TemplateOp.raw_text_block` so a single `RawTextWriter` spans adjacent static/dynamic/`@if`/`@for`/`@raw` slots across both struct `Template` and positional `html[...]`. Static-only raw-text bodies are coalesced and escaped at compile time.
- **No double-escaping in `compound_class`**: Switched static chunks inside `compound_class` to `_ClassAttrWriter.write_preescaped_chunk` so Tailwind arbitrary classes (e.g. `[&>svg]:w-4`) are escaped once instead of twice.
- **Union rendering parity**: Enabled arity-0 (wire name) and multi-element tuple union payloads (space-separated) in Layer 3 templates.
- **Layer 4 `Flatten()` safety & class merging**:
  - Added recursive cross-struct attribute collision detection across `Flatten()` boundaries in `validate_struct_html_annotations`.
  - Fixed empty `static_cls` with multiple dynamic `Attr[.class_]()` fields and allowed multiple `Attr[.class_]()` fields on the same struct to space-merge cleanly.
  - Split `Html.__init__` overloads so explicit `Html(.div, layout=.semantic)` participates in duplicate-layout checks.
- **Control-byte & collection hardening**:
  - Rejected UTF-8 C1 control sequences (`0xC2 0x80..0x9F`) in `is_valid_attr_name` and `is_valid_class_list`.
  - Disallowed bare `Set` and `Deque` in HTML output and template slots.
  - Enforced `_max_nesting` inside `@empty` blocks and inner-type attribute-safety checks on positional `pos_opt_attr` / `pos_opt_class` / `pos_dual_attr`.
  - Fixed `PreEscaped` / `Markup` comptime `static_size_hint` evaluation and switched `element.mojo` / `stream/builder.mojo` to `_write_raw_text_inner`.
