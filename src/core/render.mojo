"""Core rendering trait (`Render`), pre-escaped HTML wrappers, sum types, and reflection defaults."""

from std.builtin.enum_like import EnumLike
from std.builtin.rebind import downcast
from std.builtin.tuple import __TupleLike
from std.builtin.variadics import ParameterList, TypeList
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..struct_html.annotations import (
    StructLayout,
    _is_direct_emptiable,
    field_attr,
    field_classes,
    field_data_suffix,
    field_default,
    field_default_escaped,
    field_display_label,
    field_flag,
    field_format_value,
    field_has_fmt,
    field_hx_suffix,
    field_id,
    field_is_bare_items,
    field_is_dynamic_class_attr,
    field_is_flattened,
    field_is_parent_attr,
    field_is_raw,
    field_is_skipped,
    field_is_text,
    field_skip_if_empty,
    field_skip_if_none,
    field_static_attrs_html,
    field_tag,
    field_void,
    struct_classes,
    struct_effective_tag,
    struct_has_html_annotations,
    struct_id,
    struct_layout,
    struct_static_attrs_html,
    validate_struct_html_annotations,
)
from ..vocab.attrs import BoolAttr, EncType, LinkTarget, ValueAttr
from ..vocab.names import enum_wire_name_by_idx, is_valid_html_comment
from ..vocab.tags import ContainerTag, Doctype, VoidTag
from ._ref_visit import _DictVisit, _DictVisitor, _RefVisit
from .escape import (
    EscapingWriter,
    RawTextWriter,
    comptime_escape_html,
    comptime_escape_raw_text,
)


# ===-----------------------------------------------------------------------===#
# Render trait (with default compile-time reflection implementation)
# ===-----------------------------------------------------------------------===#


trait Render:
    """A type that renders pre-escaped HTML directly into any `Writer`.

    Simple or `@__annotation`-decorated structs can conform to `Render` without
    writing `render_to` — the default implementation uses `reflect[Self]` to
    emit `.rodata`-folded HTML at compile time.

    Note: Self-recursive structs (e.g. `TreeNode` holding `List[TreeNode]`) work
    with the default reflection `render_to` and `@fieldwise_init` directly.
    """

    comptime static_size_hint: Int = _reflect_struct_size_hint[Self]()
    """Compile-time byte-length hint for pre-sizing output buffers."""

    def render_to(self, mut writer: Some[Writer]):
        """Write HTML directly into `writer` without double-escaping."""
        _reflect_render_struct(self, writer)


# ===-----------------------------------------------------------------------===#
# PreEscaped & Markup
# ===-----------------------------------------------------------------------===#


struct PreEscaped[origin: ImmOrigin](Render, TrivialRegisterPassable, Writable):
    """Non-owning view of pre-escaped raw HTML (equivalent to Maud's `PreEscaped<&str>`).
    """

    var raw: StringSpan[Self.origin]

    @inline(.always)
    def __init__(
        out self, raw: StringSpan[Self.origin]
    ) __accesses(none Self.origin):
        self.raw = raw

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        writer.write_string(self.raw)

    @inline(.always)
    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.raw)


def raw_html[origin: ImmOrigin](html: StringSpan[origin]) -> PreEscaped[origin]:
    """Wrap a trusted raw HTML span so it is emitted verbatim without escaping.
    """
    return PreEscaped(html)


def raw_static(html: StaticString) -> PreEscaped[ImmStaticOrigin]:
    """Wrap a compile-time `StaticString` as trusted raw HTML."""
    return PreEscaped(html)


struct Markup(Boolable, Copyable, Equatable, Render, Sized, Writable):
    """Owned pre-escaped HTML string (equivalent to Maud's `Markup = PreEscaped<String>`).
    """

    var html: String

    @inline(.always)
    def __init__(out self):
        self.html = String()

    @inline(.always)
    def __init__(out self, var html: String):
        self.html = html^

    @inline(.always)
    def __eq__(self, other: Self) -> Bool:
        return self.html == other.html

    @inline(.always)
    def __eq__(self, other: StringSpan) -> Bool:
        return StringSpan(self.html) == other

    @inline(.always)
    def __ne__(self, other: StringSpan) -> Bool:
        return StringSpan(self.html) != other

    @inline(.always)
    def __len__(self) -> Int:
        return self.html.byte_length()

    @inline(.always)
    def byte_length(self) -> Int:
        return self.html.byte_length()

    @inline(.always)
    def __bool__(self) -> Bool:
        return self.html.byte_length() > 0

    @inline(.always)
    def into_string(deinit self) -> String:
        """Consume `Markup` and return its underlying `String` without copying.
        """
        return self.html^

    @inline(.always)
    def as_span(ref self) -> StringSpan[origin_of(self.html)]:
        return StringSpan(self.html)

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        writer.write_string(self.html)

    @inline(.always)
    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.html)


# ===-----------------------------------------------------------------------===#
# Compile-time value dispatch (Render vs Optional vs Writable)
# ===-----------------------------------------------------------------------===#


def _is_optional[T: AnyType]() -> Bool:
    return conforms_to(T, EnumLike) and (
        reflect[T].base_name() == "Optional"
        or reflect[T].base_name() == "OptionalReg"
    )


def _is_disallowed_collection[T: AnyType]() -> Bool:
    comptime base = reflect[T].base_name()
    return base == "List" or base == "Array" or base == "Dict" or base == "Span"


@inline(.always)
def _write_optional_html[T: EnumLike](value: T, mut writer: Some[Writer]):
    """Unwrap an `Optional`/`OptionalReg` via `EnumLike` without copying the payload.
    """
    comptime SomeTuple = TypeList[Trait=AnyType, T._enum_case_types]()[1]
    comptime assert conforms_to(
        SomeTuple, __TupleLike
    ), "Optional Some payload must be a Tuple"
    comptime InnerTypes = TypeList[
        Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
    ]()
    comptime assert (
        SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
    ), "Optional Some payload must be a single-element Tuple"

    if value._get_enum_discriminant() == 1:
        # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
        ref payload = value._unsafe_get_enum_payload[1]()
        write_html_value(payload[0], writer)


def is_html_value_renderable[T: AnyType]() -> Bool:
    """Compile-time predicate: True iff `T` can be rendered by `write_html_value`.
    """
    comptime if conforms_to(T, Render):
        return True
    elif _is_optional[T]():
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[T, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        return is_html_value_renderable[InnerTypes[0]]()
    elif _is_disallowed_collection[T]():
        return False
    elif conforms_to(T, Writable):
        return True
    else:
        return False


@inline(.always)
def write_html_value[T: AnyType](value: T, mut writer: Some[Writer]):
    """Render any `Render`, `Optional[Renderable]`, or `Writable` value to HTML.
    """
    comptime if conforms_to(T, Render):
        value.render_to(writer)
    elif conforms_to(T, EnumLike) and _is_optional[T]():
        _write_optional_html(value, writer)
    elif _is_disallowed_collection[T]():
        comptime assert False, String(
            t"Cannot render collection '{reflect[T].name()}' directly as HTML"
            t" (would emit debug repr); use `each(...)` / `each_el[.li](...)`"
            t" or `@for item in ...`."
        )
    elif conforms_to(T, Writable):
        var esc = EscapingWriter(writer)
        value.write_to(esc)
    else:
        comptime assert False, String(
            t"Type '{reflect[T].name()}' cannot be rendered as HTML: conform to"
            t" `Render` or `Writable`."
        )


@inline(.always)
def _write_raw_text_inner[
    tag: ContainerTag, T: AnyType, W: Writer, origin: MutOrigin
](value: T, mut raw_w: RawTextWriter[tag, W, origin]):
    comptime if conforms_to(T, EnumLike) and _is_optional[T]():
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[T, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 1:
            # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
            ref payload = value._unsafe_get_enum_payload[1]()
            _write_raw_text_inner(payload[0], raw_w)
    elif _is_disallowed_collection[T]():
        comptime assert False, String(
            t"Cannot render collection '{reflect[T].name()}' directly inside"
            t" <{ContainerTag.wire_name[tag]()}>; iterate explicitly instead."
        )
    elif conforms_to(T, Writable):
        value.write_to(raw_w)
    elif conforms_to(T, Render):
        value.render_to(raw_w)
    else:
        comptime assert False, String(
            t"Raw-text element <{ContainerTag.wire_name[tag]()}> child of type"
            t" '{reflect[T].name()}' must conform to `Writable`, `Render`, or"
            t" `Optional`."
        )


@inline(.always)
def write_raw_text_value[
    tag: ContainerTag, T: AnyType
](value: T, mut writer: Some[Writer]):
    """Write a value safely into a `<script>` or `<style>` raw-text element.

    Unwraps `Optional` without copying, avoids HTML entity-escaping JS/CSS for
    `Writable` values, and guards every emitted byte through `RawTextWriter[tag]`
    against `</script`, `<!--`, and `</style` breakouts.
    """
    var raw_w = RawTextWriter[tag](writer)
    _write_raw_text_inner(value, raw_w)
    raw_w.flush()


def _size_hint[T: AnyType]() -> Int:
    comptime if conforms_to(T, Render):
        return downcast[T, Render].static_size_hint
    return 0


def render_to[T: AnyType](value: T, mut writer: Some[Writer]):
    """Stream any renderable HTML value directly into `writer`."""
    write_html_value(value, writer)


def render_to_string[T: AnyType](value: T) -> Markup:
    """Render any renderable HTML value into an owned `Markup` string."""
    comptime hint = _size_hint[T]()
    var out = String(capacity_bytes=hint)
    write_html_value(value, out)
    return Markup(out^)


# ===-----------------------------------------------------------------------===#
# Compile-time reflection struct-to-HTML engine (backs `Render` default)
# ===-----------------------------------------------------------------------===#


def _collect_static_classes_str[T: AnyType]() -> String:
    """Collect `Cls[...]`/`Html(cls=...)` from `T` and any `Flatten()` child structs.
    """
    var out = String(struct_classes[T]())
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if field_is_flattened[T, i]():
            comptime sub = _collect_static_classes_str[types[i]]()
            comptime if sub.byte_length() > 0:
                if out.byte_length() > 0:
                    out += " "
                out += sub
    return out^


def _collect_static_classes[T: AnyType]() -> StaticString:
    return get_static_string[_collect_static_classes_str[T]()]()


def _has_dynamic_class_field[T: AnyType]() -> Bool:
    """Return True if `T` or any `Flatten()` child carries an `Attr[.class_]()` field.
    """
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if field_is_flattened[T, i]():
            comptime if _has_dynamic_class_field[types[i]]():
                return True
        elif field_is_dynamic_class_attr[T, i]():
            return True
    return False


def _collect_static_id[T: AnyType]() -> Optional[StaticString]:
    comptime own = struct_id[T]()
    comptime if case .some(id_val) = own:
        return id_val
    else:
        comptime types = reflect[T].field_types()
        comptime count = reflect[T].field_count()
        comptime for i in range(count):
            comptime if field_is_flattened[T, i]():
                comptime sub = _collect_static_id[types[i]]()
                comptime if case .some(sid) = sub:
                    return sid
        return Optional[StaticString](None)


def _struct_open_prefix[T: AnyType, include_static_cls: Bool]() -> String:
    comptime tag = struct_effective_tag[T]()
    var out = String("<", ContainerTag.wire_name[tag]())
    comptime if case .some(id_val) = _collect_static_id[T]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime if include_static_cls:
        comptime cls_val = _collect_static_classes[T]()
        comptime if cls_val.byte_length() > 0:
            out += ' class="'
            out += cls_val
            out += '"'
    comptime static_attrs = struct_static_attrs_html[T]()
    comptime if static_attrs.byte_length() > 0:
        out += static_attrs
    return out^


def _tr_open_prefix[T: AnyType, include_static_cls: Bool]() -> String:
    """Opening `<tr...` prefix for `table_of` rows (omits static `id` to avoid duplicate row IDs).
    """
    var out = String("<tr")
    comptime if include_static_cls:
        comptime cls_val = _collect_static_classes[T]()
        comptime if cls_val.byte_length() > 0:
            out += ' class="'
            out += cls_val
            out += '"'
    comptime static_attrs = struct_static_attrs_html[T]()
    comptime if static_attrs.byte_length() > 0:
        out += static_attrs
    return out^


def _field_open_tag[T: AnyType, idx: Int, tag: ContainerTag]() -> String:
    var out = String("<", ContainerTag.wire_name[tag]())
    comptime if case .some(id_val) = field_id[T, idx]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime cls_val = field_classes[T, idx]()
    comptime if cls_val.byte_length() > 0:
        out += ' class="'
        out += cls_val
        out += '"'
    comptime static_attrs = field_static_attrs_html[T, idx]()
    comptime if static_attrs.byte_length() > 0:
        out += static_attrs
    out += ">"
    return out^


def _field_void_prefix[T: AnyType, idx: Int, vtag: VoidTag]() -> String:
    var out = String("<", VoidTag.wire_name[vtag]())
    comptime if case .some(id_val) = field_id[T, idx]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime cls_val = field_classes[T, idx]()
    comptime if cls_val.byte_length() > 0:
        out += ' class="'
        out += cls_val
        out += '"'
    comptime static_attrs = field_static_attrs_html[T, idx]()
    comptime if static_attrs.byte_length() > 0:
        out += static_attrs
    return out^


def _field_layout_open_tag[
    T: AnyType, idx: Int, layout: StructLayout
]() -> String:
    """Build `.rodata`-foldable opening wrapper for undecorated layout fields,
    preserving any `Id`, `Cls`, `Label`, `StaticAttr`, or `StaticFlag` on the field.
    """
    comptime id_opt = field_id[T, idx]()
    comptime cls_val = field_classes[T, idx]()
    comptime static_attrs = field_static_attrs_html[T, idx]()
    var out = String()

    comptime match layout:
        case .definition_list:
            out += "<dt>"
            out += field_display_label[T, idx]()
            out += "</dt><dd"
            comptime if case .some(id_val) = id_opt:
                out += ' id="'
                out += comptime_escape_html(id_val)
                out += '"'
            comptime if cls_val.byte_length() > 0:
                out += ' class="'
                out += cls_val
                out += '"'
            comptime if static_attrs.byte_length() > 0:
                out += static_attrs
            out += ">"
        case .table_row:
            out += "<td"
            comptime if case .some(id_val) = id_opt:
                out += ' id="'
                out += comptime_escape_html(id_val)
                out += '"'
            comptime if cls_val.byte_length() > 0:
                out += ' class="'
                out += cls_val
                out += '"'
            comptime if static_attrs.byte_length() > 0:
                out += static_attrs
            out += ">"
        case .list_items:
            out += "<li"
            comptime if case .some(id_val) = id_opt:
                out += ' id="'
                out += comptime_escape_html(id_val)
                out += '"'
            comptime if cls_val.byte_length() > 0:
                out += ' class="'
                out += cls_val
                out += '"'
            comptime if static_attrs.byte_length() > 0:
                out += static_attrs
            out += ">"
        case .semantic:
            out += "<div"
            comptime if case .some(id_val) = id_opt:
                out += ' id="'
                out += comptime_escape_html(id_val)
                out += '"'
            out += ' class="'
            out += reflect[T].field_names()[idx]
            comptime if cls_val.byte_length() > 0:
                out += " "
                out += cls_val
            out += '"'
            comptime if static_attrs.byte_length() > 0:
                out += static_attrs
            out += ">"
    return out^


def _reflect_struct_size_hint[T: AnyType]() -> Int:
    """Non-recursive compile-time static byte-length hint for reflected `Render` structs.

    Never recurses into field types (safe for self-recursive structs like `TreeNode`)
    and never invokes validation (safe for custom `Render` conformers).
    """
    comptime if not reflect[T].is_struct() or conforms_to(T, EnumLike):
        return 0
    else:
        comptime bn = reflect[T].base_name()
        comptime if T == Markup or bn == "PreEscaped":
            return 0
        else:
            comptime tag = struct_effective_tag[T]()
            comptime layout = struct_layout[T]()
            var total = (
                ContainerTag.open_prefix[tag]().byte_length()
                + 1
                + ContainerTag.close_tag[tag]().byte_length()
            )
            comptime if case .some(id_val) = struct_id[T]():
                total += 6 + id_val.byte_length()
            comptime cls_val = struct_classes[T]()
            comptime if cls_val.byte_length() > 0:
                total += 9 + cls_val.byte_length()
            total += struct_static_attrs_html[T]().byte_length()

            comptime count = reflect[T].field_count()
            comptime for i in range(count):
                comptime if (
                    not field_is_skipped[T, i]()
                    and not field_is_parent_attr[T, i]()
                    and not field_is_flattened[T, i]()
                    and not field_is_text[T, i]()
                ):
                    comptime if case .some(vtag) = field_void[T, i]():
                        total += (
                            _field_void_prefix[T, i, vtag]().byte_length() + 1
                        )
                    elif case .some(ftag) = field_tag[T, i]():
                        total += (
                            _field_open_tag[T, i, ftag]().byte_length()
                            + ContainerTag.close_tag[ftag]().byte_length()
                        )
                    else:
                        total += _field_layout_open_tag[
                            T, i, layout
                        ]().byte_length()
                        comptime match layout:
                            case .definition_list:
                                total += 5  # </dd>
                            case .table_row:
                                total += 5  # </td>
                            case .list_items:
                                total += 5  # </li>
                            case .semantic:
                                total += 6  # </div>
            return total


@inline(.always)
def _is_direct_value_empty[F: AnyType](value: F) -> Bool:
    comptime if F == String:
        return rebind[String](value).byte_length() == 0
    elif reflect[F].is_struct() and reflect[F].base_name() == "StringSpan":
        comptime assert conforms_to(
            F, Boolable
        ), "StringSpan field must conform to Boolable for emptiness checks."
        return not Bool(value)
    elif conforms_to(F, Sized):
        return len(value) == 0
    else:
        comptime assert False, String(
            t"SkipIfEmpty()/Default[...] requires String, StringSpan, Sized, or"
            t" Optional of those, got '{reflect[F].name()}'."
        )


@inline(.always)
def _is_value_empty[F: AnyType](value: F) -> Bool:
    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 0:
            return True
        # SAFETY: Discriminant is non-zero (`1`), so `Optional.some` is active.
        ref payload = value._unsafe_get_enum_payload[1]()
        return _is_direct_value_empty(payload[0])
    else:
        return _is_direct_value_empty(value)


@inline(.always)
def _should_emit_default[F: AnyType](value: F) -> Bool:
    """True when `value` is `None`, or (for emptiable types) empty."""
    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        if value._get_enum_discriminant() == 0:
            return True
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        comptime if _is_direct_emptiable[InnerTypes[0]]():
            # SAFETY: Discriminant is non-zero (`1`), so `Optional.some` is active.
            ref payload = value._unsafe_get_enum_payload[1]()
            return _is_direct_value_empty(payload[0])
        else:
            return False
    else:
        return _is_direct_value_empty(value)


@inline(.always)
def _write_enum_like_attr[F: EnumLike](value: F, mut writer: Some[Writer]):
    """Write an `EnumLike` value inside an HTML attribute (wire/case name or escaped payload).
    """
    comptime types = TypeList[Trait=AnyType, F._enum_case_types]()
    var disc = value._get_enum_discriminant()
    comptime for i in range(types.length):
        if disc == i:
            comptime if types[i] == Tuple[]:
                writer.write_string(enum_wire_name_by_idx[F, i]())
            else:
                # SAFETY: `disc == i`, so case `i`'s payload is active.
                ref payload = value._unsafe_get_enum_payload[i]()
                comptime assert conforms_to(types[i], __TupleLike)
                comptime Elts = TypeList[
                    Trait=AnyType,
                    downcast[types[i], __TupleLike].__element_types,
                ]()
                comptime assert types[i] == Tuple[*Elts]
                comptime for j in range(Elts.length):
                    comptime if j > 0:
                        writer.write_string(StaticString(" "))
                    _write_attr_inner_escaped(payload[j], writer)
            return


@inline(.always)
def _write_attr_inner_escaped[F: AnyType](value: F, mut writer: Some[Writer]):
    comptime if (F == LinkTarget or F == EncType) and conforms_to(F, Writable):
        var esc = EscapingWriter(writer)
        value.write_to(esc)
    elif conforms_to(F, EnumLike) and not _is_optional[F]():
        _write_enum_like_attr(value, writer)
    elif conforms_to(F, Writable):
        var esc = EscapingWriter(writer)
        value.write_to(esc)
    else:
        comptime assert False, String(
            t"Bound HTML attribute field type '{reflect[F].name()}' must"
            t" conform to Writable, EnumLike, or Optional[...]."
        )


@inline(.always)
def _write_attr_binding[
    F: AnyType
](prefix: StaticString, value: F, mut writer: Some[Writer]):
    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 1:
            # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
            ref payload = value._unsafe_get_enum_payload[1]()
            writer.write_string(prefix)
            _write_attr_inner_escaped(payload[0], writer)
            writer.write_string(StaticString('"'))
    else:
        writer.write_string(prefix)
        _write_attr_inner_escaped(value, writer)
        writer.write_string(StaticString('"'))


@inline(.always)
def _write_raw_field_value[F: AnyType](value: F, mut writer: Some[Writer]):
    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 1:
            # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
            ref payload = value._unsafe_get_enum_payload[1]()
            _write_raw_field_value(payload[0], writer)
    elif conforms_to(F, Render):
        value.render_to(writer)
    elif conforms_to(F, Writable):
        value.write_to(writer)
    else:
        comptime assert False, String(
            t"Raw() field of type '{reflect[F].name()}' must conform to Render"
            t" or Writable."
        )


def _type_emits_li[Item: AnyType]() -> Bool:
    """True when `Item` is an annotated struct whose effective tag is `<li>`."""
    comptime if reflect[Item].is_struct() and not conforms_to(Item, EnumLike):
        comptime if struct_has_html_annotations[Item]():
            return struct_effective_tag[Item]() == .li
        else:
            return False
    else:
        return False


struct _ReflectDictVisitor[W: Writer, origin: MutOrigin](_DictVisitor):
    """Zero-copy dictionary visitor rendering `<dt>key</dt><dd>value</dd>` entries.
    """

    var _writer: MutPointer[Self.W, Self.origin]

    @inline(.always)
    def __init__(out self, ref[Self.origin] writer: Self.W):
        self._writer = Pointer(to=writer)

    @inline(.always)
    def visit_entry[K: AnyType, V: AnyType](mut self, key: K, value: V):
        self._writer[].write_string(StaticString("<dt>"))
        _render_any_reflect_value(key, self._writer[])
        self._writer[].write_string(StaticString("</dt><dd>"))
        _render_any_reflect_value(value, self._writer[])
        self._writer[].write_string(StaticString("</dd>"))


@inline(.always)
def _render_enum_like_value[F: EnumLike](value: F, mut writer: Some[Writer]):
    """Render any `__enum` (clean wire/case name) or `__union` (active case payload).
    """
    comptime if (F == LinkTarget or F == EncType) and conforms_to(F, Writable):
        var esc = EscapingWriter(writer)
        value.write_to(esc)
        return

    comptime types = TypeList[Trait=AnyType, F._enum_case_types]()
    var disc = value._get_enum_discriminant()
    comptime for i in range(types.length):
        if disc == i:
            comptime if types[i] == Tuple[]:
                writer.write_string(enum_wire_name_by_idx[F, i]())
            else:
                # SAFETY: `disc == i`, so case `i`'s payload is active.
                ref payload = value._unsafe_get_enum_payload[i]()
                comptime assert conforms_to(types[i], __TupleLike)
                comptime Elts = TypeList[
                    Trait=AnyType,
                    downcast[types[i], __TupleLike].__element_types,
                ]()
                comptime assert types[i] == Tuple[*Elts]
                comptime for j in range(Elts.length):
                    comptime if j > 0:
                        writer.write_string(StaticString(" "))
                    _render_any_reflect_value(payload[j], writer)
            return


@inline(.always)
def _render_any_reflect_value[
    F: AnyType,
    *,
    inside_list_tag: Bool = False,
    inside_dl_tag: Bool = False,
    bare_items: Bool = False,
](value: F, mut writer: Some[Writer]):
    comptime if conforms_to(F, Render):
        value.render_to(writer)
    elif _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 1:
            # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
            ref payload = value._unsafe_get_enum_payload[1]()
            _render_any_reflect_value[
                inside_list_tag=inside_list_tag,
                inside_dl_tag=inside_dl_tag,
                bare_items=bare_items,
            ](payload[0], writer)
    elif conforms_to(F, _DictVisit):
        comptime wrap_dl = not inside_dl_tag and not bare_items
        comptime if wrap_dl:
            writer.write_string(StaticString("<dl>"))
        var vis = _ReflectDictVisitor(writer)
        value._visit_entries(vis)
        comptime if wrap_dl:
            writer.write_string(StaticString("</dl>"))
    elif conforms_to(F, _RefVisit) and conforms_to(F, Iterable):
        comptime Elem = downcast[F, Iterable].IteratorType[
            ImmStaticOrigin
        ].Element
        comptime wrap_ul = not inside_list_tag and not bare_items
        comptime emit_li = (not bare_items) and not _type_emits_li[Elem]()
        comptime if wrap_ul:
            writer.write_string(StaticString("<ul>"))

        def _on_item(item: Elem) {mut writer}:
            comptime if emit_li:
                writer.write_string(StaticString("<li>"))
            _render_any_reflect_value(item, writer)
            comptime if emit_li:
                writer.write_string(StaticString("</li>"))

        value._visit_items[Elem](_on_item)
        comptime if wrap_ul:
            writer.write_string(StaticString("</ul>"))
    elif (
        conforms_to(F, Iterable)
        and reflect[F].base_name() != "String"
        and reflect[F].base_name() != "StringSpan"
    ):
        comptime Elem = downcast[F, Iterable].IteratorType[
            origin_of(value)
        ].Element
        comptime assert conforms_to(
            Elem, Deinitable
        ), "Iterable field element type must conform to Deinitable."
        comptime wrap_ul = not inside_list_tag and not bare_items
        comptime emit_li = (not bare_items) and not _type_emits_li[Elem]()
        comptime if wrap_ul:
            writer.write_string(StaticString("<ul>"))
        for item in value:
            comptime if emit_li:
                writer.write_string(StaticString("<li>"))
            _render_any_reflect_value(item, writer)
            comptime if emit_li:
                writer.write_string(StaticString("</li>"))
        comptime if wrap_ul:
            writer.write_string(StaticString("</ul>"))
    elif conforms_to(F, EnumLike):
        _render_enum_like_value(value, writer)
    elif struct_has_html_annotations[F]():
        _reflect_render_struct(value, writer)
    elif conforms_to(F, Writable):
        var esc = EscapingWriter(writer)
        value.write_to(esc)
    elif reflect[F].is_struct():
        _reflect_render_struct(value, writer)
    else:
        comptime assert False, String(
            t"Field type '{reflect[F].name()}' cannot be rendered to HTML."
        )


@inline(.always)
def _format_field_value_unwrapped[
    ParentT: AnyType, idx: Int, F: AnyType
](value: F, mut writer: Some[Writer]):
    """Unwrap `Optional` via `EnumLike` before invoking a `Fmt[FieldFormatter]` hook.
    """
    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        if value._get_enum_discriminant() == 1:
            # SAFETY: Discriminant `1` selects `Optional.some`'s payload tuple.
            ref payload = value._unsafe_get_enum_payload[1]()
            _format_field_value_unwrapped[ParentT, idx](payload[0], writer)
    else:
        field_format_value[ParentT, idx](value, writer)


@inline(.always)
def _render_field_body_value[
    ParentT: AnyType,
    idx: Int,
    F: AnyType,
    *,
    inside_list_tag: Bool = False,
    inside_dl_tag: Bool = False,
    bare_items: Bool = False,
](value: F, mut writer: Some[Writer]):
    comptime if case .some(def_html) = field_default_escaped[ParentT, idx]():
        if _should_emit_default(value):
            comptime if field_is_raw[ParentT, idx]():
                comptime if case .some(def_raw) = field_default[ParentT, idx]():
                    writer.write_string(def_raw)
            else:
                writer.write_string(def_html)
            return

    comptime if field_has_fmt[ParentT, idx]():
        _format_field_value_unwrapped[ParentT, idx](value, writer)
    elif field_is_raw[ParentT, idx]():
        _write_raw_field_value(value, writer)
    else:
        _render_any_reflect_value[
            inside_list_tag=inside_list_tag,
            inside_dl_tag=inside_dl_tag,
            bare_items=bare_items,
        ](value, writer)


@inline(.always)
def _emit_void_field[
    T: AnyType, idx: Int, vtag: VoidTag, F: AnyType
](fld: F, mut writer: Some[Writer]):
    comptime vprefix = get_static_string[_field_void_prefix[T, idx, vtag]()]()
    comptime fl_opt = field_flag[T, idx]()

    comptime if case .some(fl) = fl_opt:
        comptime assert conforms_to(F, Boolable), String(
            t"Flag[...] on field '{reflect[T].field_names()[idx]}' requires"
            t" Boolable, got '{reflect[F].name()}'."
        )
        writer.write_string(vprefix)
        if Bool(fld):
            writer.write_string(BoolAttr.static_html[fl]())
        writer.write_string(StaticString(">"))
    else:
        comptime if case .some(def_html) = field_default_escaped[T, idx]():
            if _should_emit_default(fld):
                writer.write_string(vprefix)
                comptime if case .some(a) = field_attr[T, idx]():
                    writer.write_string(ValueAttr.attr_prefix[a]())
                elif case .some(suf) = field_data_suffix[T, idx]():
                    writer.write_string(
                        get_static_string[" data-", suf, '="']()
                    )
                elif case .some(suf) = field_hx_suffix[T, idx]():
                    writer.write_string(get_static_string[" hx-", suf, '="']())
                writer.write_string(def_html)
                writer.write_string(StaticString('">'))
                return
        comptime if _is_optional[F]():
            comptime assert conforms_to(F, EnumLike)
            if fld._get_enum_discriminant() == 1:
                writer.write_string(vprefix)
                _emit_bound_value_attr[T, idx](fld, writer)
                writer.write_string(StaticString(">"))
        else:
            writer.write_string(vprefix)
            _emit_bound_value_attr[T, idx](fld, writer)
            writer.write_string(StaticString(">"))


@inline(.always)
def _emit_bound_value_attr[
    T: AnyType, idx: Int, F: AnyType
](fld: F, mut writer: Some[Writer]):
    """Emit a bound `Attr`, `DataAttr`, or `HxAttr` (respecting `Fmt[...]`)."""
    comptime if case .some(a) = field_attr[T, idx]():
        _emit_prefixed_attr[T, idx](ValueAttr.attr_prefix[a](), fld, writer)
    elif case .some(suf) = field_data_suffix[T, idx]():
        _emit_prefixed_attr[T, idx](
            get_static_string[" data-", suf, '="'](), fld, writer
        )
    elif case .some(suf) = field_hx_suffix[T, idx]():
        _emit_prefixed_attr[T, idx](
            get_static_string[" hx-", suf, '="'](), fld, writer
        )


@inline(.always)
def _emit_prefixed_attr[
    T: AnyType, idx: Int, F: AnyType
](prefix: StaticString, fld: F, mut writer: Some[Writer]):
    comptime if field_has_fmt[T, idx]():
        comptime if _is_optional[F]():
            comptime assert conforms_to(F, EnumLike)
            comptime SomeTuple = TypeList[
                Trait=AnyType, downcast[F, EnumLike]._enum_case_types
            ]()[1]
            comptime assert conforms_to(SomeTuple, __TupleLike)
            comptime InnerTypes = TypeList[
                Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
            ]()
            comptime assert (
                SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
            )
            if fld._get_enum_discriminant() == 1:
                # SAFETY: Discriminant `1` selects `Optional.some`'s payload.
                ref payload = fld._unsafe_get_enum_payload[1]()
                writer.write_string(prefix)
                var esc = EscapingWriter(writer)
                _format_field_value_unwrapped[T, idx](payload[0], esc)
                writer.write_string(StaticString('"'))
        else:
            writer.write_string(prefix)
            var esc = EscapingWriter(writer)
            _format_field_value_unwrapped[T, idx](fld, esc)
            writer.write_string(StaticString('"'))
    else:
        _write_attr_binding(prefix, fld, writer)


@inline(.always)
def _emit_one_parent_attr[
    T: AnyType, idx: Int, F: AnyType
](fld: F, mut writer: Some[Writer]):
    comptime if field_skip_if_none[T, idx]():
        comptime assert conforms_to(F, EnumLike) and _is_optional[F]()
        if fld._get_enum_discriminant() == 0:
            return
    comptime if field_skip_if_empty[T, idx]():
        if _is_value_empty(fld):
            return

    comptime if case .some(fl) = field_flag[T, idx]():
        comptime assert conforms_to(F, Boolable), String(
            t"Flag[...] on field '{reflect[T].field_names()[idx]}' requires"
            t" Boolable, got '{reflect[F].name()}'."
        )
        if Bool(fld):
            writer.write_string(BoolAttr.static_html[fl]())
    else:
        _emit_bound_value_attr[T, idx](fld, writer)


@inline(.always)
def _emit_dynamic_class_value[
    T: AnyType, idx: Int, F: AnyType
](fld: F, mut has_class: Bool, mut writer: Some[Writer]):
    """Append a dynamic `Attr[.class_]()` value into an open `class="..."` attribute.
    """
    comptime if field_skip_if_none[T, idx]():
        comptime assert conforms_to(F, EnumLike) and _is_optional[F]()
        if fld._get_enum_discriminant() == 0:
            return
    comptime if field_skip_if_empty[T, idx]():
        if _is_value_empty(fld):
            return

    comptime if _is_optional[F]():
        comptime assert conforms_to(F, EnumLike)
        if fld._get_enum_discriminant() == 0:
            return
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[F, EnumLike]._enum_case_types
        ]()[1]
        comptime assert conforms_to(SomeTuple, __TupleLike)
        comptime InnerTypes = TypeList[
            Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
        ]()
        comptime assert (
            SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
        )
        # SAFETY: Discriminant is non-zero (`1`), so `Optional.some` is active.
        ref inner = fld._unsafe_get_enum_payload[1]()[0]
        comptime if _is_direct_emptiable[InnerTypes[0]]():
            if _is_direct_value_empty(inner):
                return
        if has_class:
            writer.write_string(StaticString(" "))
        else:
            writer.write_string(StaticString(' class="'))
            has_class = True
        comptime if field_has_fmt[T, idx]():
            var esc = EscapingWriter(writer)
            _format_field_value_unwrapped[T, idx](inner, esc)
        else:
            _write_attr_inner_escaped(inner, writer)
    else:
        comptime if _is_direct_emptiable[F]():
            if _is_direct_value_empty(fld):
                return
        if has_class:
            writer.write_string(StaticString(" "))
        else:
            writer.write_string(StaticString(' class="'))
            has_class = True
        comptime if field_has_fmt[T, idx]():
            var esc = EscapingWriter(writer)
            _format_field_value_unwrapped[T, idx](fld, esc)
        else:
            _write_attr_inner_escaped(fld, writer)


def _emit_dynamic_class_fields[
    T: AnyType
](this: T, mut has_class: Bool, mut writer: Some[Writer]):
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if field_is_flattened[T, i]():
            _emit_dynamic_class_fields(
                reflect[T].field_ref[i](this), has_class, writer
            )
        elif field_is_dynamic_class_attr[T, i]():
            _emit_dynamic_class_value[T, i](
                reflect[T].field_ref[i](this), has_class, writer
            )


def _emit_hoisted_parent_attrs[
    T: AnyType, skip_dynamic_class: Bool = False
](this: T, mut writer: Some[Writer]):
    """Emit all hoisted parent-tag attrs from `T` and any `Flatten()` child structs.
    """
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if field_is_flattened[T, i]():
            ref sub = reflect[T].field_ref[i](this)
            validate_struct_html_annotations[types[i]]()
            comptime sub_static = struct_static_attrs_html[types[i]]()
            comptime if sub_static.byte_length() > 0:
                writer.write_string(sub_static)
            _emit_hoisted_parent_attrs[
                types[i], skip_dynamic_class=skip_dynamic_class
            ](sub, writer)
        elif field_is_parent_attr[T, i]():
            comptime if not (
                skip_dynamic_class and field_is_dynamic_class_attr[T, i]()
            ):
                _emit_one_parent_attr[T, i](
                    reflect[T].field_ref[i](this), writer
                )


def _emit_merged_class_and_hoisted[
    T: AnyType
](this: T, mut writer: Some[Writer]):
    """Emit merged static `Cls[...]` + dynamic `Attr[.class_]()` plus all other hoisted attrs.
    """
    comptime static_cls = _collect_static_classes[T]()
    comptime has_dyn_cls = _has_dynamic_class_field[T]()

    comptime if has_dyn_cls and static_cls.byte_length() > 0:
        comptime cls_prefix = get_static_string[' class="', static_cls]()
        writer.write_string(cls_prefix)
        var has_class = True
        _emit_dynamic_class_fields(this, has_class, writer)
        writer.write_string(StaticString('"'))
        _emit_hoisted_parent_attrs[T, skip_dynamic_class=True](this, writer)
    else:
        _emit_hoisted_parent_attrs[T, skip_dynamic_class=False](this, writer)


@inline(.always)
def _emit_tag_field[
    T: AnyType, idx: Int, ftag: ContainerTag, F: AnyType
](fld: F, mut writer: Some[Writer]):
    comptime open_s = get_static_string[_field_open_tag[T, idx, ftag]()]()
    comptime close_s = ContainerTag.close_tag[ftag]()
    writer.write_string(open_s)
    comptime if ftag.is_raw_text():
        comptime if case .some(def_raw) = field_default[T, idx]():
            if _should_emit_default(fld):
                comptime escaped_def = get_static_string[
                    comptime_escape_raw_text[ftag](def_raw)
                ]()
                writer.write_string(escaped_def)
                writer.write_string(close_s)
                return
        comptime if field_has_fmt[T, idx]():
            var raw_w = RawTextWriter[ftag](writer)
            _format_field_value_unwrapped[T, idx](fld, raw_w)
            raw_w.flush()
        else:
            write_raw_text_value[ftag](fld, writer)
    else:
        comptime is_list = ftag == .ul or ftag == .ol
        comptime is_dl = ftag == .dl
        comptime bare = field_is_bare_items[T, idx]()
        _render_field_body_value[
            T,
            idx,
            inside_list_tag=is_list,
            inside_dl_tag=is_dl,
            bare_items=bare,
        ](fld, writer)
    writer.write_string(close_s)


def _reflect_render_body_fields[
    T: AnyType, layout: StructLayout
](this: T, mut writer: Some[Writer]):
    comptime names = reflect[T].field_names()
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()

    comptime for i in range(count):
        comptime if not field_is_skipped[T, i]() and not field_is_parent_attr[
            T, i
        ]():
            comptime F = types[i]
            ref fld = reflect[T].field_ref[i](this)

            comptime if field_is_flattened[T, i]():
                validate_struct_html_annotations[F]()
                _reflect_render_body_fields[F, layout](fld, writer)
            else:
                var should_skip = False
                comptime if field_skip_if_none[T, i]():
                    comptime assert (
                        conforms_to(F, EnumLike) and _is_optional[F]()
                    ), String(
                        t"SkipIfNone() on field '{names[i]}' requires Optional,"
                        t" got '{reflect[F].name()}'."
                    )
                    if fld._get_enum_discriminant() == 0:
                        should_skip = True
                comptime if field_skip_if_empty[T, i]():
                    if not should_skip and _is_value_empty(fld):
                        should_skip = True

                if not should_skip:
                    comptime v_opt = field_void[T, i]()
                    comptime t_opt = field_tag[T, i]()
                    comptime bare = field_is_bare_items[T, i]()

                    comptime if field_is_text[T, i]():
                        _render_field_body_value[T, i, bare_items=bare](
                            fld, writer
                        )
                    elif case .some(vtag) = v_opt:
                        comptime if layout == .table_row:
                            writer.write_string(StaticString("<td>"))
                            _emit_void_field[T, i, vtag](fld, writer)
                            writer.write_string(StaticString("</td>"))
                        else:
                            _emit_void_field[T, i, vtag](fld, writer)
                    elif case .some(ftag) = t_opt:
                        comptime if layout == .table_row:
                            writer.write_string(StaticString("<td>"))
                            _emit_tag_field[T, i, ftag](fld, writer)
                            writer.write_string(StaticString("</td>"))
                        else:
                            _emit_tag_field[T, i, ftag](fld, writer)
                    else:
                        comptime open_s = get_static_string[
                            _field_layout_open_tag[T, i, layout]()
                        ]()
                        writer.write_string(open_s)
                        _render_field_body_value[T, i, bare_items=bare](
                            fld, writer
                        )
                        comptime match layout:
                            case .definition_list:
                                writer.write_string(StaticString("</dd>"))
                            case .table_row:
                                writer.write_string(StaticString("</td>"))
                            case .list_items:
                                writer.write_string(StaticString("</li>"))
                            case .semantic:
                                writer.write_string(StaticString("</div>"))


def _reflect_emit_tr_open[T: AnyType](row: T, mut writer: Some[Writer]):
    """Emit opening `<tr ...>` tag for a `table_of` row (hoisting row attrs & classes).
    """
    comptime has_dyn_cls = _has_dynamic_class_field[T]()
    comptime open_prefix = get_static_string[
        _tr_open_prefix[T, not has_dyn_cls]()
    ]()
    writer.write_string(open_prefix)
    _emit_merged_class_and_hoisted(row, writer)
    writer.write_string(StaticString(">"))


def _reflect_render_table_cells[T: AnyType](row: T, mut writer: Some[Writer]):
    """Render all `<td>` cells for a `table_of` row (recursing into `Flatten()`).

    Preserves column alignment even when `SkipIfNone`/`SkipIfEmpty` triggers by
    emitting an empty `<td></td>`, while still rendering `Void`, `Tag`, `Cls`,
    `Id`, `StaticAttr`, `Default`, and `Fmt` inside each cell.
    """
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()

    comptime for i in range(count):
        comptime if not field_is_skipped[T, i]() and not field_is_parent_attr[
            T, i
        ]():
            comptime F = types[i]
            ref fld = reflect[T].field_ref[i](row)

            comptime if field_is_flattened[T, i]():
                validate_struct_html_annotations[F]()
                _reflect_render_table_cells[F](fld, writer)
            else:
                var should_skip = False
                comptime if field_skip_if_none[T, i]():
                    comptime assert (
                        conforms_to(F, EnumLike) and _is_optional[F]()
                    )
                    if fld._get_enum_discriminant() == 0:
                        should_skip = True
                comptime if field_skip_if_empty[T, i]():
                    if not should_skip and _is_value_empty(fld):
                        should_skip = True

                comptime v_opt = field_void[T, i]()
                comptime t_opt = field_tag[T, i]()
                comptime bare = field_is_bare_items[T, i]()

                comptime if case .some(vtag) = v_opt:
                    writer.write_string(StaticString("<td>"))
                    if not should_skip:
                        _emit_void_field[T, i, vtag](fld, writer)
                    writer.write_string(StaticString("</td>"))
                elif case .some(ftag) = t_opt:
                    writer.write_string(StaticString("<td>"))
                    if not should_skip:
                        _emit_tag_field[T, i, ftag](fld, writer)
                    writer.write_string(StaticString("</td>"))
                elif field_is_text[T, i]():
                    writer.write_string(StaticString("<td>"))
                    if not should_skip:
                        _render_field_body_value[T, i, bare_items=bare](
                            fld, writer
                        )
                    writer.write_string(StaticString("</td>"))
                else:
                    comptime td_open = get_static_string[
                        _field_layout_open_tag[T, i, .table_row]()
                    ]()
                    writer.write_string(td_open)
                    if not should_skip:
                        _render_field_body_value[T, i, bare_items=bare](
                            fld, writer
                        )
                    writer.write_string(StaticString("</td>"))


def _reflect_render_struct[T: AnyType](this: T, mut writer: Some[Writer]):
    """Compile-time reflection & `@__annotation` struct-to-HTML renderer."""
    comptime if conforms_to(T, EnumLike):
        _render_enum_like_value(this, writer)
        return
    else:
        validate_struct_html_annotations[T]()

        comptime has_dyn_cls = _has_dynamic_class_field[T]()
        comptime open_prefix = get_static_string[
            _struct_open_prefix[T, not has_dyn_cls]()
        ]()
        comptime close_tag = ContainerTag.close_tag[struct_effective_tag[T]()]()

        writer.write_string(open_prefix)

        # Phase 1: emit merged classes & hoist bound attribute fields (including Flatten)
        _emit_merged_class_and_hoisted(this, writer)

        writer.write_string(StaticString(">"))

        # Phase 2: render body fields (inheriting struct layout through Flatten)
        _reflect_render_body_fields[T, struct_layout[T]()](this, writer)

        writer.write_string(close_tag)


# ===-----------------------------------------------------------------------===#
# Algebraic sum-type and tuple composition nodes (zero heap allocations)
# ===-----------------------------------------------------------------------===#


__union Either[A: Movable & Deinitable, B: Movable & Deinitable](
    Copyable where conforms_to(A, Copyable) and conforms_to(B, Copyable),
    Render,
):
    """Stack-allocated tagged union of two heterogeneously typed HTML branches.
    """

    comptime static_size_hint = _either_size_hint[Self.A, Self.B]()

    case left(Self.A)
    case right(Self.B)

    def render_to(self, mut writer: Some[Writer]):
        comptime assert is_html_value_renderable[Self.A](), String(
            t"Either left branch '{reflect[Self.A].name()}' is not renderable."
        )
        comptime assert is_html_value_renderable[Self.B](), String(
            t"Either right branch '{reflect[Self.B].name()}' is not renderable."
        )
        match self:
            case .left(a):
                write_html_value(a, writer)
            case .right(b):
                write_html_value(b, writer)


def _either_size_hint[A: AnyType, B: AnyType]() -> Int:
    var ha = 0
    var hb = 0
    comptime if conforms_to(A, Render):
        ha = downcast[A, Render].static_size_hint
    comptime if conforms_to(B, Render):
        hb = downcast[B, Render].static_size_hint
    return max(ha, hb)


def _fragment_size_hint[*Ts: AnyType]() -> Int:
    var total = 0
    comptime for i in range(Ts.length):
        comptime if conforms_to(Ts[i], Render):
            total += downcast[Ts[i], Render].static_size_hint
    return total


struct Fragment[*Ts: AnyType](
    Copyable where Ts.all_conforms_to[Copyable](),
    Deinitable where Ts.all_conforms_to[Deinitable](),
    Movable where Ts.all_conforms_to[Movable](),
    Render,
):
    """Zero-allocation heterogeneous tuple of child HTML nodes unrolled at comptime.
    """

    comptime static_size_hint = _fragment_size_hint[*Self.Ts]()

    var nodes: Tuple[*Self.Ts]

    def __init__(
        out self, var *nodes: *Self.Ts
    ) where Self.Ts.all_conforms_to[Movable]():
        comptime for i in range(Self.Ts.length):
            comptime assert is_html_value_renderable[Self.Ts[i]](), String(
                t"Fragment child {i} of type '{reflect[Self.Ts[i]].name()}' is"
                t" not renderable as HTML (must conform to Render or Writable)."
            )
        self.nodes = Tuple[*Self.Ts](*nodes^)

    def __init__(
        out self, var nodes: Tuple[*Self.Ts]
    ) where Self.Ts.all_conforms_to[Movable]():
        comptime for i in range(Self.Ts.length):
            comptime assert is_html_value_renderable[Self.Ts[i]](), String(
                t"Fragment child {i} of type '{reflect[Self.Ts[i]].name()}' is"
                t" not renderable as HTML (must conform to Render or Writable)."
            )
        self.nodes = nodes^

    def render_to(self, mut writer: Some[Writer]):
        comptime for i in range(Self.Ts.length):
            write_html_value(self.nodes[i], writer)


def fragment[
    *Ts: AnyType
](var *nodes: *Ts) -> Fragment[*Ts] where Ts.all_conforms_to[Movable]():
    """Group heterogeneous HTML nodes without emitting a wrapper element."""
    return Fragment[*Ts](*nodes^)


struct DoctypeNode[kind: Doctype = .html5](Render, TrivialRegisterPassable):
    """Compile-time `<!DOCTYPE html>` node baked directly into `.rodata`."""

    comptime static_size_hint = Doctype.wire_bytes[Self.kind]().byte_length()

    def __init__(out self):
        pass

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        writer.write_string(Doctype.wire_bytes[Self.kind]())


def doctype[kind: Doctype = .html5]() -> DoctypeNode[kind]:
    """Emit a compile-time `<!DOCTYPE ...>` declaration."""
    return DoctypeNode[kind]()


struct Borrow[T: AnyType, origin: ImmOrigin](
    Render,
    TrivialRegisterPassable,
    Writable where conforms_to(T, Writable),
):
    """Zero-copy non-owning handle borrowing any `Render`, `Optional`, or `Writable` value.
    """

    comptime static_size_hint = _size_hint[Self.T]()

    var _ptr: ImmPointer[Self.T, Self.origin]

    @inline(.always)
    def __init__(out self, ref[Self.origin] value: Self.T):
        comptime assert is_html_value_renderable[Self.T](), (
            t"Cannot borrow '{reflect[Self.T].name()}' as HTML: must conform to"
            t" `Render`, `Optional[Renderable]`, or `Writable`."
        )
        self._ptr = Pointer(to=value)

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        write_html_value(self._ptr[], writer)

    @inline(.always)
    def write_to(
        self, mut writer: Some[Writer]
    ) where conforms_to(Self.T, Writable):
        self._ptr[].write_to(writer)


def borrow[
    T: AnyType, origin: ImmOrigin
](ref[origin] value: T) -> Borrow[T, origin]:
    """Borrow any `Render`, `Optional`, or `Writable` value into a DOM tree with zero copies.
    """
    return Borrow[T, origin](value)


struct EmptyNode(Render, TrivialRegisterPassable):
    """Zero-size, zero-output HTML node (useful as a no-op branch in `Either`).
    """

    comptime static_size_hint = 0

    def __init__(out self):
        pass

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        pass


def empty() -> EmptyNode:
    """Return an empty HTML node that emits nothing."""
    return EmptyNode()


struct CommentNode[text: StaticString](Render, TrivialRegisterPassable):
    """Compile-time validated HTML comment (`<!--text-->`) baked into `.rodata`.
    """

    comptime _wire = get_static_string["<!--", Self.text, "-->"]()
    comptime static_size_hint = Self._wire.byte_length()

    def __init__(out self):
        comptime assert is_valid_html_comment(Self.text), String(
            t"Invalid HTML comment '{Self.text}': must not contain '--', NUL,"
            t" start with '>' or '->', or end with '-'."
        )

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        writer.write_string(Self._wire)


def comment[text: StaticString]() -> CommentNode[text]:
    """Emit a compile-time validated HTML comment (`<!--text-->`) from `.rodata`.
    """
    comptime assert is_valid_html_comment(text), String(
        t"Invalid HTML comment '{text}': must not contain '--', NUL, start"
        t" with '>' or '->', or end with '-'."
    )
    return CommentNode[text]()
