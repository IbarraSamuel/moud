"""Typed `@__annotation` markers (`Tag[.h2]()`, `Attr[.href]()`, `Flag[.disabled]()`) and comptime queries."""

from std.builtin.enum_like import EnumLike
from std.builtin.rebind import downcast
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.escape import comptime_escape_html
from ..vocab.attrs import BoolAttr, ValueAttr
from ..vocab.names import (
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_id,
)
from ..vocab.tags import ContainerTag, VoidTag


# ===-----------------------------------------------------------------------===#
# Struct layout enum
# ===-----------------------------------------------------------------------===#


__enum StructLayout(Writable):
    """Default structural HTML layout when rendering a struct via reflection."""

    case semantic  # <article> (or Tag[...]) with <div class="field"> children
    case definition_list  # <dl class="Type"><dt>field</dt><dd>value</dd>...</dl>
    case table_row  # <tr><td>val1</td><td>val2</td>...</tr>
    case list_items  # <ul><li>val1</li><li>val2</li>...</ul>


# ===-----------------------------------------------------------------------===#
# Marker traits for pure-comptime type-level annotation inspection
# ===-----------------------------------------------------------------------===#


trait _IsTagAttr:
    comptime _tag_value: ContainerTag


trait _IsVoidAttr:
    comptime _void_value: VoidTag


trait _IsBindAttr:
    comptime _attr_value: ValueAttr


trait _IsBindFlag:
    comptime _flag_value: BoolAttr


trait _IsLayoutAttr:
    comptime _layout_value: StructLayout


trait _IsClsAttr:
    comptime _cls_value: StaticString


trait _IsIdAttr:
    comptime _id_value: StaticString


trait _IsDataAttr:
    comptime _suffix_value: StaticString


# ===-----------------------------------------------------------------------===#
# Public typed annotation structs (IDE errors FIRST via contextual `.case`)
# ===-----------------------------------------------------------------------===#


@fieldwise_init
struct Tag[tag: ContainerTag](Deinitable, ImplicitlyCopyable, _IsTagAttr):
    """Bind a struct or field to a typed HTML5 container tag (`@__annotation(Tag[.h2]())`).
    """

    comptime _tag_value = Self.tag


@fieldwise_init
struct Void[tag: VoidTag](Deinitable, ImplicitlyCopyable, _IsVoidAttr):
    """Render a field as a typed HTML5 void tag (`@__annotation(Void[.img](), Attr[.src]())`).
    """

    comptime _void_value = Self.tag


@fieldwise_init
struct Attr[attr: ValueAttr](Deinitable, ImplicitlyCopyable, _IsBindAttr):
    """Bind a field as a typed HTML5 attribute on the enclosing element (or paired `Void` tag).
    """

    comptime _attr_value = Self.attr


@fieldwise_init
struct Flag[attr: BoolAttr](Deinitable, ImplicitlyCopyable, _IsBindFlag):
    """Bind a `Boolable` field as a typed HTML5 boolean attribute (`@__annotation(Flag[.hidden]())`).
    """

    comptime _flag_value = Self.attr


@fieldwise_init
struct Layout[layout: StructLayout](
    Deinitable, ImplicitlyCopyable, _IsLayoutAttr
):
    """Select the default reflection HTML layout for a struct (`@__annotation(Layout[.table_row]())`).
    """

    comptime _layout_value = Self.layout


struct Cls[cls: StaticString](Deinitable, ImplicitlyCopyable, _IsClsAttr):
    """Attach a comptime-validated static CSS class list (`@__annotation(Cls["card"]())`).
    """

    comptime _cls_value = Self.cls

    def __init__(out self):
        comptime assert is_valid_class_list(Self.cls), String(
            t"Invalid CSS class list in Cls['{Self.cls}']."
        )


struct Id[id: StaticString](Deinitable, ImplicitlyCopyable, _IsIdAttr):
    """Attach a comptime-validated static HTML id (`@__annotation(Id["hero"]())`).
    """

    comptime _id_value = Self.id

    def __init__(out self):
        comptime assert is_valid_id(Self.id), String(
            t"Invalid HTML id in Id['{Self.id}']."
        )


struct DataAttr[suffix: StaticString](
    Deinitable, ImplicitlyCopyable, _IsDataAttr
):
    """Bind a field as a `data-<suffix>` attribute on the parent element."""

    comptime _suffix_value = Self.suffix

    def __init__(out self):
        comptime assert is_valid_attr_name(Self.suffix), String(
            t"Invalid data-* suffix in DataAttr['{Self.suffix}']."
        )


@fieldwise_init
struct Skip(Deinitable, ImplicitlyCopyable):
    """Exclude a struct field completely from reflection HTML rendering."""

    pass


@fieldwise_init
struct SkipIfNone(Deinitable, ImplicitlyCopyable):
    """Omit an `Optional` field and its wrapper tag when the value is `None`."""

    pass


@fieldwise_init
struct SkipIfEmpty(Deinitable, ImplicitlyCopyable):
    """Omit a `Sized` field and its wrapper tag when `len(field) == 0`."""

    pass


@fieldwise_init
struct Raw(Deinitable, ImplicitlyCopyable):
    """Emit a `Writable`/`Render` field unescaped (trusted HTML content)."""

    pass


@fieldwise_init
struct Flatten(Deinitable, ImplicitlyCopyable):
    """Inline a nested struct's rendered fields directly without a wrapper tag.
    """

    pass


# ===-----------------------------------------------------------------------===#
# Pure-comptime annotation metadata queries (zero runtime materialization!)
# ===-----------------------------------------------------------------------===#


def struct_tag_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsTagAttr):
            c += 1
    return c


def struct_tag[T: AnyType]() -> Optional[ContainerTag]:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found = Optional[ContainerTag](None)
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsTagAttr):
            found = downcast[AT[i], _IsTagAttr]._tag_value
    return found


def struct_layout_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsLayoutAttr):
            c += 1
    return c


def struct_layout[T: AnyType]() -> StructLayout:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found: StructLayout = .semantic
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsLayoutAttr):
            found = downcast[AT[i], _IsLayoutAttr]._layout_value
    return found


def struct_id_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsIdAttr):
            c += 1
    return c


def struct_id[T: AnyType]() -> Optional[StaticString]:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsIdAttr):
            found = downcast[AT[i], _IsIdAttr]._id_value
    return found


def _struct_classes_str[T: AnyType]() -> String:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var out = String()
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsClsAttr):
            if out.byte_length() > 0:
                out += " "
            out += comptime_escape_html(downcast[AT[i], _IsClsAttr]._cls_value)
    return out^


def struct_classes[T: AnyType]() -> StaticString:
    return get_static_string[_struct_classes_str[T]()]()


def struct_effective_tag[T: AnyType]() -> ContainerTag:
    comptime explicit = struct_tag[T]()
    comptime if case .Some(t) = explicit:
        return t
    comptime match struct_layout[T]():
        case .definition_list:
            return .dl
        case .table_row:
            return .tr
        case .list_items:
            return .ul
        case .semantic:
            return .article


# Field-level queries


def field_tag_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsTagAttr):
            c += 1
    return c


def field_tag[T: AnyType, idx: Int]() -> Optional[ContainerTag]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[ContainerTag](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsTagAttr):
            found = downcast[FT[i], _IsTagAttr]._tag_value
    return found


def field_void_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsVoidAttr):
            c += 1
    return c


def field_void[T: AnyType, idx: Int]() -> Optional[VoidTag]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[VoidTag](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsVoidAttr):
            found = downcast[FT[i], _IsVoidAttr]._void_value
    return found


def field_attr_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsBindAttr):
            c += 1
    return c


def field_attr[T: AnyType, idx: Int]() -> Optional[ValueAttr]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[ValueAttr](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsBindAttr):
            found = downcast[FT[i], _IsBindAttr]._attr_value
    return found


def field_flag_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsBindFlag):
            c += 1
    return c


def field_flag[T: AnyType, idx: Int]() -> Optional[BoolAttr]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[BoolAttr](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsBindFlag):
            found = downcast[FT[i], _IsBindFlag]._flag_value
    return found


def field_data_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsDataAttr):
            c += 1
    return c


def field_data_suffix[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsDataAttr):
            found = downcast[FT[i], _IsDataAttr]._suffix_value
    return found


def field_id_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsIdAttr):
            c += 1
    return c


def field_id[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsIdAttr):
            found = downcast[FT[i], _IsIdAttr]._id_value
    return found


def _field_classes_str[T: AnyType, idx: Int]() -> String:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var out = String()
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsClsAttr):
            if out.byte_length() > 0:
                out += " "
            out += comptime_escape_html(downcast[FT[i], _IsClsAttr]._cls_value)
    return out^


def field_classes[T: AnyType, idx: Int]() -> StaticString:
    return get_static_string[_field_classes_str[T, idx]()]()


def field_is_skipped[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Skip:
            return True
    return False


def field_skip_if_none[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == SkipIfNone:
            return True
    return False


def field_skip_if_empty[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == SkipIfEmpty:
            return True
    return False


def field_is_raw[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Raw:
            return True
    return False


def field_is_flattened[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Flatten:
            return True
    return False


def field_is_parent_attr[T: AnyType, idx: Int]() -> Bool:
    """True when field binds an attribute onto the enclosing struct's opening tag.
    """
    if field_is_skipped[T, idx]() or field_void_count[T, idx]() > 0:
        return False
    return (
        field_attr_count[T, idx]() > 0
        or field_flag_count[T, idx]() > 0
        or field_data_count[T, idx]() > 0
    )


def field_bound_attr_wire_name[T: AnyType, idx: Int]() -> StaticString:
    """Return the wire name of a field's bound attribute (`Attr`, `Flag`, or `DataAttr`).
    """
    comptime if case .Some(a) = field_attr[T, idx]():
        return ValueAttr.wire_name[a]()
    comptime if case .Some(f) = field_flag[T, idx]():
        return BoolAttr.wire_name[f]()
    comptime if case .Some(suf) = field_data_suffix[T, idx]():
        return get_static_string["data-", suf]()
    return StaticString("")


def _is_optional_field_type[F: AnyType]() -> Bool:
    return conforms_to(F, EnumLike) and (
        reflect[F].base_name() == "Optional"
        or reflect[F].base_name() == "OptionalReg"
    )


def validate_struct_html_annotations[T: AnyType]():
    """Strictly validate all struct- and field-level HTML annotations at compile time.

    Fails compilation (`comptime assert`) on any contradictory or invalid
    annotation combination — never compiles a malformed struct-to-HTML mapping.
    """
    comptime assert reflect[T].is_struct(), String(
        t"Struct-to-HTML reflection requires a Mojo struct, got"
        t" '{reflect[T].name()}'."
    )
    comptime assert struct_tag_count[T]() <= 1, String(
        t"Struct '{reflect[T].name()}' has multiple Tag[...] annotations."
    )
    comptime assert struct_layout_count[T]() <= 1, String(
        t"Struct '{reflect[T].name()}' has multiple Layout[...] annotations."
    )
    comptime assert struct_id_count[T]() <= 1, String(
        t"Struct '{reflect[T].name()}' has multiple Id[...] annotations."
    )

    comptime names = reflect[T].field_names()
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()

    comptime for i in range(count):
        comptime F = types[i]
        comptime fname = names[i]
        comptime n_tag = field_tag_count[T, i]()
        comptime n_void = field_void_count[T, i]()
        comptime n_attr = field_attr_count[T, i]()
        comptime n_flag = field_flag_count[T, i]()
        comptime n_data = field_data_count[T, i]()
        comptime n_id = field_id_count[T, i]()
        comptime skipped = field_is_skipped[T, i]()
        comptime flattened = field_is_flattened[T, i]()

        comptime assert n_tag <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple Tag[...]"
            t" annotations."
        )
        comptime assert n_void <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple Void[...]"
            t" annotations."
        )
        comptime assert n_attr <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple Attr[...]"
            t" annotations."
        )
        comptime assert n_flag <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple Flag[...]"
            t" annotations."
        )
        comptime assert n_data <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple"
            t" DataAttr[...] annotations."
        )
        comptime assert n_id <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' has multiple Id[...]"
            t" annotations."
        )
        comptime assert (n_attr + n_flag + n_data) <= 1, String(
            t"Field '{fname}' on '{reflect[T].name()}' cannot combine multiple"
            t" attribute bindings (Attr/Flag/DataAttr)."
        )
        comptime assert not (n_tag > 0 and n_void > 0), String(
            t"Field '{fname}' on '{reflect[T].name()}' cannot combine Tag[...]"
            t" and Void[...]."
        )
        comptime assert not (
            n_tag > 0 and (n_attr + n_flag + n_data) > 0
        ), String(
            t"Field '{fname}' on '{reflect[T].name()}' cannot combine Tag[...]"
            t" with Attr/Flag/DataAttr (use Void[...] + Attr[...] for void"
            t" elements like <img>)."
        )
        comptime assert not (
            skipped
            and (n_tag + n_void + n_attr + n_flag + n_data > 0 or flattened)
        ), String(
            t"Field '{fname}' on '{reflect[T].name()}' combines Skip() with"
            t" rendering annotations."
        )
        comptime assert not (
            flattened and (n_tag + n_void + n_attr + n_flag + n_data > 0)
        ), String(
            t"Field '{fname}' on '{reflect[T].name()}' cannot combine Flatten()"
            t" with Tag/Void/Attr/Flag/DataAttr."
        )

        comptime if not skipped:
            comptime if flattened:
                comptime assert reflect[F].is_struct(), String(
                    t"Flatten() on field '{fname}' requires a struct type, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if n_flag > 0:
                comptime assert conforms_to(F, Boolable), String(
                    t"Flag[...] on field '{fname}' requires Boolable, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if field_skip_if_none[T, i]():
                comptime assert _is_optional_field_type[F](), String(
                    t"SkipIfNone() on field '{fname}' requires Optional, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if field_skip_if_empty[T, i]():
                comptime assert conforms_to(F, Sized) or F == String, String(
                    t"SkipIfEmpty() on field '{fname}' requires Sized or"
                    t" String, got '{reflect[F].name()}'."
                )
            comptime if n_void > 0:
                comptime assert n_attr > 0 or n_data > 0, String(
                    t"Void[...] on field '{fname}' requires Attr[...] or"
                    t" DataAttr[...] (e.g. Void[.img]() + Attr[.src]())."
                )

        # Reject duplicate parent-tag attribute names across fields and struct Id/Cls
        comptime if field_is_parent_attr[T, i]():
            comptime key_i = field_bound_attr_wire_name[T, i]()
            comptime if case .Some(_) = struct_id[T]():
                comptime assert key_i != "id", String(
                    t"Field '{fname}' binds Attr[.id](), colliding with"
                    t" struct-level Id[...] on '{reflect[T].name()}'."
                )
            comptime if struct_classes[T]().byte_length() > 0:
                comptime assert key_i != "class", String(
                    t"Field '{fname}' binds Attr[.class_](), colliding with"
                    t" struct-level Cls[...] on '{reflect[T].name()}'."
                )
            comptime for j in range(i):
                comptime if field_is_parent_attr[T, j]():
                    comptime key_j = field_bound_attr_wire_name[T, j]()
                    comptime assert key_i != key_j, String(
                        t"Duplicate bound HTML attribute '{key_i}' on struct"
                        t" '{reflect[T].name()}'."
                    )
