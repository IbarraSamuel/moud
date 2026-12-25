"""Negative compile-fail test harness for `moud`.

Proves the core invariant: invalid tags, invalid attributes, malformed DSL
templates, missing struct fields, unsafe raw/XSS constructs, non-linear RAII
scopes, and contradictory `@__annotation`s NEVER compile — failing cleanly at
Stage 1 (IDE/type-checker) or Stage 2 (`comptime assert`) without crashing the
compiler.
"""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
PKG_DIR = ROOT / "package"

# Compiler crash markers — a SIGSEGV or internal compiler abort must NEVER be
# mistaken for an expected Stage-1 or Stage-2 compile error.
CRASH_MARKERS = (
    "Segmentation fault",
    "LLVM ERROR",
    "Stack dump",
    "Assertion failed",
    "PLEASE submit a bug report",
)

PRELUDE = """\
from moud import (
    Attr, BoolAttr, Cls, ContainerTag, CustomTag, DataAttr, Default, Flag,
    Flatten, Html, Id, InputType, Layout, Markup, RawTextWriter, Render, Skip,
    SkipIfEmpty, SkipIfNone, StaticAttr, SvgAttr, SvgTag, Tag, Template,
    ValueAttr, Void, VoidTag, attr, attrs, classes, cls, comment, custom_attr,
    custom_el, data, el, flag, html, html_stream, id, input_type,
    render_to_string, struct_to_html, svg_el, svg_sattr, table_of, void,
)
"""

CASES: list[tuple[str, str, str]] = [
    # =========================================================================
    # Stage 1: IDE / Type-System Errors (closed enum / signature enforcement)
    # =========================================================================
    (
        "ide_unknown_container_tag",
        PRELUDE + 'def main(): _ = el[ContainerTag.h99]("x")\n',
        "h99",
    ),
    (
        "ide_void_tag_passed_to_el",
        PRELUDE + 'def main(): _ = el[ContainerTag.br]("x")\n',
        "br",
    ),
    (
        "ide_container_tag_passed_to_void",
        PRELUDE + "def main(): _ = void[VoidTag.div]()\n",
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
        PRELUDE + 'def main(): _ = attr[ValueAttr.herf](String("/"))\n',
        "herf",
    ),
    (
        "ide_value_attr_passed_to_flag",
        PRELUDE + "def main(): _ = flag[BoolAttr.href](True)\n",
        "href",
    ),
    (
        "ide_unknown_input_type",
        PRELUDE + "def main(): _ = input_type[InputType.emial]()\n",
        "emial",
    ),
    (
        "ide_unknown_svg_tag",
        PRELUDE + "def main(): _ = svg_el[SvgTag.bogus]()\n",
        "bogus",
    ),
    (
        "ide_unknown_svg_attr",
        PRELUDE + 'def main(): _ = svg_sattr[SvgAttr.bogus, "1"]()\n',
        "bogus",
    ),
    # =========================================================================
    # Stage 2: Comptime Assert & Linear Safety (Layers 0, 1, 2 & 2b)
    # =========================================================================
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
        "comptime_duplicate_attr_case_insensitive",
        PRELUDE + 'def main(): _ = attrs(cls["a"](), custom_attr["CLASS"](String("b")))\n',
        "Duplicate HTML attribute",
    ),
    (
        "comptime_duplicate_class_nested_attr_pack",
        PRELUDE + 'def main(): _ = attrs(attrs(cls["a"]()), classes("b"))\n',
        "Duplicate HTML attribute",
    ),
    (
        "comptime_duplicate_cls_and_classes",
        PRELUDE + 'def main(): _ = attrs(cls["a"](), classes("b"))\n',
        "Duplicate HTML attribute",
    ),
    (
        "comptime_invalid_data_suffix",
        PRELUDE + 'def main(): _ = data["bad attr"](1)\n',
        "Invalid data-* attribute suffix",
    ),
    (
        "comptime_dom_multi_bare_attrs_hint",
        PRELUDE + 'def main(): _ = el[.div](cls["a"](), id["x"](), "hi")\n',
        "wrap multiple attributes in attrs(...)",
    ),
    (
        "comptime_stream_multi_bare_attrs_hint",
        PRELUDE
        + 'def main():\n    var out = String()\n    var doc = html_stream(out)\n'
        + '    doc.el[.div](cls["a"](), id["x"](), "hi")\n',
        "wrap multiple attributes in attrs(...)",
    ),
    (
        "linear_tag_scope_without_with",
        PRELUDE
        + "def main():\n    var out = String()\n    var doc = html_stream(out)\n"
        + "    var s = doc.open[.div]()\n",
        "TagScope must be used inside a `with` block",
    ),
    (
        "comptime_bare_list_rejected_in_dom",
        PRELUDE + 'def main(): _ = el[.ul]([String("a")])\n',
        "unrenderable type",
    ),
    (
        "comptime_bare_list_rejected_in_write_html",
        PRELUDE + 'def main(): _ = render_to_string([String("a")])\n',
        "Cannot render collection",
    ),
    (
        "comptime_invalid_html_comment",
        PRELUDE + 'def main(): _ = comment["a -- b"]()\n',
        "Invalid HTML comment",
    ),
    # =========================================================================
    # Stage 2: Comptime Assert Errors (Layer 3 Maud DSL — full ErrorKind matrix)
    # =========================================================================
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
        "dsl_unexpected_rbrace",
        PRELUDE + 'def main(): _ = html["div {} }"]()\n',
        "ErrorKind.unexpected_rbrace",
    ),
    (
        "dsl_unexpected_token",
        PRELUDE + 'def main(): _ = html["div { $ }"]()\n',
        "ErrorKind.unexpected_token",
    ),
    (
        "dsl_unterminated_string",
        PRELUDE + 'def main(): _ = html[\'p { "oops }\']()\n',
        "ErrorKind.unterminated_string",
    ),
    (
        "dsl_expected_semicolon",
        PRELUDE + 'def main(): _ = html["@doctype"]()\n',
        "ErrorKind.expected_semicolon",
    ),
    (
        "dsl_expected_ident",
        PRELUDE + 'def main(): _ = html["div. {}"]()\n',
        "ErrorKind.expected_ident",
    ),
    (
        "dsl_expected_lbrace",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var ok: Bool\n"
        + 'def main(): Template[M, "@if ok p {}"].validate()\n',
        "ErrorKind.expected_lbrace",
    ),
    (
        "dsl_expected_in_keyword",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var xs: List[String]\n"
        + 'def main(): Template[M, "@for x xs { li {} }"].validate()\n',
        "ErrorKind.expected_in_keyword",
    ),
    (
        "dsl_expected_attr_value",
        PRELUDE + 'def main(): _ = html["a href= 123 {}"]()\n',
        "ErrorKind.expected_attr_value",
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
        "dsl_duplicate_attr_case_insensitive",
        PRELUDE + 'def main(): _ = html[\'div data-X="1" data-x="2" {}\']()\n',
        "ErrorKind.duplicate_attr",
    ),
    (
        "dsl_duplicate_id_selector",
        PRELUDE + 'def main(): _ = html["div#a#b {}"]()\n',
        "ErrorKind.duplicate_id_selector",
    ),
    (
        "dsl_slot_count_mismatch",
        PRELUDE + 'def main(): _ = html[\'p { {} " " {} }\'](1)\n',
        "slot count mismatch",
    ),
    (
        "dsl_positional_index_out_of_range",
        PRELUDE + 'def main(): _ = html["p { {9} }"](1)\n',
        "ErrorKind.slot_count_mismatch",
    ),
    (
        "dsl_positional_slot_in_struct_template",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var name: String\n"
        + 'def main(): Template[User, "p { {} }"].validate()\n',
        "ErrorKind.positional_slot_in_struct_template",
    ),
    (
        "dsl_named_slot_in_positional_template",
        PRELUDE + 'def main(): _ = html["p { {name} }"]()\n',
        "ErrorKind.named_slot_in_positional_template",
    ),
    (
        "dsl_invalid_slot_syntax",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var name: String\n"
        + 'def main(): Template[User, "p { {name.} }"].validate()\n',
        "ErrorKind.invalid_slot_syntax",
    ),
    (
        "dsl_struct_unknown_field",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var name: String\n"
        + 'def main(): Template[User, "p { {typo} }"].validate()\n',
        "ErrorKind.unknown_field",
    ),
    (
        "dsl_nested_field_not_struct",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var age: Int\n"
        + 'def main(): Template[User, "p { {age.foo} }"].validate()\n',
        "ErrorKind.nested_field_not_struct",
    ),
    (
        "dsl_field_path_too_deep",
        PRELUDE
        + "@fieldwise_init\nstruct L5:\n    var v: Int\n"
        + "@fieldwise_init\nstruct L4:\n    var e: L5\n"
        + "@fieldwise_init\nstruct L3:\n    var d: L4\n"
        + "@fieldwise_init\nstruct L2:\n    var c: L3\n"
        + "@fieldwise_init\nstruct L1:\n    var b: L2\n"
        + "@fieldwise_init\nstruct Root:\n    var a: L1\n"
        + 'def main(): Template[Root, "p { {a.b.c.d.e} }"].validate()\n',
        "ErrorKind.field_path_too_deep",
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
    (
        "dsl_non_optional_attr_field",
        PRELUDE
        + "@fieldwise_init\nstruct User:\n    var name: String\n"
        + 'def main(): Template[User, "div title?={name} {}"].validate()\n',
        "ErrorKind.non_optional_attr_field",
    ),
    (
        "dsl_non_boolable_attr_field",
        PRELUDE
        + "struct NoBool:\n    var x: Int\n"
        + "struct Holder:\n    var nb: NoBool\n"
        + 'def main(): Template[Holder, "button disabled?={nb} {}"].validate()\n',
        "ErrorKind.non_boolable_attr_field",
    ),
    (
        "dsl_bool_attr_value_slot",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var flag: Bool\n"
        + 'def main(): Template[M, "button disabled={flag} {}"].validate()\n',
        "ErrorKind.bool_attr_value_slot",
    ),
    (
        "dsl_attr_xss_render_in_struct_template",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var mk: Markup\n"
        + 'def main(): Template[M, "div title={mk} {}"].validate()\n',
        "ErrorKind.unrenderable_attr_field",
    ),
    (
        "dsl_attr_xss_render_in_positional_html",
        PRELUDE + 'def main(): _ = html["div title={} {}"](Markup(String("x")))\n',
        "cannot be used in an attribute slot",
    ),
    (
        "dsl_unrenderable_field",
        PRELUDE
        + "struct Opaque:\n    var x: Int\n"
        + "struct Holder:\n    var o: Opaque\n"
        + 'def main(): Template[Holder, "p { {o} }"].validate()\n',
        "ErrorKind.unrenderable_field",
    ),
    (
        "dsl_bare_list_rejected_in_slot",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var tags: List[String]\n"
        + 'def main(): Template[M, "ul { {tags} }"].validate()\n',
        "ErrorKind.unrenderable_field",
    ),
    (
        "dsl_unmatched_else_directive",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var x: Int\n"
        + 'def main(): Template[M, "@else { p {} }"].validate()\n',
        "ErrorKind.unmatched_directive",
    ),
    (
        "dsl_match_non_enum_field",
        PRELUDE
        + "@fieldwise_init\nstruct M:\n    var age: Int\n"
        + 'def main(): Template[M, "@match age { _ { p {} } }"].validate()\n',
        "ErrorKind.non_enum_match_field",
    ),
    (
        "dsl_match_unknown_case",
        PRELUDE
        + "enum St:\n    case a\n    case b\n"
        + "@fieldwise_init\nstruct M:\n    var s: St\n"
        + 'def main(): Template[M, "@match s { .bogus { p {} } _ { p {} } }"].validate()\n',
        "ErrorKind.unknown_match_case",
    ),
    (
        "dsl_match_duplicate_case",
        PRELUDE
        + "enum St:\n    case a\n    case b\n"
        + "@fieldwise_init\nstruct M:\n    var s: St\n"
        + 'def main(): Template[M, "@match s { .a { p {} } .a { p {} } .b { p {} } }"].validate()\n',
        "ErrorKind.duplicate_match_case",
    ),
    (
        "dsl_match_non_exhaustive",
        PRELUDE
        + "enum St:\n    case a\n    case b\n"
        + "@fieldwise_init\nstruct M:\n    var s: St\n"
        + 'def main(): Template[M, "@match s { .a { p {} } }"].validate()\n',
        "ErrorKind.non_exhaustive_match",
    ),
    (
        "dsl_match_invalid_binding_on_unit_case",
        PRELUDE
        + "enum St:\n    case a\n    case b\n"
        + "@fieldwise_init\nstruct M:\n    var s: St\n"
        + 'def main(): Template[M, "@match s { .a(x) { p {} } _ { p {} } }"].validate()\n',
        "ErrorKind.invalid_match_binding",
    ),
    # =========================================================================
    # Stage 2: Comptime Assert Errors (Layer 4 Struct-to-HTML Annotations)
    # =========================================================================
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
    (
        "struct_html_invalid_cls_control_byte",
        PRELUDE
        + '@__annotation(Cls["bad\\x00"]())\n@fieldwise_init\nstruct Bad(Render):\n'
        + "    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Invalid CSS class list",
    ),
    (
        "struct_html_invalid_id_with_space",
        PRELUDE
        + '@__annotation(Id["has space"]())\n@fieldwise_init\nstruct Bad(Render):\n'
        + "    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Invalid HTML id",
    ),
    (
        "struct_html_invalid_data_attr_xss",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + """    @__annotation(DataAttr['x="1" onclick="x']())\n    var x: Int\n"""
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Invalid data-* suffix",
    ),
    (
        "struct_html_table_of_invalid_cls_control_byte",
        PRELUDE
        + "@fieldwise_init\nstruct Row(Copyable, Movable):\n    var id: Int\n"
        + 'def main():\n    var rows = [Row(1)]\n'
        + '    _ = render_to_string(table_of[cls="bad\\x00"](Span(rows)))\n',
        "Invalid CSS class list",
    ),
    (
        "struct_html_misplaced_skip_on_struct",
        PRELUDE
        + "@__annotation(Skip())\n@fieldwise_init\nstruct Bad(Render):\n"
        + "    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Field-only annotation",
    ),
    (
        "struct_html_misplaced_layout_on_field",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + "    @__annotation(Layout[.table_row]())\n    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Struct-only annotation",
    ),
    (
        "struct_html_skip_combined_with_cls",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + '    @__annotation(Skip(), Cls["x"]())\n    var x: Int\n'
        + "def main(): _ = render_to_string(Bad(1))\n",
        "combines Skip() with rendering annotations",
    ),
    (
        "struct_html_skip_if_empty_on_int",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + "    @__annotation(SkipIfEmpty())\n    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "SkipIfEmpty()",
    ),
    (
        "struct_html_default_on_int",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + '    @__annotation(Default["N/A"]())\n    var x: Int\n'
        + "def main(): _ = render_to_string(Bad(1))\n",
        "Default[...]",
    ),
    (
        "struct_html_duplicate_bound_attr_case_insensitive",
        PRELUDE
        + "@fieldwise_init\nstruct Bad(Render):\n"
        + '    @__annotation(DataAttr["ID"]())\n    var a: Int\n'
        + '    @__annotation(DataAttr["id"]())\n    var b: Int\n'
        + "def main(): _ = render_to_string(Bad(1, 2))\n",
        "Duplicate bound HTML attribute",
    ),
    # =========================================================================
    # Stage 1 & 2: Hardening & New Safety Guarantees (Mojo 1.3.0)
    # =========================================================================
    (
        "linear_svg_tag_scope_without_with",
        PRELUDE
        + "def main():\n    var out = String()\n    var doc = html_stream(out)\n"
        + "    with doc.open[.svg]() as svg:\n"
        + "        var g = svg.svg_open[.g]()\n",
        "SvgTagScope must be used inside a `with` block",
    ),
    (
        "linear_custom_tag_scope_without_with",
        PRELUDE
        + "def main():\n    var out = String()\n    var doc = html_stream(out)\n"
        + '    var c = doc.custom_open["my-card"]()\n',
        "CustomTagScope must be used inside a `with` block",
    ),
    (
        "raw_text_writer_invalid_tag",
        PRELUDE
        + "def main():\n    var out = String()\n    var w = RawTextWriter[.div](out)\n",
        "RawTextWriter requires a raw-text tag",
    ),
    (
        "stream_open_raw_text_script_rejected",
        PRELUDE
        + "def main():\n    var out = String()\n    var doc = html_stream(out)\n"
        + "    with doc.open[.script]() as sc:\n        pass\n",
        "for raw-text tags to ensure </script> guarding",
    ),
    (
        "bare_set_rejected_in_write_html",
        PRELUDE
        + "from std.collections import Set\n"
        + "def main(): _ = render_to_string(Set[String]())\n",
        "Cannot render collection",
    ),
    (
        "bare_deque_rejected_in_write_html",
        PRELUDE
        + "from std.collections import Deque\n"
        + "def main(): _ = render_to_string(Deque[String]())\n",
        "Cannot render collection",
    ),
    (
        "dsl_bare_set_rejected",
        PRELUDE
        + "from std.collections import Set\n"
        + "@fieldwise_init\nstruct M(Movable):\n    var xs: Set[String]\n"
        + 'def main(): Template[M, "p { {xs} }"].validate()\n',
        "ErrorKind.unrenderable_field",
    ),
    (
        "dsl_bare_deque_rejected",
        PRELUDE
        + "from std.collections import Deque\n"
        + "@fieldwise_init\nstruct M(Movable):\n    var xs: Deque[String]\n"
        + 'def main(): Template[M, "p { {xs} }"].validate()\n',
        "ErrorKind.unrenderable_field",
    ),
    (
        "dsl_pos_opt_attr_render_rejected",
        PRELUDE
        + 'def main(): _ = html["div title?={} {}"](Optional(el[.b]("x")))\n',
        "attribute-safe Writable",
    ),
    (
        "dsl_pos_opt_class_render_rejected",
        PRELUDE
        + 'def main(): _ = html["div class?={} {}"](Optional(el[.b]("x")))\n',
        "attribute-safe Writable",
    ),
    (
        "dsl_pos_dual_attr_non_boolable_rejected",
        PRELUDE
        + "@fieldwise_init\nstruct NotBoolable(Copyable, Movable):\n    var v: Int\n"
        + 'def main(): _ = html["div hidden?={} {}"](NotBoolable(1))\n',
        "must be Boolable or Optional",
    ),
    (
        "dsl_struct_dyn_class_render_rejected",
        PRELUDE
        + "@fieldwise_init\nstruct M(Copyable, Movable):\n    var node: Markup\n"
        + 'def main(): Template[M, "div class={node} {}"].validate()\n',
        "ErrorKind.unrenderable_attr_field",
    ),
    (
        "dsl_max_nesting_exceeded",
        PRELUDE
        + 'def main(): _ = html["'
        + ("div { " * 68)
        + ("}" * 68)
        + '"]()\n',
        "ErrorKind.max_nesting_exceeded",
    ),
    (
        "dsl_max_scope_depth_exceeded",
        PRELUDE
        + "@fieldwise_init\nstruct L4(Copyable, Movable):\n    var xs: List[String]\n"
        + "@fieldwise_init\nstruct L3(Copyable, Movable):\n    var xs: List[L4]\n"
        + "@fieldwise_init\nstruct L2(Copyable, Movable):\n    var xs: List[L3]\n"
        + "@fieldwise_init\nstruct L1(Copyable, Movable):\n    var xs: List[L2]\n"
        + "@fieldwise_init\nstruct L0(Copyable, Movable):\n    var xs: List[L1]\n"
        + 'def main(): Template[L0, "@for a in xs { @for b in a.xs { @for c in b.xs { @for d in c.xs { @for e in d.xs { p { {e} } } } } } }"].validate()\n',
        "ErrorKind.max_scope_depth_exceeded",
    ),
    (
        "dsl_empty_compound_attr",
        PRELUDE + 'def main(): _ = html["a href=() {}"]()\n',
        "cannot be empty",
    ),
    (
        "struct_html_flatten_duplicate_id",
        PRELUDE
        + '@__annotation(Id["b"]())\n@fieldwise_init\nstruct Sub(Copyable, Movable):\n    var x: Int\n'
        + '@__annotation(Id["a"]())\n@fieldwise_init\nstruct Parent(Copyable, Movable, Render):\n'
        + "    @__annotation(Flatten())\n    var sub: Sub\n"
        + "def main(): _ = render_to_string(Parent(Sub(1)))\n",
        "Duplicate hoisted HTML attribute 'id' across Flatten()",
    ),
    (
        "struct_html_flatten_duplicate_data_attr",
        PRELUDE
        + "@fieldwise_init\nstruct Sub(Copyable, Movable):\n"
        + '    @__annotation(DataAttr["X"]())\n    var y: Int\n'
        + "@fieldwise_init\nstruct Parent(Copyable, Movable, Render):\n"
        + '    @__annotation(DataAttr["x"]())\n    var x: Int\n'
        + "    @__annotation(Flatten())\n    var sub: Sub\n"
        + "def main(): _ = render_to_string(Parent(1, Sub(2)))\n",
        "across Flatten()",
    ),
    (
        "struct_html_flatten_static_class_collision",
        PRELUDE
        + '@__annotation(StaticAttr[.class_, "b"]())\n@fieldwise_init\nstruct Sub(Copyable, Movable):\n    var x: Int\n'
        + '@__annotation(Cls["a"]())\n@fieldwise_init\nstruct Parent(Copyable, Movable, Render):\n'
        + "    @__annotation(Flatten())\n    var sub: Sub\n"
        + "def main(): _ = render_to_string(Parent(Sub(1)))\n",
        "across Flatten()",
    ),
    (
        "struct_html_duplicate_layout_html_semantic",
        PRELUDE
        + "@__annotation(Html(.div, layout=.semantic), Layout[.table_row]())\n"
        + "@fieldwise_init\nstruct Bad(Copyable, Movable, Render):\n    var x: Int\n"
        + "def main(): _ = render_to_string(Bad(1))\n",
        "multiple Layout[...]/Html(layout=...)",
    ),
    (
        "comptime_c1_control_attr_name",
        PRELUDE + 'def main(): _ = custom_attr["a\\u0080b"](String("x"))\n',
        "Invalid",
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
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
        )
        combined = proc.stdout + "\n" + proc.stderr
        if proc.returncode == 0:
            return (name, False, "UNEXPECTEDLY COMPILED (expected failure)!")
        if proc.returncode < 0 or proc.returncode > 128:
            return (
                name,
                False,
                f"COMPILER CRASHED (exit code {proc.returncode})!\n{combined[:600]}",
            )
        for marker in CRASH_MARKERS:
            if marker in combined:
                return (
                    name,
                    False,
                    f"COMPILER CRASH MARKER {marker!r} detected!\n{combined[:600]}",
                )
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
