"""Typed `@__annotation` markers (`Tag[.h2]()`, `Attr[.href]()`, `Html(...)`, `Field(...)`) and comptime queries."""

from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from .._compat import (
    EnumLike,
    OptionalInner,
    downcast,
    is_optional_type,
)

from ..core.escape import comptime_escape_html
from ..vocab.attrs import BoolAttr, ValueAttr
from ..vocab.names import (
    ascii_eq_ignore_case,
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_id,
)
from ..vocab.tags import ContainerTag, VoidTag


# ===-----------------------------------------------------------------------===#
# Struct layout enum, FieldTag union, and FieldFormatter trait
# ===-----------------------------------------------------------------------===#


enum StructLayout(Writable):
    """Default structural HTML layout when rendering a struct via reflection."""

    case semantic  # <article> (or Tag[...]) with <div class="field"> children
    case definition_list  # <dl class="Type"><dt>field</dt><dd>value</dd>...</dl>
    case table_row  # <tr><td>val1</td><td>val2</td>...</tr>
    case list_items  # <ul><li>val1</li><li>val2</li>...</ul>


union FieldTag(Equatable, ImplicitlyCopyable):
    """Tag mode for consolidated `@__annotation(Field(...))` declarations."""

    case auto()
    case el(ContainerTag)
    case void(VoidTag)
    case text()

    @implicit
    def __init__(out self, tag: ContainerTag):
        self = .el(tag)

    @implicit
    def __init__(out self, tag: VoidTag):
        self = .void(tag)


trait FieldFormatter:
    """Zero-cost compile-time formatting hook for `@__annotation(Fmt[...])`.

    Implement `@staticmethod def format_field[V: AnyType](value: V, mut writer: Some[Writer])`
    on a zero-sized marker struct and attach it to a field via `@__annotation(Fmt[MyFmt]())`.
    Note: `format_field` writes directly into `writer` (escape untrusted text with
    `EscapingWriter` or `write_html_value`, or emit trusted HTML as desired).
    """

    @staticmethod
    def format_field[V: AnyType](value: V, mut writer: Some[Writer]):
        """Format `value` directly into `writer`."""
        ...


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


trait _IsHxAttr:
    comptime _hx_suffix: StaticString


trait _IsStaticAttr:
    comptime _static_attr: ValueAttr
    comptime _static_val: StaticString


trait _IsStaticFlag:
    comptime _static_flag: BoolAttr


trait _IsLabelAttr:
    comptime _label_value: StaticString


trait _IsDefaultAttr:
    comptime _default_value: StaticString


trait _IsFmtAttr:
    comptime _Formatter: FieldFormatter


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
    """Bind a field as a `data-<suffix>` attribute on the parent element (or paired `Void` tag).
    """

    comptime _suffix_value = Self.suffix

    def __init__(out self):
        comptime assert is_valid_attr_name(Self.suffix), String(
            t"Invalid data-* suffix in DataAttr['{Self.suffix}']."
        )


struct HxAttr[suffix: StaticString](Deinitable, ImplicitlyCopyable, _IsHxAttr):
    """Bind a field as an `hx-<suffix>` attribute on the parent element (or paired `Void` tag).
    """

    comptime _hx_suffix = Self.suffix

    def __init__(out self):
        comptime assert is_valid_attr_name(Self.suffix), String(
            t"Invalid hx-* suffix in HxAttr['{Self.suffix}']."
        )


@fieldwise_init
struct StaticAttr[attr: ValueAttr, val: StaticString](
    Deinitable, ImplicitlyCopyable, _IsStaticAttr
):
    """Attach a comptime-baked static HTML5 attribute (`@__annotation(StaticAttr[.role, "navigation"]())`).

    Usable on both structs and fields (including `Void[...]` fields like `StaticAttr[.alt, "Avatar"]()`).
    """

    comptime _static_attr = Self.attr
    comptime _static_val = Self.val


@fieldwise_init
struct StaticFlag[attr: BoolAttr](
    Deinitable, ImplicitlyCopyable, _IsStaticFlag
):
    """Attach a comptime-baked static HTML5 boolean attribute (`@__annotation(StaticFlag[.required]())`).

    Usable on both structs and fields.
    """

    comptime _static_flag = Self.attr


struct Label[text: StaticString](Deinitable, ImplicitlyCopyable, _IsLabelAttr):
    """Override the rendered `<dt>` or `table_of` `<th>` label for a field."""

    comptime _label_value = Self.text

    def __init__(out self):
        comptime assert (
            Self.text.byte_length() > 0
        ), "Label[...] text must be non-empty."


@fieldwise_init
struct Default[text: StaticString](
    Deinitable, ImplicitlyCopyable, _IsDefaultAttr
):
    """Emit fallback text when an `Optional` field is `None` or a `String`/`StringSpan`/`Sized` field is empty.
    """

    comptime _default_value = Self.text


@fieldwise_init
struct Text(Deinitable, ImplicitlyCopyable):
    """Render a field as bare inner content with no wrapper tag (unlocks `<a href={url}>{label}</a>`).
    """

    pass


@fieldwise_init
struct BareItems(Deinitable, ImplicitlyCopyable):
    """Suppress `<ul>`/`<li>` wrapping when rendering a `List`/`Span`/`Array`/iterable field.

    Ideal for `Tag[.tbody]()` or `Tag[.div]()` containers over `List[Row]` / `List[Card]`.
    """

    pass


@fieldwise_init
struct Fmt[F: FieldFormatter](Deinitable, ImplicitlyCopyable, _IsFmtAttr):
    """Format a field using a compile-time `FieldFormatter` hook (`@__annotation(Fmt[UsdFmt]())`).
    """

    comptime _Formatter = Self.F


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
    """Omit a `String`, `StringSpan`, `Sized`, or `Optional` of those when empty.
    """

    pass


@fieldwise_init
struct Raw(Deinitable, ImplicitlyCopyable):
    """Emit a `Writable`/`Render` field unescaped (trusted HTML content)."""

    pass


@fieldwise_init
struct Flatten(Deinitable, ImplicitlyCopyable):
    """Inline a nested struct's rendered fields (and hoisted parent attrs) without a wrapper tag.
    """

    pass


# ===-----------------------------------------------------------------------===#
# Consolidated value-carrying `Html(...)` and `Field(...)` annotations
# ===-----------------------------------------------------------------------===#


struct Html(ImplicitlyCopyable):
    """Consolidated struct-level HTML annotation (`@__annotation(Html(.article, id="hero", cls="card"))`).

    Overloaded constructors preserve IDE contextual `.case` autocomplete on `ContainerTag`
    (since `Optional[ContainerTag]` cannot infer `.article`). All fields are folded at pure
    comptime into binary `.rodata`.
    """

    var tag: ContainerTag
    var has_tag: Bool
    var layout: StructLayout
    var has_layout: Bool
    var id: StaticString
    var cls: StaticString

    def __init__(
        out self,
        tag: ContainerTag,
        *,
        id: StaticString = "",
        cls: StaticString = "",
    ):
        self.tag = tag
        self.has_tag = True
        self.layout = .semantic
        self.has_layout = False
        self.id = id
        self.cls = cls

    def __init__(
        out self,
        tag: ContainerTag,
        *,
        layout: StructLayout,
        id: StaticString = "",
        cls: StaticString = "",
    ):
        self.tag = tag
        self.has_tag = True
        self.layout = layout
        self.has_layout = True
        self.id = id
        self.cls = cls

    def __init__(
        out self,
        *,
        id: StaticString = "",
        cls: StaticString = "",
    ):
        self.tag = .article
        self.has_tag = False
        self.layout = .semantic
        self.has_layout = False
        self.id = id
        self.cls = cls

    def __init__(
        out self,
        *,
        layout: StructLayout,
        id: StaticString = "",
        cls: StaticString = "",
    ):
        self.tag = .article
        self.has_tag = False
        self.layout = layout
        self.has_layout = True
        self.id = id
        self.cls = cls


struct Field(ImplicitlyCopyable):
    """Consolidated field-level HTML annotation (`@__annotation(Field(.el(.h2), cls="name", label="Name"))`).

    All fields are folded at pure comptime into binary `.rodata`.
    """

    var tag: FieldTag
    var id: StaticString
    var cls: StaticString
    var label: StaticString
    var default: StaticString
    var skip: Bool
    var skip_if_none: Bool
    var skip_if_empty: Bool
    var raw: Bool
    var flatten: Bool
    var bare_items: Bool

    def __init__(
        out self,
        tag: FieldTag = .auto(),
        *,
        id: StaticString = "",
        cls: StaticString = "",
        label: StaticString = "",
        default: StaticString = "",
        skip: Bool = False,
        skip_if_none: Bool = False,
        skip_if_empty: Bool = False,
        raw: Bool = False,
        flatten: Bool = False,
        bare_items: Bool = False,
    ):
        self.tag = tag
        self.id = id
        self.cls = cls
        self.label = label
        self.default = default
        self.skip = skip
        self.skip_if_none = skip_if_none
        self.skip_if_empty = skip_if_empty
        self.raw = raw
        self.flatten = flatten
        self.bare_items = bare_items


# ===-----------------------------------------------------------------------===#
# Pure-comptime annotation metadata helpers (zero runtime materialization!)
# ===-----------------------------------------------------------------------===#


def _struct_html_at[T: AnyType, i: Int]() -> Html:
    var anns = reflect[T].annotations()
    return rebind[Html](anns[i])


def _field_cfg_at[T: AnyType, idx: Int, k: Int]() -> Field:
    var anns = reflect[T].field_annotations[idx]()
    return rebind[Field](anns[k])


def _is_static_attr_or_flag[A: AnyType]() -> Bool:
    return conforms_to(A, _IsStaticAttr) or conforms_to(A, _IsStaticFlag)


def _static_attr_or_flag_wire_name[A: AnyType]() -> StaticString:
    comptime if conforms_to(A, _IsStaticAttr):
        return ValueAttr.wire_name[downcast[A, _IsStaticAttr]._static_attr]()
    elif conforms_to(A, _IsStaticFlag):
        return BoolAttr.wire_name[downcast[A, _IsStaticFlag]._static_flag]()
    else:
        return StaticString("")


def _is_any_moud_struct_ann[A: AnyType]() -> Bool:
    return (
        A == Html
        or conforms_to(A, _IsTagAttr)
        or conforms_to(A, _IsLayoutAttr)
        or conforms_to(A, _IsIdAttr)
        or conforms_to(A, _IsClsAttr)
        or conforms_to(A, _IsStaticAttr)
        or conforms_to(A, _IsStaticFlag)
    )


def _is_any_moud_field_ann[A: AnyType]() -> Bool:
    return (
        A == Field
        or A == Skip
        or A == SkipIfNone
        or A == SkipIfEmpty
        or A == Raw
        or A == Flatten
        or A == Text
        or A == BareItems
        or conforms_to(A, _IsTagAttr)
        or conforms_to(A, _IsVoidAttr)
        or conforms_to(A, _IsBindAttr)
        or conforms_to(A, _IsBindFlag)
        or conforms_to(A, _IsDataAttr)
        or conforms_to(A, _IsHxAttr)
        or conforms_to(A, _IsStaticAttr)
        or conforms_to(A, _IsStaticFlag)
        or conforms_to(A, _IsClsAttr)
        or conforms_to(A, _IsIdAttr)
        or conforms_to(A, _IsLabelAttr)
        or conforms_to(A, _IsDefaultAttr)
        or conforms_to(A, _IsFmtAttr)
    )


# Struct-level queries


def struct_has_html_annotations[T: AnyType]() -> Bool:
    """Return True if struct `T` or any field of `T` carries a Layer 4 HTML annotation.
    """
    comptime if not reflect[T].is_struct() or conforms_to(T, EnumLike):
        return False
    else:
        comptime AT = type_of(reflect[T].annotations()).Ts
        comptime for i in range(AT.length):
            comptime if _is_any_moud_struct_ann[AT[i]]():
                return True
        comptime count = reflect[T].field_count()
        comptime for fi in range(count):
            comptime FT = type_of(reflect[T].field_annotations[fi]()).Ts
            comptime for k in range(FT.length):
                comptime if _is_any_moud_field_ann[FT[k]]():
                    return True
        return False


def struct_tag_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsTagAttr):
            c += 1
        elif AT[i] == Html:
            if _struct_html_at[T, i]().has_tag:
                c += 1
    return c


def struct_tag[T: AnyType]() -> Optional[ContainerTag]:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found = Optional[ContainerTag](None)
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsTagAttr):
            found = downcast[AT[i], _IsTagAttr]._tag_value
        elif AT[i] == Html:
            var h = _struct_html_at[T, i]()
            if h.has_tag:
                found = h.tag
    return found


def struct_layout_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsLayoutAttr):
            c += 1
        elif AT[i] == Html:
            if _struct_html_at[T, i]().has_layout:
                c += 1
    return c


def struct_layout[T: AnyType]() -> StructLayout:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found: StructLayout = .semantic
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsLayoutAttr):
            found = downcast[AT[i], _IsLayoutAttr]._layout_value
        elif AT[i] == Html:
            var h = _struct_html_at[T, i]()
            if h.has_layout:
                found = h.layout
    return found


def struct_id_count[T: AnyType]() -> Int:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var c = 0
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsIdAttr):
            c += 1
        elif AT[i] == Html:
            if _struct_html_at[T, i]().id.byte_length() > 0:
                c += 1
    return c


def struct_id[T: AnyType]() -> Optional[StaticString]:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsIdAttr):
            found = downcast[AT[i], _IsIdAttr]._id_value
        elif AT[i] == Html:
            var h = _struct_html_at[T, i]()
            if h.id.byte_length() > 0:
                found = h.id
    return found


def _struct_classes_str[T: AnyType]() -> String:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var out = String()
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsClsAttr):
            if out.byte_length() > 0:
                out += " "
            out += comptime_escape_html(downcast[AT[i], _IsClsAttr]._cls_value)
        elif AT[i] == Html:
            var h = _struct_html_at[T, i]()
            if h.cls.byte_length() > 0:
                if out.byte_length() > 0:
                    out += " "
                out += comptime_escape_html(h.cls)
    return out^


def struct_classes[T: AnyType]() -> StaticString:
    return get_static_string[_struct_classes_str[T]()]()


def _struct_static_attrs_str[T: AnyType]() -> String:
    comptime AT = type_of(reflect[T].annotations()).Ts
    var out = String()
    comptime for i in range(AT.length):
        comptime if conforms_to(AT[i], _IsStaticAttr):
            comptime a = downcast[AT[i], _IsStaticAttr]._static_attr
            comptime v = downcast[AT[i], _IsStaticAttr]._static_val
            out += ValueAttr.attr_prefix[a]()
            out += comptime_escape_html(v)
            out += '"'
        elif conforms_to(AT[i], _IsStaticFlag):
            comptime fl = downcast[AT[i], _IsStaticFlag]._static_flag
            out += BoolAttr.static_html[fl]()
    return out^


def struct_static_attrs_html[T: AnyType]() -> StaticString:
    """Return comptime-baked `.rodata` HTML for all `StaticAttr`/`StaticFlag` annotations on `T`.
    """
    return get_static_string[_struct_static_attrs_str[T]()]()


def struct_effective_tag[T: AnyType]() -> ContainerTag:
    comptime explicit = struct_tag[T]()
    comptime if case .some(t) = explicit:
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
        elif FT[i] == Field:
            if case .el(_) = _field_cfg_at[T, idx, i]().tag:
                c += 1
    return c


def field_tag[T: AnyType, idx: Int]() -> Optional[ContainerTag]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[ContainerTag](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsTagAttr):
            found = downcast[FT[i], _IsTagAttr]._tag_value
        elif FT[i] == Field:
            if case .el(t) = _field_cfg_at[T, idx, i]().tag:
                found = t
    return found


def field_void_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsVoidAttr):
            c += 1
        elif FT[i] == Field:
            if case .void(_) = _field_cfg_at[T, idx, i]().tag:
                c += 1
    return c


def field_void[T: AnyType, idx: Int]() -> Optional[VoidTag]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[VoidTag](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsVoidAttr):
            found = downcast[FT[i], _IsVoidAttr]._void_value
        elif FT[i] == Field:
            if case .void(v) = _field_cfg_at[T, idx, i]().tag:
                found = v
    return found


def field_text_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if FT[i] == Text:
            c += 1
        elif FT[i] == Field:
            if case .text() = _field_cfg_at[T, idx, i]().tag:
                c += 1
    return c


def field_is_text[T: AnyType, idx: Int]() -> Bool:
    return field_text_count[T, idx]() > 0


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


def field_hx_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsHxAttr):
            c += 1
    return c


def field_hx_suffix[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsHxAttr):
            found = downcast[FT[i], _IsHxAttr]._hx_suffix
    return found


def field_id_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsIdAttr):
            c += 1
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().id.byte_length() > 0:
                c += 1
    return c


def field_id[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsIdAttr):
            found = downcast[FT[i], _IsIdAttr]._id_value
        elif FT[i] == Field:
            var cfg = _field_cfg_at[T, idx, i]()
            if cfg.id.byte_length() > 0:
                found = cfg.id
    return found


def _field_classes_str[T: AnyType, idx: Int]() -> String:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var out = String()
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsClsAttr):
            if out.byte_length() > 0:
                out += " "
            out += comptime_escape_html(downcast[FT[i], _IsClsAttr]._cls_value)
        elif FT[i] == Field:
            var cfg = _field_cfg_at[T, idx, i]()
            if cfg.cls.byte_length() > 0:
                if out.byte_length() > 0:
                    out += " "
                out += comptime_escape_html(cfg.cls)
    return out^


def field_classes[T: AnyType, idx: Int]() -> StaticString:
    return get_static_string[_field_classes_str[T, idx]()]()


def _field_static_attrs_str[T: AnyType, idx: Int]() -> String:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var out = String()
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsStaticAttr):
            comptime a = downcast[FT[i], _IsStaticAttr]._static_attr
            comptime v = downcast[FT[i], _IsStaticAttr]._static_val
            out += ValueAttr.attr_prefix[a]()
            out += comptime_escape_html(v)
            out += '"'
        elif conforms_to(FT[i], _IsStaticFlag):
            comptime fl = downcast[FT[i], _IsStaticFlag]._static_flag
            out += BoolAttr.static_html[fl]()
    return out^


def field_static_attrs_html[T: AnyType, idx: Int]() -> StaticString:
    """Return comptime-baked `.rodata` HTML for all `StaticAttr`/`StaticFlag` annotations on field `idx`.
    """
    return get_static_string[_field_static_attrs_str[T, idx]()]()


def field_label_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsLabelAttr):
            c += 1
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().label.byte_length() > 0:
                c += 1
    return c


def field_label[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsLabelAttr):
            found = downcast[FT[i], _IsLabelAttr]._label_value
        elif FT[i] == Field:
            var cfg = _field_cfg_at[T, idx, i]()
            if cfg.label.byte_length() > 0:
                found = cfg.label
    return found


def _field_display_label_str[T: AnyType, idx: Int]() -> String:
    comptime opt = field_label[T, idx]()
    comptime if case .some(lbl) = opt:
        return comptime_escape_html(lbl)
    else:
        return comptime_escape_html(reflect[T].field_names()[idx])


def field_display_label[T: AnyType, idx: Int]() -> StaticString:
    """Return the comptime-escaped `.rodata` `<dt>`/`<th>` label for field `idx`.
    """
    return get_static_string[_field_display_label_str[T, idx]()]()


def field_default_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsDefaultAttr):
            c += 1
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().default.byte_length() > 0:
                c += 1
    return c


def field_default[T: AnyType, idx: Int]() -> Optional[StaticString]:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var found = Optional[StaticString](None)
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsDefaultAttr):
            found = downcast[FT[i], _IsDefaultAttr]._default_value
        elif FT[i] == Field:
            var cfg = _field_cfg_at[T, idx, i]()
            if cfg.default.byte_length() > 0:
                found = cfg.default
    return found


def field_default_escaped[T: AnyType, idx: Int]() -> Optional[StaticString]:
    """Return comptime-escaped `.rodata` fallback text for field `idx`, or `None`.
    """
    comptime opt = field_default[T, idx]()
    comptime if case .some(txt) = opt:
        return get_static_string[comptime_escape_html(txt)]()
    else:
        return Optional[StaticString](None)


def field_fmt_count[T: AnyType, idx: Int]() -> Int:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    var c = 0
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsFmtAttr):
            c += 1
    return c


def field_has_fmt[T: AnyType, idx: Int]() -> Bool:
    return field_fmt_count[T, idx]() > 0


@inline(.always)
def field_format_value[
    T: AnyType, idx: Int, V: AnyType
](value: V, mut writer: Some[Writer]):
    """Invoke the `Fmt[...]` formatter attached to field `idx` of `T` at zero runtime cost.
    """
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if conforms_to(FT[i], _IsFmtAttr):
            downcast[FT[i], _IsFmtAttr]._Formatter.format_field(value, writer)


def field_is_skipped[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Skip:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().skip:
                return True
    return False


def field_skip_if_none[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == SkipIfNone:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().skip_if_none:
                return True
    return False


def field_skip_if_empty[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == SkipIfEmpty:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().skip_if_empty:
                return True
    return False


def field_is_raw[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Raw:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().raw:
                return True
    return False


def field_is_flattened[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == Flatten:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().flatten:
                return True
    return False


def field_is_bare_items[T: AnyType, idx: Int]() -> Bool:
    comptime FT = type_of(reflect[T].field_annotations[idx]()).Ts
    comptime for i in range(FT.length):
        comptime if FT[i] == BareItems:
            return True
        elif FT[i] == Field:
            if _field_cfg_at[T, idx, i]().bare_items:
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
        or field_hx_count[T, idx]() > 0
    )


def field_is_dynamic_class_attr[T: AnyType, idx: Int]() -> Bool:
    """True when field binds a dynamic `Attr[.class_]()` onto the enclosing struct's opening tag.
    """
    if not field_is_parent_attr[T, idx]():
        return False
    comptime if case .some(a) = field_attr[T, idx]():
        return a == .class_
    else:
        return False


def field_bound_attr_wire_name[T: AnyType, idx: Int]() -> StaticString:
    """Return the wire name of a field's bound attribute (`Attr`, `Flag`, `DataAttr`, or `HxAttr`).
    """
    comptime if case .some(a) = field_attr[T, idx]():
        return ValueAttr.wire_name[a]()
    comptime if case .some(f) = field_flag[T, idx]():
        return BoolAttr.wire_name[f]()
    comptime if case .some(suf) = field_data_suffix[T, idx]():
        return get_static_string["data-", suf]()
    comptime if case .some(suf) = field_hx_suffix[T, idx]():
        return get_static_string["hx-", suf]()
    return StaticString("")


# ===-----------------------------------------------------------------------===#
# Type classification helpers for comptime validation
# ===-----------------------------------------------------------------------===#


def _is_direct_emptiable[F: AnyType]() -> Bool:
    comptime if F == String:
        return True
    elif reflect[F].is_struct():
        comptime bn = reflect[F].base_name()
        comptime if bn == "StringSpan":
            return True
        elif bn == "SIMD":
            return False
        else:
            return conforms_to(F, Sized)
    else:
        return conforms_to(F, Sized)


def _is_emptiable_field_type[F: AnyType]() -> Bool:
    comptime if _is_direct_emptiable[F]():
        return True
    elif is_optional_type[F]():
        return _is_direct_emptiable[OptionalInner[downcast[F, EnumLike]]]()
    else:
        return False


def _is_direct_sequence_type[F: AnyType]() -> Bool:
    comptime if reflect[F].is_struct():
        comptime bn = reflect[F].base_name()
        comptime if bn == "String" or bn == "StringSpan" or bn == "Dict":
            return False
        elif bn == "List" or bn == "Span" or bn == "Array":
            return True
        else:
            return conforms_to(F, Iterable)
    else:
        return conforms_to(F, Iterable)


def _is_bare_items_field_type[F: AnyType]() -> Bool:
    comptime if _is_direct_sequence_type[F]():
        return True
    elif is_optional_type[F]():
        return _is_direct_sequence_type[OptionalInner[downcast[F, EnumLike]]]()
    else:
        return False


def _has_any_flattened_field[T: AnyType]() -> Bool:
    comptime count = reflect[T].field_count()
    comptime for i in range(count):
        comptime if field_is_flattened[T, i]():
            return True
    return False


def _collect_flattened_attr_state[
    T: AnyType
](
    mut non_class_keys: List[StaticString],
    mut static_class_count: Int,
    mut has_merged_class: Bool,
):
    comptime if not reflect[T].is_struct() or conforms_to(T, EnumLike):
        return
    else:
        comptime AT = type_of(reflect[T].annotations()).Ts
        comptime for i in range(AT.length):
            comptime if conforms_to(AT[i], _IsIdAttr):
                non_class_keys.append(StaticString("id"))
            elif AT[i] == Html:
                comptime h = _struct_html_at[T, i]()
                comptime if h.id.byte_length() > 0:
                    non_class_keys.append(StaticString("id"))
                comptime if h.cls.byte_length() > 0:
                    has_merged_class = True
            elif conforms_to(AT[i], _IsClsAttr):
                has_merged_class = True
            elif _is_static_attr_or_flag[AT[i]]():
                comptime sk = _static_attr_or_flag_wire_name[AT[i]]()
                comptime if ascii_eq_ignore_case(sk, "class"):
                    static_class_count += 1
                else:
                    non_class_keys.append(sk)

        comptime types = reflect[T].field_types()
        comptime count = reflect[T].field_count()
        comptime for fi in range(count):
            comptime if not field_is_skipped[T, fi]():
                comptime if field_is_flattened[T, fi]():
                    _collect_flattened_attr_state[types[fi]](
                        non_class_keys, static_class_count, has_merged_class
                    )
                elif field_is_parent_attr[T, fi]():
                    comptime fk = field_bound_attr_wire_name[T, fi]()
                    comptime if ascii_eq_ignore_case(fk, "class"):
                        has_merged_class = True
                    else:
                        non_class_keys.append(fk)


def _find_flattened_attr_collision[T: AnyType]() -> String:
    var non_class_keys = List[StaticString]()
    var static_class_count = 0
    var has_merged_class = False
    _collect_flattened_attr_state[T](
        non_class_keys, static_class_count, has_merged_class
    )
    if static_class_count > 1:
        return String(
            "Duplicate StaticAttr[.class_, ...] across Flatten() on struct '",
            reflect[T].name(),
            "'.",
        )
    if static_class_count > 0 and has_merged_class:
        return String(
            (
                "StaticAttr[.class_, ...] collides with"
                " Cls[...]/Attr[.class_]() across Flatten() on struct '"
            ),
            reflect[T].name(),
            "'.",
        )
    for i in range(len(non_class_keys)):
        for j in range(i):
            if ascii_eq_ignore_case(non_class_keys[i], non_class_keys[j]):
                return String(
                    "Duplicate hoisted HTML attribute '",
                    non_class_keys[i],
                    "' across Flatten() on struct '",
                    reflect[T].name(),
                    "'.",
                )
    return String("")


# ===-----------------------------------------------------------------------===#
# Strict compile-time validation (centralized — catches lazy `@__annotation`)
# ===-----------------------------------------------------------------------===#


def validate_struct_html_annotations[T: AnyType]():
    """Strictly validate all struct- and field-level HTML annotations at compile time.

    Fails compilation (`comptime assert`) on any contradictory, misplaced, duplicate
    (case-insensitive), or malformed annotation — never compiles invalid HTML.
    """
    comptime assert reflect[T].is_struct() and not conforms_to(
        T, EnumLike
    ), String(
        t"Struct-to-HTML reflection requires a Mojo struct (not an"
        t" enum/union), got '{reflect[T].name()}'."
    )

    comptime AT = type_of(reflect[T].annotations()).Ts
    comptime tname = reflect[T].name()

    # 1. Reject field-only annotations placed on a struct & validate struct strings
    comptime for i in range(AT.length):
        comptime A = AT[i]
        comptime assert (
            A != Skip
            and A != SkipIfNone
            and A != SkipIfEmpty
            and A != Raw
            and A != Flatten
            and A != Text
            and A != BareItems
            and A != Field
            and not conforms_to(A, _IsVoidAttr)
            and not conforms_to(A, _IsBindAttr)
            and not conforms_to(A, _IsBindFlag)
            and not conforms_to(A, _IsDataAttr)
            and not conforms_to(A, _IsHxAttr)
            and not conforms_to(A, _IsLabelAttr)
            and not conforms_to(A, _IsDefaultAttr)
            and not conforms_to(A, _IsFmtAttr)
        ), String(
            t"Field-only annotation '{reflect[A].name()}' cannot be placed on"
            t" struct '{tname}' (use Html/Tag/Layout/Id/Cls/StaticAttr/"
            t"StaticFlag on structs)."
        )

        comptime if conforms_to(A, _IsClsAttr):
            comptime cval = downcast[A, _IsClsAttr]._cls_value
            comptime assert is_valid_class_list(cval), String(
                t"Invalid CSS class list in Cls['{cval}'] on struct '{tname}'."
            )
        elif conforms_to(A, _IsIdAttr):
            comptime ival = downcast[A, _IsIdAttr]._id_value
            comptime assert is_valid_id(ival), String(
                t"Invalid HTML id in Id['{ival}'] on struct '{tname}'."
            )
        elif A == Html:
            comptime h = _struct_html_at[T, i]()
            comptime if h.id.byte_length() > 0:
                comptime assert is_valid_id(h.id), String(
                    t"Invalid HTML id in Html(id='{h.id}') on struct '{tname}'."
                )
            comptime if h.cls.byte_length() > 0:
                comptime assert is_valid_class_list(h.cls), String(
                    t"Invalid CSS class list in Html(cls='{h.cls}') on struct"
                    t" '{tname}'."
                )

    comptime assert struct_tag_count[T]() <= 1, String(
        t"Struct '{tname}' has multiple Tag[...]/Html(tag) annotations."
    )
    comptime assert struct_layout_count[T]() <= 1, String(
        t"Struct '{tname}' has multiple Layout[...]/Html(layout=...)"
        t" annotations."
    )
    comptime assert struct_id_count[T]() <= 1, String(
        t"Struct '{tname}' has multiple Id[...]/Html(id=...) annotations."
    )

    # 2. Check struct-level StaticAttr / StaticFlag duplicates and Id/Cls collisions
    comptime has_struct_id = struct_id_count[T]() > 0
    comptime has_struct_cls = struct_classes[T]().byte_length() > 0
    comptime for i in range(AT.length):
        comptime if _is_static_attr_or_flag[AT[i]]():
            comptime sk_i = _static_attr_or_flag_wire_name[AT[i]]()
            comptime if has_struct_id:
                comptime assert not ascii_eq_ignore_case(sk_i, "id"), String(
                    t"StaticAttr[.id, ...] collides with struct-level Id[...]"
                    t" on '{tname}'."
                )
            comptime if has_struct_cls:
                comptime assert not ascii_eq_ignore_case(sk_i, "class"), String(
                    t"StaticAttr[.class_, ...] collides with struct-level"
                    t" Cls[...] on '{tname}' (use Cls[...] / Html(cls=...) to"
                    t" combine static classes)."
                )
            comptime for j in range(i):
                comptime if _is_static_attr_or_flag[AT[j]]():
                    comptime sk_j = _static_attr_or_flag_wire_name[AT[j]]()
                    comptime assert not ascii_eq_ignore_case(
                        sk_i, sk_j
                    ), String(
                        t"Duplicate static HTML attribute '{sk_i}' on struct"
                        t" '{tname}'."
                    )

    # 3. Validate all fields
    comptime names = reflect[T].field_names()
    comptime types = reflect[T].field_types()
    comptime count = reflect[T].field_count()

    comptime for i in range(count):
        comptime F = types[i]
        comptime fname = names[i]
        comptime FT = type_of(reflect[T].field_annotations[i]()).Ts

        # 3a. Reject struct-only annotations on fields & validate field strings
        comptime for k in range(FT.length):
            comptime FA = FT[k]
            comptime assert FA != Html and not conforms_to(
                FA, _IsLayoutAttr
            ), String(
                t"Struct-only annotation '{reflect[FA].name()}' cannot be"
                t" placed on field '{fname}' of '{tname}'."
            )
            comptime if conforms_to(FA, _IsClsAttr):
                comptime fc = downcast[FA, _IsClsAttr]._cls_value
                comptime assert is_valid_class_list(fc), String(
                    t"Invalid CSS class list in Cls['{fc}'] on field"
                    t" '{fname}' of '{tname}'."
                )
            elif conforms_to(FA, _IsIdAttr):
                comptime fi = downcast[FA, _IsIdAttr]._id_value
                comptime assert is_valid_id(fi), String(
                    t"Invalid HTML id in Id['{fi}'] on field '{fname}' of"
                    t" '{tname}'."
                )
            elif conforms_to(FA, _IsDataAttr):
                comptime fd = downcast[FA, _IsDataAttr]._suffix_value
                comptime assert is_valid_attr_name(fd), String(
                    t"Invalid data-* suffix in DataAttr['{fd}'] on field"
                    t" '{fname}' of '{tname}'."
                )
            elif conforms_to(FA, _IsHxAttr):
                comptime fh = downcast[FA, _IsHxAttr]._hx_suffix
                comptime assert is_valid_attr_name(fh), String(
                    t"Invalid hx-* suffix in HxAttr['{fh}'] on field"
                    t" '{fname}' of '{tname}'."
                )
            elif conforms_to(FA, _IsLabelAttr):
                comptime fl = downcast[FA, _IsLabelAttr]._label_value
                comptime assert fl.byte_length() > 0, String(
                    t"Empty Label[''] on field '{fname}' of '{tname}'."
                )
            elif FA == Field:
                comptime fcfg = _field_cfg_at[T, i, k]()
                comptime if fcfg.id.byte_length() > 0:
                    comptime assert is_valid_id(fcfg.id), String(
                        t"Invalid HTML id in Field(id='{fcfg.id}') on field"
                        t" '{fname}' of '{tname}'."
                    )
                comptime if fcfg.cls.byte_length() > 0:
                    comptime assert is_valid_class_list(fcfg.cls), String(
                        t"Invalid CSS class list in Field(cls='{fcfg.cls}')"
                        t" on field '{fname}' of '{tname}'."
                    )

        comptime n_tag = field_tag_count[T, i]()
        comptime n_void = field_void_count[T, i]()
        comptime n_text = field_text_count[T, i]()
        comptime n_attr = field_attr_count[T, i]()
        comptime n_flag = field_flag_count[T, i]()
        comptime n_data = field_data_count[T, i]()
        comptime n_hx = field_hx_count[T, i]()
        comptime n_id = field_id_count[T, i]()
        comptime n_label = field_label_count[T, i]()
        comptime n_default = field_default_count[T, i]()
        comptime n_fmt = field_fmt_count[T, i]()
        comptime n_binds = n_attr + n_flag + n_data + n_hx
        comptime has_fcls = field_classes[T, i]().byte_length() > 0
        comptime has_fstatic = field_static_attrs_html[T, i]().byte_length() > 0
        comptime skipped = field_is_skipped[T, i]()
        comptime skip_none = field_skip_if_none[T, i]()
        comptime skip_empty = field_skip_if_empty[T, i]()
        comptime is_raw = field_is_raw[T, i]()
        comptime flattened = field_is_flattened[T, i]()
        comptime is_text = n_text > 0
        comptime bare_items = field_is_bare_items[T, i]()

        # 3b. Cardinality checks
        comptime assert n_tag <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Tag[...]/Field(.el)"
            t" annotations."
        )
        comptime assert n_void <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Void[...]/Field(.void)"
            t" annotations."
        )
        comptime assert n_text <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Text()/Field(.text())"
            t" annotations."
        )
        comptime assert n_attr <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Attr[...] annotations."
        )
        comptime assert n_flag <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Flag[...] annotations."
        )
        comptime assert n_data <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple DataAttr[...]"
            t" annotations."
        )
        comptime assert n_hx <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple HxAttr[...]"
            t" annotations."
        )
        comptime assert n_id <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Id[...]/Field(id=...)"
            t" annotations."
        )
        comptime assert n_label <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple"
            t" Label[...]/Field(label=...) annotations."
        )
        comptime assert n_default <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple"
            t" Default[...]/Field(default=...) annotations."
        )
        comptime assert n_fmt <= 1, String(
            t"Field '{fname}' on '{tname}' has multiple Fmt[...] annotations."
        )
        comptime assert n_binds <= 1, String(
            t"Field '{fname}' on '{tname}' cannot combine multiple attribute"
            t" bindings (Attr/Flag/DataAttr/HxAttr)."
        )

        # 3c. Contradictory combination checks
        comptime assert not (n_tag > 0 and n_void > 0), String(
            t"Field '{fname}' on '{tname}' cannot combine Tag[...] and"
            t" Void[...]."
        )
        comptime assert not (n_tag > 0 and n_binds > 0), String(
            t"Field '{fname}' on '{tname}' cannot combine Tag[...] with"
            t" Attr/Flag/DataAttr/HxAttr (use Void[...] + Attr[...] for void"
            t" elements like <img>)."
        )
        comptime assert not (
            is_text
            and (
                n_tag > 0
                or n_void > 0
                or n_binds > 0
                or flattened
                or n_id > 0
                or has_fcls
                or has_fstatic
            )
        ), String(
            t"Field '{fname}' on '{tname}' cannot combine Text() with"
            t" Tag/Void/Attr/Flag/DataAttr/HxAttr/Flatten/Id/Cls/StaticAttr."
        )
        comptime assert not (
            skipped
            and (
                n_tag
                + n_void
                + n_text
                + n_binds
                + n_id
                + n_label
                + n_default
                + n_fmt
                > 0
                or has_fcls
                or has_fstatic
                or flattened
                or is_raw
                or skip_none
                or skip_empty
                or bare_items
            )
        ), String(
            t"Field '{fname}' on '{tname}' combines Skip() with rendering"
            t" annotations."
        )
        comptime assert not (
            flattened
            and (
                n_tag
                + n_void
                + n_text
                + n_binds
                + n_id
                + n_label
                + n_default
                + n_fmt
                > 0
                or has_fcls
                or has_fstatic
                or is_raw
                or skip_none
                or skip_empty
                or bare_items
            )
        ), String(
            t"Field '{fname}' on '{tname}' cannot combine Flatten() with other"
            t" rendering annotations."
        )
        comptime assert not (is_raw and n_fmt > 0), String(
            t"Field '{fname}' on '{tname}' cannot combine Raw() with Fmt[...]"
            t" (a FieldFormatter already writes directly to Writer)."
        )

        # 3d. Role-specific & field-type checks
        comptime if not skipped:
            comptime if flattened:
                comptime assert reflect[F].is_struct() and not conforms_to(
                    F, EnumLike
                ), String(
                    t"Flatten() on field '{fname}' requires a struct type, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if n_flag > 0:
                comptime assert conforms_to(F, Boolable), String(
                    t"Flag[...] on field '{fname}' requires Boolable, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if skip_none:
                comptime assert is_optional_type[F](), String(
                    t"SkipIfNone() on field '{fname}' requires Optional, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if skip_empty:
                comptime assert _is_emptiable_field_type[F](), String(
                    t"SkipIfEmpty() on field '{fname}' requires Sized, String,"
                    t" StringSpan, or Optional of those, got"
                    t" '{reflect[F].name()}'."
                )
            comptime if n_default > 0:
                comptime assert (
                    is_optional_type[F]() or _is_direct_emptiable[F]()
                ), String(
                    t"Default[...] on field '{fname}' requires Optional,"
                    t" String, StringSpan, or Sized, got '{reflect[F].name()}'."
                )
            comptime if bare_items:
                comptime assert _is_bare_items_field_type[F](), String(
                    t"BareItems() on field '{fname}' requires List, Span,"
                    t" Array, Iterable (non-String/Dict), or Optional of those,"
                    t" got '{reflect[F].name()}'."
                )
            comptime if n_void > 0:
                comptime assert n_binds > 0, String(
                    t"Void[...] on field '{fname}' requires Attr[...],"
                    t" Flag[...], DataAttr[...], or HxAttr[...] (e.g."
                    t" Void[.img]() + Attr[.src]())."
                )
                comptime assert not is_raw and not bare_items, String(
                    t"Void[...] on field '{fname}' cannot combine with Raw()"
                    t" or BareItems()."
                )
            comptime if field_is_parent_attr[T, i]():
                comptime assert (
                    n_id == 0
                    and not has_fcls
                    and not has_fstatic
                    and not is_raw
                    and not bare_items
                    and n_label == 0
                    and n_default == 0
                ), String(
                    t"Parent-bound attribute field '{fname}' on '{tname}'"
                    t" cannot combine with Id/Cls/StaticAttr/StaticFlag/Raw/"
                    t"BareItems/Label/Default."
                )

            # Field-level StaticAttr/StaticFlag duplicate & collision checks
            comptime for k in range(FT.length):
                comptime if _is_static_attr_or_flag[FT[k]]():
                    comptime fk = _static_attr_or_flag_wire_name[FT[k]]()
                    comptime if n_id > 0:
                        comptime assert not ascii_eq_ignore_case(
                            fk, "id"
                        ), String(
                            t"StaticAttr[.id, ...] collides with Id[...] on"
                            t" field '{fname}' of '{tname}'."
                        )
                    comptime if has_fcls:
                        comptime assert not ascii_eq_ignore_case(
                            fk, "class"
                        ), String(
                            t"StaticAttr[.class_, ...] collides with Cls[...]"
                            t" on field '{fname}' of '{tname}'."
                        )
                    comptime if n_void > 0:
                        comptime vk = field_bound_attr_wire_name[T, i]()
                        comptime assert not ascii_eq_ignore_case(
                            fk, vk
                        ), String(
                            t"Static attribute '{fk}' collides with bound"
                            t" attribute '{vk}' on Void field '{fname}' of"
                            t" '{tname}'."
                        )
                    comptime for m in range(k):
                        comptime if _is_static_attr_or_flag[FT[m]]():
                            comptime fm = _static_attr_or_flag_wire_name[
                                FT[m]
                            ]()
                            comptime assert not ascii_eq_ignore_case(
                                fk, fm
                            ), String(
                                t"Duplicate static HTML attribute '{fk}' on"
                                t" field '{fname}' of '{tname}'."
                            )

        # 3e. Parent-tag bound attribute collision checks (ASCII case-insensitive)
        # Note: Cls[...] + dynamic Attr[.class_]() is ALLOWED and merged with a space!
        comptime if field_is_parent_attr[T, i]():
            comptime key_i = field_bound_attr_wire_name[T, i]()
            comptime if has_struct_id:
                comptime assert not ascii_eq_ignore_case(key_i, "id"), String(
                    t"Field '{fname}' binds Attr[.id](), colliding with"
                    t" struct-level Id[...] on '{tname}'."
                )
            comptime for s_idx in range(AT.length):
                comptime if _is_static_attr_or_flag[AT[s_idx]]():
                    comptime sk = _static_attr_or_flag_wire_name[AT[s_idx]]()
                    comptime assert not ascii_eq_ignore_case(key_i, sk), String(
                        t"Field '{fname}' binds '{key_i}', colliding with"
                        t" struct-level static attribute '{sk}' on '{tname}'."
                    )
            comptime if not ascii_eq_ignore_case(key_i, "class"):
                comptime for j in range(i):
                    comptime if field_is_parent_attr[T, j]():
                        comptime key_j = field_bound_attr_wire_name[T, j]()
                        comptime assert not ascii_eq_ignore_case(
                            key_i, key_j
                        ), String(
                            t"Duplicate bound HTML attribute '{key_i}' on"
                            t" struct '{tname}'."
                        )

    # 4. Cross-struct hoisted attribute collision checks across Flatten() boundaries
    comptime if _has_any_flattened_field[T]():
        comptime flat_err = _find_flattened_attr_collision[T]()
        comptime assert flat_err.byte_length() == 0, flat_err
