"""Struct-to-HTML public entry points (`struct_to_html`, `write_struct_html`, `table_of`)."""

from std.collections import ImmSpan
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.escape import comptime_escape_html
from ..core.render import (
    Markup,
    Render,
    _reflect_emit_tr_open,
    _reflect_render_struct,
    _reflect_render_table_cells,
    _reflect_struct_size_hint,
    render_to_string,
)
from ..vocab.names import is_valid_class_list, is_valid_id
from .annotations import (
    field_display_label,
    field_is_flattened,
    field_is_parent_attr,
    field_is_skipped,
    validate_struct_html_annotations,
)


def write_struct_html[T: AnyType](value: T, mut writer: Some[Writer]):
    """Render any Mojo struct (or `enum`/`union`) `T` to HTML via compile-time reflection.
    """
    _reflect_render_struct(value, writer)


def struct_to_html[T: AnyType](value: T) -> Markup:
    """Render any Mojo struct (or `enum`/`union`) `T` into an owned `Markup` string.
    """
    comptime hint = _reflect_struct_size_hint[T]()
    var out = String(capacity_bytes=hint)
    _reflect_render_struct(value, out)
    return Markup(out^)


def _append_table_headers[T: AnyType](mut out: String):
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if not field_is_skipped[T, i]() and not field_is_parent_attr[
            T, i
        ]():
            comptime if field_is_flattened[T, i]():
                validate_struct_html_annotations[types[i]]()
                _append_table_headers[types[i]](out)
            else:
                out += "<th>"
                out += field_display_label[T, i]()
                out += "</th>"


def _table_header_html[
    T: AnyType, cls: StaticString, id: StaticString
]() -> String:
    comptime if id.byte_length() > 0:
        comptime assert is_valid_id(id), String(
            t"Invalid HTML id in table_of[id='{id}']."
        )
    comptime if cls.byte_length() > 0:
        comptime assert is_valid_class_list(cls), String(
            t"Invalid CSS class list in table_of[cls='{cls}']."
        )
    var out = String("<table")
    comptime if id.byte_length() > 0:
        out += ' id="'
        out += comptime_escape_html(id)
        out += '"'
    comptime if cls.byte_length() > 0:
        out += ' class="'
        out += comptime_escape_html(cls)
        out += '"'
    out += "><thead><tr>"
    _append_table_headers[T](out)
    out += "</tr></thead><tbody>"
    return out^


struct TableView[
    T: AnyType,
    origin: ImmOrigin,
    cls: StaticString = "",
    id: StaticString = "",
](Copyable, Render):
    """Zero-cost HTML `<table>` renderer for any slice (or `List`) of structs `ImmSpan[T, origin]`.

    The entire `<table ...><thead><tr><th>...</th></tr></thead><tbody>` header is
    computed from `reflect[T]` (including `Label[...]` and `Flatten()`) at compile
    time and baked into `.rodata`. Row-level `Attr`/`Flag`/`DataAttr`/`HxAttr` and
    `Cls`/`StaticAttr`/`StaticFlag` annotations are hoisted onto each `<tr>`.
    """

    comptime _header_html = get_static_string[
        _table_header_html[Self.T, Self.cls, Self.id]()
    ]()
    comptime static_size_hint = Self._header_html.byte_length() + 16

    var rows: ImmSpan[Self.T, Self.origin]

    def __init__(
        out self, rows: ImmSpan[Self.T, Self.origin]
    ) __accesses(none Self.origin):
        validate_struct_html_annotations[Self.T]()
        comptime if Self.id.byte_length() > 0:
            comptime assert is_valid_id(
                Self.id
            ), t"Invalid HTML id in table_of[id='{Self.id}']."
        comptime if Self.cls.byte_length() > 0:
            comptime assert is_valid_class_list(
                Self.cls
            ), t"Invalid CSS class list in table_of[cls='{Self.cls}']."
        self.rows = rows

    def render_to(self, mut writer: Some[Writer]):
        validate_struct_html_annotations[Self.T]()
        writer.write_string(Self._header_html)
        for row_idx in range(len(self.rows)):
            ref row = self.rows[row_idx]
            _reflect_emit_tr_open(row, writer)
            _reflect_render_table_cells(row, writer)
            writer.write_string(StaticString("</tr>"))
        writer.write_string(StaticString("</tbody></table>"))


def table_of[
    T: AnyType,
    origin: ImmOrigin,
    //,
    cls: StaticString = "",
    id: StaticString = "",
](rows: ImmSpan[T, origin]) -> TableView[T, origin, cls, id]:
    """Create a zero-cost `Render` HTML table from a slice (or `List`) of structs.
    """
    return TableView[T, origin, cls, id](rows)


def table_of[
    T: AnyType,
    N: Int,
    origin: ImmOrigin,
    //,
    cls: StaticString = "",
    id: StaticString = "",
](ref[origin] rows: Array[T, N]) -> TableView[
    T, type_of(Span(rows)).origin, cls, id
]:
    """Create a zero-cost `Render` HTML table from an `Array` of structs."""
    return TableView[T, type_of(Span(rows)).origin, cls, id](Span(rows))
