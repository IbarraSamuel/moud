"""Core rendering trait (`Render`), pre-escaped HTML wrappers, sum types, and reflection defaults."""

from std.builtin.enum_like import EnumLike
from std.builtin.rebind import downcast
from std.builtin.tuple import __TupleLike
from std.builtin.variadics import TypeList
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..struct_html.annotations import (
    field_attr,
    field_classes,
    field_data_suffix,
    field_flag,
    field_id,
    field_is_flattened,
    field_is_parent_attr,
    field_is_raw,
    field_is_skipped,
    field_skip_if_empty,
    field_skip_if_none,
    field_tag,
    field_void,
    struct_classes,
    struct_effective_tag,
    struct_id,
    struct_layout,
    validate_struct_html_annotations,
)
from ..vocab.attrs import BoolAttr, ValueAttr
from ..vocab.tags import ContainerTag, Doctype, VoidTag
from .escape import EscapingWriter, comptime_escape_html


# ===-----------------------------------------------------------------------===#
# Render trait (with default compile-time reflection implementation)
# ===-----------------------------------------------------------------------===#


trait Render:
    """A type that renders pre-escaped HTML directly into any `Writer`.

    Simple or `@__annotation`-decorated structs can conform to `Render` without
    writing `render_to` — the default implementation uses `reflect[Self]` to
    emit `.rodata`-folded HTML at compile time.

    Note: Mutually or self-recursive structs (e.g. `Node` containing `List[Node]`)
    must implement `render_to` explicitly to avoid infinite monomorphization.
    """

    comptime static_size_hint: Int = 0
    """Compile-time byte-length hint for pre-sizing output buffers."""

    def render_to(self, mut writer: Some[Writer]):
        """Write HTML directly into `writer` without double-escaping."""
        _reflect_render_struct(self, writer)


# ===-----------------------------------------------------------------------===#
# PreEscaped & Markup
# ===-----------------------------------------------------------------------===#


struct PreEscaped[origin: ImmOrigin](
    ImplicitlyCopyable, Render, TrivialRegisterPassable, Writable
):
    """Non-owning view of pre-escaped raw HTML (equivalent to Maud's `PreEscaped<&str>`).
    """

    var raw: StringSpan[Self.origin]

    @inline(.always)
    def __init__(out self, raw: StringSpan[Self.origin]):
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


struct Markup(Copyable, Equatable, Movable, Render, Writable):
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
    elif conforms_to(T, Writable):
        var esc = EscapingWriter(Pointer(to=writer))
        value.write_to(esc)
    else:
        comptime assert False, String(
            t"Type '{reflect[T].name()}' cannot be rendered as HTML: conform to"
            t" `Render` or `Writable`."
        )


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


def _struct_open_prefix[T: AnyType]() -> String:
    comptime tag = struct_effective_tag[T]()
    var out = String("<", ContainerTag.wire_name[tag]())
    comptime if case .Some(id_val) = struct_id[T]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime cls_val = struct_classes[T]()
    comptime if cls_val.byte_length() > 0:
        out += ' class="'
        out += cls_val
        out += '"'
    return out^


def _field_open_tag[T: AnyType, idx: Int, tag: ContainerTag]() -> String:
    var out = String("<", ContainerTag.wire_name[tag]())
    comptime if case .Some(id_val) = field_id[T, idx]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime cls_val = field_classes[T, idx]()
    comptime if cls_val.byte_length() > 0:
        out += ' class="'
        out += cls_val
        out += '"'
    out += ">"
    return out^


def _field_void_prefix[T: AnyType, idx: Int, vtag: VoidTag]() -> String:
    var out = String("<", VoidTag.wire_name[vtag]())
    comptime if case .Some(id_val) = field_id[T, idx]():
        out += ' id="'
        out += comptime_escape_html(id_val)
        out += '"'
    comptime cls_val = field_classes[T, idx]()
    comptime if cls_val.byte_length() > 0:
        out += ' class="'
        out += cls_val
        out += '"'
    return out^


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
        comptime assert conforms_to(InnerTypes[0], Writable), String(
            t"Optional attribute field inner type"
            t" '{reflect[InnerTypes[0]].name()}' must conform to Writable."
        )
        if value._get_enum_discriminant() == 1:
            ref payload = value._unsafe_get_enum_payload[1]()
            writer.write_string(prefix)
            var esc = EscapingWriter(Pointer(to=writer))
            payload[0].write_to(esc)
            writer.write_string(StaticString('"'))
    elif conforms_to(F, Writable):
        writer.write_string(prefix)
        var esc = EscapingWriter(Pointer(to=writer))
        value.write_to(esc)
        writer.write_string(StaticString('"'))
    else:
        comptime assert False, String(
            t"Bound HTML attribute field type '{reflect[F].name()}' must"
            t" conform to Writable or Optional[Writable]."
        )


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


@inline(.always)
def _render_any_reflect_value[
    F: AnyType, *, inside_list_tag: Bool = False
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
            ref payload = value._unsafe_get_enum_payload[1]()
            _render_any_reflect_value[inside_list_tag=inside_list_tag](
                payload[0], writer
            )
    elif (
        conforms_to(F, Iterable)
        and reflect[F].base_name() != "String"
        and reflect[F].base_name() != "StringSpan"
    ):
        comptime assert conforms_to(
            downcast[F, Iterable].IteratorType[origin_of(value)].Element,
            Deinitable,
        ), "Iterable field element type must conform to Deinitable."
        comptime if not inside_list_tag:
            writer.write_string(StaticString("<ul>"))
        for item in value:
            writer.write_string(StaticString("<li>"))
            _render_any_reflect_value(item, writer)
            writer.write_string(StaticString("</li>"))
        comptime if not inside_list_tag:
            writer.write_string(StaticString("</ul>"))
    elif conforms_to(F, Writable):
        var esc = EscapingWriter(Pointer(to=writer))
        value.write_to(esc)
    elif reflect[F].is_struct():
        _reflect_render_struct(value, writer)
    else:
        comptime assert False, String(
            t"Field type '{reflect[F].name()}' cannot be rendered to HTML."
        )


@inline(.always)
def _render_field_body_value[
    ParentT: AnyType, idx: Int, F: AnyType, *, inside_list_tag: Bool = False
](value: F, mut writer: Some[Writer]):
    comptime if field_is_raw[ParentT, idx]():
        _write_raw_field_value(value, writer)
    else:
        _render_any_reflect_value[inside_list_tag=inside_list_tag](
            value, writer
        )


def _reflect_render_body_fields[T: AnyType](this: T, mut writer: Some[Writer]):
    comptime names = reflect[T].field_names()
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()
    comptime layout = struct_layout[T]()

    comptime for i in range(count):
        comptime if not field_is_skipped[T, i]() and not field_is_parent_attr[
            T, i
        ]():
            comptime F = types[i]
            ref fld = reflect[T].field_ref[i](this)

            comptime if field_is_flattened[T, i]():
                validate_struct_html_annotations[F]()
                _reflect_render_body_fields(fld, writer)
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
                    comptime if F == String:
                        if rebind[String](fld).byte_length() == 0:
                            should_skip = True
                    else:
                        comptime assert conforms_to(F, Sized)
                        if len(fld) == 0:
                            should_skip = True

                if not should_skip:
                    comptime v_opt = field_void[T, i]()
                    comptime t_opt = field_tag[T, i]()

                    comptime if case .Some(vtag) = v_opt:
                        comptime vprefix = get_static_string[
                            _field_void_prefix[T, i, vtag]()
                        ]()
                        comptime a_opt = field_attr[T, i]()
                        comptime d_opt = field_data_suffix[T, i]()
                        comptime if _is_optional[F]():
                            comptime assert conforms_to(F, EnumLike)
                            if fld._get_enum_discriminant() == 1:
                                writer.write_string(vprefix)
                                comptime if case .Some(a) = a_opt:
                                    _write_attr_binding(
                                        ValueAttr.attr_prefix[a](), fld, writer
                                    )
                                elif case .Some(suf) = d_opt:
                                    _write_attr_binding(
                                        get_static_string[
                                            " data-", suf, '="'
                                        ](),
                                        fld,
                                        writer,
                                    )
                                writer.write_string(StaticString(">"))
                        else:
                            writer.write_string(vprefix)
                            comptime if case .Some(a) = a_opt:
                                _write_attr_binding(
                                    ValueAttr.attr_prefix[a](), fld, writer
                                )
                            elif case .Some(suf) = d_opt:
                                _write_attr_binding(
                                    get_static_string[" data-", suf, '="'](),
                                    fld,
                                    writer,
                                )
                            writer.write_string(StaticString(">"))

                    elif case .Some(ftag) = t_opt:
                        comptime open_s = get_static_string[
                            _field_open_tag[T, i, ftag]()
                        ]()
                        comptime close_s = ContainerTag.close_tag[ftag]()
                        comptime is_list = ftag == .ul or ftag == .ol
                        writer.write_string(open_s)
                        _render_field_body_value[T, i, inside_list_tag=is_list](
                            fld, writer
                        )
                        writer.write_string(close_s)

                    else:
                        comptime match layout:
                            case .definition_list:
                                comptime dl_pre = get_static_string[
                                    "<dt>", names[i], "</dt><dd>"
                                ]()
                                writer.write_string(dl_pre)
                                _render_field_body_value[T, i](fld, writer)
                                writer.write_string(StaticString("</dd>"))
                            case .table_row:
                                writer.write_string(StaticString("<td>"))
                                _render_field_body_value[T, i](fld, writer)
                                writer.write_string(StaticString("</td>"))
                            case .list_items:
                                writer.write_string(StaticString("<li>"))
                                _render_field_body_value[T, i](fld, writer)
                                writer.write_string(StaticString("</li>"))
                            case .semantic:
                                comptime div_pre = get_static_string[
                                    '<div class="', names[i], '">'
                                ]()
                                writer.write_string(div_pre)
                                _render_field_body_value[T, i](fld, writer)
                                writer.write_string(StaticString("</div>"))


def _reflect_render_struct[T: AnyType](this: T, mut writer: Some[Writer]):
    """Compile-time reflection & `@__annotation` struct-to-HTML renderer."""
    validate_struct_html_annotations[T]()

    comptime open_prefix = get_static_string[_struct_open_prefix[T]()]()
    comptime close_tag = ContainerTag.close_tag[struct_effective_tag[T]()]()
    comptime count = reflect[T].field_count()
    comptime types = reflect[T].field_types()

    writer.write_string(open_prefix)

    # Phase 1: hoist bound attribute fields into opening tag
    comptime for i in range(count):
        comptime if field_is_parent_attr[T, i]():
            ref fld = reflect[T].field_ref[i](this)
            comptime if case .Some(a) = field_attr[T, i]():
                _write_attr_binding(ValueAttr.attr_prefix[a](), fld, writer)
            elif case .Some(f) = field_flag[T, i]():
                comptime assert conforms_to(types[i], Boolable), String(
                    t"Flag[...] on field '{reflect[T].field_names()[i]}'"
                    t" requires Boolable, got '{reflect[types[i]].name()}'."
                )
                if Bool(fld):
                    writer.write_string(BoolAttr.static_html[f]())
            elif case .Some(suf) = field_data_suffix[T, i]():
                _write_attr_binding(
                    get_static_string[" data-", suf, '="'](), fld, writer
                )

    writer.write_string(StaticString(">"))

    # Phase 2: render body fields
    _reflect_render_body_fields(this, writer)

    writer.write_string(close_tag)


# ===-----------------------------------------------------------------------===#
# Algebraic sum-type and tuple composition nodes (zero heap allocations)
# ===-----------------------------------------------------------------------===#


__union Either[A: Movable & Deinitable, B: Movable & Deinitable](Render):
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


struct DoctypeNode[kind: Doctype = .html5](
    ImplicitlyCopyable, Render, TrivialRegisterPassable
):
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
