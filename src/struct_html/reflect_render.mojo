"""Struct-to-HTML public entry points (`struct_to_html`, `write_struct_html`, `table_of`)."""

from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.render import (
    Markup,
    Render,
    _reflect_render_struct,
    _render_field_body_value,
    render_to_string,
)
from .annotations import (
    field_is_parent_attr,
    field_is_skipped,
    validate_struct_html_annotations,
)


def write_struct_html[T: AnyType](value: T, mut writer: Some[Writer]):
    """Render any Mojo struct `T` to HTML via compile-time reflection + `@__annotation`.
    """
    _reflect_render_struct(value, writer)


def struct_to_html[T: AnyType](value: T) -> Markup:
    """Render any Mojo struct `T` into an owned `Markup` string."""
    var out = String()
    _reflect_render_struct(value, out)
    return Markup(out^)


def _table_header_html[T: AnyType, cls: StaticString]() -> String:
    var out = String("<table")
    if cls.byte_length() > 0:
        out += ' class="'
        out += cls
        out += '"'
    out += "><thead><tr>"
    comptime names = reflect[T].field_names()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if not field_is_skipped[T, i]() and not field_is_parent_attr[
            T, i
        ]():
            out += "<th>"
            out += comptime (names[i])
            out += "</th>"
    out += "</tr></thead><tbody>"
    return out^


struct TableView[T: AnyType, origin: ImmOrigin, cls: StaticString = ""](
    Copyable, Deinitable, Movable, Render
):
    """Zero-cost HTML `<table>` renderer for any slice of structs `Span[T, origin]`.

    The entire `<table><thead><tr><th>...</th></tr></thead><tbody>` header is
    computed from `reflect[T].field_names()` at compile time and baked into `.rodata`.
    """

    comptime _header_html = get_static_string[
        _table_header_html[Self.T, Self.cls]()
    ]()

    var rows: Span[Self.T, Self.origin]

    def __init__(out self, rows: Span[Self.T, Self.origin]):
        validate_struct_html_annotations[Self.T]()
        self.rows = rows

    def render_to(self, mut writer: Some[Writer]):
        validate_struct_html_annotations[Self.T]()
        writer.write_string(Self._header_html)
        comptime count = reflect[Self.T].field_count()
        for row_idx in range(len(self.rows)):
            ref row = self.rows[row_idx]
            writer.write_string(StaticString("<tr>"))
            comptime for i in range(count):
                comptime if not field_is_skipped[
                    Self.T, i
                ]() and not field_is_parent_attr[Self.T, i]():
                    writer.write_string(StaticString("<td>"))
                    _render_field_body_value[Self.T, i](
                        reflect[Self.T].field_ref[i](row), writer
                    )
                    writer.write_string(StaticString("</td>"))
            writer.write_string(StaticString("</tr>"))
        writer.write_string(StaticString("</tbody></table>"))


def table_of[
    T: AnyType, origin: ImmOrigin, //, cls: StaticString = ""
](rows: Span[T, origin]) -> TableView[T, origin, cls]:
    """Create a zero-cost `Render` HTML table from a slice of structs."""
    return TableView[T, origin, cls](rows)
