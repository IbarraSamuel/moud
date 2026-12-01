"""Negative compile-fail test harness for `moud`.

Proves the core invariant: invalid tags, invalid attributes, malformed DSL
templates, missing struct fields, and contradictory `@__annotation`s NEVER
compile — failing at Stage 1 (IDE/type-checker) or Stage 2 (`comptime assert`).
"""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
PKG_DIR = ROOT / "package"

PRELUDE = """\
from moud import (
    Attr, Cls, CustomTag, DataAttr, Flag, Id, Layout, Render, Skip,
    SkipIfNone, Tag, Template, Void, attr, attrs, custom_el, data, el,
    flag, html, id, input_type, render_to_string, struct_to_html, void,
)
"""

CASES: list[tuple[str, str, str]] = [
    # --- Stage 1: IDE / Type-System Errors (enum / signature enforcement) ---
    (
        "ide_unknown_container_tag",
        PRELUDE + 'def main(): _ = el[.h99]("x")\n',
        "h99",
    ),
    (
        "ide_void_tag_passed_to_el",
        PRELUDE + 'def main(): _ = el[.br]("x")\n',
        "br",
    ),
    (
        "ide_container_tag_passed_to_void",
        PRELUDE + "def main(): _ = void[.div]()\n",
        "div",
    ),
    (
        "ide_children_passed_to_void",
        PRELUDE + 'def main(): _ = void[.br]("child")\n',
        "no matching function",
    ),
    (
        "ide_void_tag_passed_to_annotation_Tag",
        PRELUDE + "@__annotation(Tag[.br]())\nstruct Bad:\n    var x: Int\ndef main(): pass\n",
        "br",
    ),
    (
        "ide_unknown_tag_passed_to_annotation_Tag",
        PRELUDE + "@__annotation(Tag[.bogus]())\nstruct Bad:\n    var x: Int\ndef main(): pass\n",
        "bogus",
    ),
    (
        "ide_unknown_value_attr",
        PRELUDE + 'def main(): _ = attr[.herf](String("/"))\n',
        "herf",
    ),
    (
        "ide_value_attr_passed_to_flag",
        PRELUDE + "def main(): _ = flag[.href](True)\n",
        "href",
    ),
    (
        "ide_unknown_input_type",
        PRELUDE + "def main(): _ = input_type[.emial]()\n",
        "emial",
    ),
    # --- Stage 2: Comptime Assert Errors (Layer 0 & Layer 2) ---
    (
        "comptime_custom_tag_missing_hyphen",
        PRELUDE + 'def main(): _ = CustomTag["nohyphen"]()\n',
        "Invalid HTML custom element name",
    ),
    (
        "comptime_custom_tag_reserved_name",
        PRELUDE + 'def main(): _ = CustomTag["font-face"]()\n',
        "Invalid HTML custom element name",
    ),
    (
        "comptime_duplicate_attr_in_pack",
        PRELUDE + 'def main(): _ = attrs(id["a"](), id["b"]())\n',
        "Duplicate HTML attribute 'id'",
    ),
    (
        "comptime_invalid_data_suffix",
        PRELUDE + 'def main(): _ = data["bad attr"](1)\n',
        "Invalid data-* attribute suffix",
    ),
    # --- Stage 2: Comptime Assert Errors (Layer 3 Maud DSL) ---
    (
        "dsl_unknown_tag",
        PRELUDE + 'def main(): _ = render_to_string(html["divv {}"]())\n',
        "ErrorKind.unknown_tag",
    ),
    (
        "dsl_void_tag_with_children",
        PRELUDE + 'def main(): _ = render_to_string(html[\'br { "x" }\']())\n',
        "ErrorKind.void_tag_with_children",
    ),
    (
        "dsl_container_tag_missing_body",
        PRELUDE + 'def main(): _ = render_to_string(html["div;"]())\n',
        "ErrorKind.container_tag_missing_body",
    ),
    (
        "dsl_unclosed_brace",
        PRELUDE + 'def main(): _ = render_to_string(html[\'div { p { "hi" }\']())\n',
        "ErrorKind.unclosed_brace",
    ),
    (
        "dsl_strict_unknown_attr",
        PRELUDE + 'def main(): _ = render_to_string(html[\'a herf="/" {}\']())\n',
        "ErrorKind.unknown_attr",
    ),
    (
        "dsl_duplicate_attr",
        PRELUDE + 'def main(): _ = render_to_string(html[\'a href="/1" href="/2" {}\']())\n',
        "ErrorKind.duplicate_attr",
    ),
    (
        "dsl_slot_count_mismatch",
        PRELUDE + 'def main(): _ = html[\'p { {} " " {} }\'](1)\n',
        "slot count mismatch",
    ),
    (
        "dsl_struct_unknown_field",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var name: String\n"
        + 'def main(): Template[User, "p { {typo} }"].validate()\n',
        "ErrorKind.unknown_field",
    ),
    (
        "dsl_struct_if_non_boolable",
        PRELUDE
        + "struct NoBool:\n    var x: Int\n"
        + "struct Holder:\n    var nb: NoBool\n"
        + 'def main(): Template[Holder, "@if nb { p {} }"].validate()\n',
        "ErrorKind.non_boolable_if_field",
    ),
    (
        "dsl_struct_for_non_iterable",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var age: Int\n"
        + 'def main(): Template[User, "@for x in age { li { {x} } }"].validate()\n',
        "ErrorKind.non_iterable_for_field",
    ),
    # --- Stage 2: Comptime Assert Errors (Layer 4 Struct-to-HTML Annotations) ---
    (
        "struct_html_conflicting_tag_and_attr",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + "    @__annotation(Tag[.h2](), Attr[.href]())\n    var x: String\n"
        + 'def main(): _ = render_to_string(Bad(String("a")))\n',
        "cannot combine Tag[...]",
    ),
    (
        "struct_html_flag_on_non_boolable",
        PRELUDE
        + "@fieldwise_init\nstruct NoBool(Copyable, Movable):\n    var n: Int\n"
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + "    @__annotation(Flag[.disabled]())\n    var x: NoBool\n"
        + "def main(): _ = render_to_string(Bad(NoBool(1)))\n",
        "requires Boolable",
    ),
    (
        "struct_html_skip_if_none_on_non_optional",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + "    @__annotation(SkipIfNone())\n    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "requires Optional",
    ),
    (
        "struct_html_duplicate_bound_id",
        PRELUDE
        + '@__annotation(Id["fixed"]())\n@fieldwise_init\nstruct Bad(Render):\n'
        + "    @__annotation(Attr[.id]())\n    var dyn_id: String\n"
        + 'def main(): _ = render_to_string(Bad(String("x")))\n',
        "colliding with struct-level Id",
    ),
]


def run_case(case: tuple[str, str, str]) -> tuple[str, bool, str]:
    name, code, expected = case
    with tempfile.TemporaryDirectory(prefix=f"moud_cf_{name}_") as td:
        src = Path(td) / f"{name}.mojo"
        out_bin = Path(td) / name
        src.write_text(code, encoding="utf-8")
        proc = subprocess.run(
            ["mojo", "build", "-I", str(PKG_DIR), str(src), "-o", str(out_bin)],
            capture_output=True,
            text=True,
        )
        combined = proc.stdout + "\n" + proc.stderr
        if proc.returncode == 0:
            return (name, False, "UNEXPECTEDLY COMPILED (expected failure)!")
        if expected not in combined:
            return (
                name,
                False,
                f"Failed as expected, but missing expected diagnostic {expected!r}.\n"
                f"Actual output:\n{combined[:600]}",
            )
        return (name, True, "")


def main() -> int:
    if not (PKG_DIR / "moud.mojoc").exists():
        print("Error: package/moud.mojoc not found; run precompile first.", file=sys.stderr)
        return 2

    workers = min(8, os.cpu_count() or 4)
    failed = 0
    with ThreadPoolExecutor(max_workers=workers) as ex:
        for name, ok, msg in ex.map(run_case, CASES):
            if ok:
                print(f"  PASS  {name}")
            else:
                failed += 1
                print(f"  FAIL  {name}: {msg}")

    total = len(CASES)
    print(f"\nCompile-fail summary: {total - failed}/{total} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
