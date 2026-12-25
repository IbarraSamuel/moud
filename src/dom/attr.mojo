"""Typed static & dynamic HTML/SVG attributes with compile-time folding and duplicate detection."""

from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from .._compat import (
    EnumLike,
    downcast,
    is_optional_type,
    optional_is_some,
    optional_some_ref,
)

from ..core.escape import EscapingWriter, comptime_escape_html
from ..vocab.attrs import (
    AriaCurrent,
    AriaLive,
    BoolAttr,
    ButtonType,
    CrossOrigin,
    DecodingMode,
    Dir,
    EncType,
    FetchPriority,
    HttpMethod,
    InputType,
    LinkTarget,
    LoadingMode,
    PopoverMode,
    PreloadMode,
    ReferrerPolicy,
    SvgAttr,
    ThScope,
    ValueAttr,
)
from ..vocab.names import (
    ascii_eq_ignore_case,
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_id,
)


# ===-----------------------------------------------------------------------===#
# Attribute traits (every HtmlAttr is also a 1-element AttrPack!)
# ===-----------------------------------------------------------------------===#


trait AttrPack:
    """Pack of HTML attributes whose static portion folds into one `.rodata` slice.
    """

    comptime folded_static_html: StaticString
    comptime has_dynamic: Bool
    comptime key_count: Int

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        """Return the `idx`-th attribute wire name in this pack at comptime."""
        ...

    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        """Emit only non-static attributes into `writer`."""
        ...


trait HtmlAttr(AttrPack):
    """Single HTML/SVG attribute (static `.rodata`-folded or runtime-dynamic).

    Conforms to `AttrPack` so single attributes can be passed directly to
    `el[...]`, `void[...]`, `custom_el[...]`, `svg_el[...]`, and `HtmlStream`
    without wrapping in `attrs(...)`.
    """

    comptime is_static: Bool
    comptime key_wire_name: StaticString
    comptime static_html: StaticString

    def write_dynamic(self, mut writer: Some[Writer]):
        """Write dynamic attribute HTML; guaranteed no-op when `is_static`."""
        ...


# ===-----------------------------------------------------------------------===#
# Static attributes (100% `.rodata`, zero runtime bytes or instructions)
# ===-----------------------------------------------------------------------===#


struct StaticAttr[key: ValueAttr, val: StaticString](
    HtmlAttr, TrivialRegisterPassable
):
    """Compile-time key-value attribute baked pre-escaped into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = ValueAttr.wire_name[Self.key]()
    comptime static_html = get_static_string[
        " ", Self.key_wire_name, '="', comptime_escape_html(Self.val), '"'
    ]()
    comptime folded_static_html = Self.static_html
    comptime has_dynamic = False
    comptime key_count = 1

    def __init__(out self):
        pass

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


struct StaticBoolAttr[key: BoolAttr](HtmlAttr, TrivialRegisterPassable):
    """Compile-time boolean attribute (` disabled`) baked into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = BoolAttr.wire_name[Self.key]()
    comptime static_html = BoolAttr.static_html[Self.key]()
    comptime folded_static_html = Self.static_html
    comptime has_dynamic = False
    comptime key_count = 1

    def __init__(out self):
        pass

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


struct StaticCustomAttr[name: StaticString, val: StaticString](
    HtmlAttr, TrivialRegisterPassable
):
    """Compile-time validated custom/prefixed attribute baked into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = Self.name
    comptime static_html = get_static_string[
        " ", Self.name, '="', comptime_escape_html(Self.val), '"'
    ]()
    comptime folded_static_html = Self.static_html
    comptime has_dynamic = False
    comptime key_count = 1

    def __init__(out self):
        comptime assert is_valid_attr_name(Self.name), String(
            t"Invalid HTML attribute name '{Self.name}'."
        )

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


struct StaticSvgAttr[key: SvgAttr, val: StaticString](
    HtmlAttr, TrivialRegisterPassable
):
    """Compile-time SVG attribute baked pre-escaped into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = SvgAttr.wire_name[Self.key]()
    comptime static_html = get_static_string[
        " ", Self.key_wire_name, '="', comptime_escape_html(Self.val), '"'
    ]()
    comptime folded_static_html = Self.static_html
    comptime has_dynamic = False
    comptime key_count = 1

    def __init__(out self):
        pass

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


# ===-----------------------------------------------------------------------===#
# Dynamic attributes (key baked in `.rodata`, value escaped in one pass)
# ===-----------------------------------------------------------------------===#


struct DynAttr[key: ValueAttr, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Runtime-valued attribute with IDE-checked `ValueAttr` key in `.rodata`.
    """

    comptime is_static = False
    comptime key_wire_name = ValueAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Self.V

    def __init__(out self, var value: Self.V):
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        writer.write_string(ValueAttr.attr_prefix[Self.key]())
        var esc = EscapingWriter(writer)
        self.value.write_to(esc)
        writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct OptAttr[key: ValueAttr, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Optional runtime attribute: omitted cleanly when `None`."""

    comptime is_static = False
    comptime key_wire_name = ValueAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Optional[Self.V]

    def __init__(out self, var value: Optional[Self.V]):
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if case .some(ref v) = self.value:
            writer.write_string(ValueAttr.attr_prefix[Self.key]())
            var esc = EscapingWriter(writer)
            v.write_to(esc)
            writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct DynBoolAttr[key: BoolAttr](HtmlAttr, TrivialRegisterPassable):
    """Runtime boolean attribute: emits ` key` when `True`, nothing when `False`.
    """

    comptime is_static = False
    comptime key_wire_name = BoolAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var enabled: Bool

    def __init__(out self, enabled: Bool):
        self.enabled = enabled

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if self.enabled:
            writer.write_string(BoolAttr.static_html[Self.key]())

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct DynCustomAttr[name: StaticString, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Runtime-valued custom/prefixed attribute with comptime-validated key in `.rodata`.
    """

    comptime is_static = False
    comptime key_wire_name = Self.name
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Self.V

    def __init__(out self, var value: Self.V):
        comptime assert is_valid_attr_name(Self.name), String(
            t"Invalid HTML attribute name '{Self.name}'."
        )
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        writer.write_string(get_static_string[" ", Self.name, '="']())
        var esc = EscapingWriter(writer)
        self.value.write_to(esc)
        writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct OptCustomAttr[name: StaticString, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Optional runtime custom/prefixed attribute: omitted cleanly when `None`.
    """

    comptime is_static = False
    comptime key_wire_name = Self.name
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Optional[Self.V]

    def __init__(out self, var value: Optional[Self.V]):
        comptime assert is_valid_attr_name(Self.name), String(
            t"Invalid HTML attribute name '{Self.name}'."
        )
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if case .some(ref v) = self.value:
            writer.write_string(get_static_string[" ", Self.name, '="']())
            var esc = EscapingWriter(writer)
            v.write_to(esc)
            writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct DynSvgAttr[key: SvgAttr, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Runtime-valued SVG attribute with IDE-checked `SvgAttr` key in `.rodata`.
    """

    comptime is_static = False
    comptime key_wire_name = SvgAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Self.V

    def __init__(out self, var value: Self.V):
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        writer.write_string(SvgAttr.attr_prefix[Self.key]())
        var esc = EscapingWriter(writer)
        self.value.write_to(esc)
        writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


struct OptSvgAttr[key: SvgAttr, V: Writable & Movable & Deinitable](
    Copyable where conforms_to(V, Copyable),
    Deinitable,
    HtmlAttr,
    Movable,
):
    """Optional runtime SVG attribute: omitted cleanly when `None`."""

    comptime is_static = False
    comptime key_wire_name = SvgAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var value: Optional[Self.V]

    def __init__(out self, var value: Optional[Self.V]):
        self.value = value^

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if case .some(ref v) = self.value:
            writer.write_string(SvgAttr.attr_prefix[Self.key]())
            var esc = EscapingWriter(writer)
            v.write_to(esc)
            writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


# ===-----------------------------------------------------------------------===#
# Zero-allocation dynamic & conditional CSS class list (`classes` / `cls_if`)
# ===-----------------------------------------------------------------------===#


trait _ClassPart:
    def _write_class_part(self, mut started: Bool, mut writer: Some[Writer]):
        ...


@inline(.always)
def _write_class_token[
    T: AnyType
](value: T, mut started: Bool, mut writer: Some[Writer]):
    comptime if conforms_to(T, _ClassPart):
        value._write_class_part(started, writer)
    elif conforms_to(T, EnumLike) and is_optional_type[T]():
        if optional_is_some(value):
            ref inner = optional_some_ref(value)[]
            _write_class_token(inner, started, writer)
    elif T == String:
        ref s = rebind[String](value)
        if s.byte_length() > 0:
            if not started:
                writer.write_string(StaticString(' class="'))
                started = True
            else:
                writer.write_string(StaticString(" "))
            var esc = EscapingWriter(writer)
            esc.write_string(s)
    elif reflect[T].base_name() == "StringSpan":
        comptime assert conforms_to(T, Boolable) and conforms_to(T, Writable)
        if Bool(value):
            if not started:
                writer.write_string(StaticString(' class="'))
                started = True
            else:
                writer.write_string(StaticString(" "))
            var esc = EscapingWriter(writer)
            value.write_to(esc)
    elif conforms_to(T, Writable):
        if not started:
            writer.write_string(StaticString(' class="'))
            started = True
        else:
            writer.write_string(StaticString(" "))
        var esc = EscapingWriter(writer)
        value.write_to(esc)
    else:
        comptime assert False, String(
            t"classes() part of type '{reflect[T].name()}' must be a"
            t" `ClassToggle` (`cls_if`), `Optional`, or `Writable`."
        )


struct ClassToggle[origin: ImmOrigin](TrivialRegisterPassable, _ClassPart):
    """Conditional CSS class token emitted only when `cond` is `True`."""

    var cond: Bool
    var name: StringSpan[Self.origin]

    @inline(.always)
    def __init__(
        out self, cond: Bool, name: StringSpan[Self.origin]
    ) __accesses(none Self.origin):
        self.cond = cond
        self.name = name

    @inline(.always)
    def _write_class_part(self, mut started: Bool, mut writer: Some[Writer]):
        if self.cond and self.name.byte_length() > 0:
            if not started:
                writer.write_string(StaticString(' class="'))
                started = True
            else:
                writer.write_string(StaticString(" "))
            var esc = EscapingWriter(writer)
            esc.write_string(self.name)


def cls_if(cond: Bool, name: StaticString) -> ClassToggle[ImmStaticOrigin]:
    """Conditionally include static CSS class `name` inside `classes(...)`."""
    return ClassToggle[ImmStaticOrigin](cond, name)


def cls_if[
    origin: ImmOrigin
](cond: Bool, name: StringSpan[origin]) -> ClassToggle[origin]:
    """Conditionally include borrowed CSS class `name` inside `classes(...)`."""
    return ClassToggle[origin](cond, name)


struct DynClasses[*Ts: AnyType](
    Copyable where Ts.all_conforms_to[Copyable](),
    Deinitable where Ts.all_conforms_to[Deinitable](),
    HtmlAttr,
    Movable where Ts.all_conforms_to[Movable](),
):
    """Zero-allocation dynamic & conditional `class="..."` attribute pack.

    Streams space-separated class tokens in a single pass with zero heap
    allocations, omits `class="..."` entirely when all parts are inactive/empty,
    and participates in compile-time duplicate `class` detection.
    """

    comptime is_static = False
    comptime key_wire_name = StaticString("class")
    comptime static_html = StaticString("")
    comptime folded_static_html = StaticString("")
    comptime has_dynamic = True
    comptime key_count = 1

    var parts: Tuple[*Self.Ts]

    def __init__(
        out self, var *parts: *Self.Ts
    ) where Self.Ts.all_conforms_to[Movable]():
        self.parts = Tuple[*Self.Ts](*parts^)

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return Self.key_wire_name

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        var started = False
        comptime for i in range(Self.Ts.length):
            _write_class_token(self.parts[i], started, writer)
        if started:
            writer.write_string(StaticString('"'))

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        self.write_dynamic(writer)


def classes[
    *Ts: AnyType
](var *parts: *Ts) -> DynClasses[*Ts] where Ts.all_conforms_to[Movable]():
    """Build a zero-allocation dynamic/conditional `class="..."` attribute."""
    return DynClasses[*Ts](*parts^)


# ===-----------------------------------------------------------------------===#
# Unified static + dynamic attribute factory helpers
# ===-----------------------------------------------------------------------===#


def sattr[key: ValueAttr, val: StaticString]() -> StaticAttr[key, val]:
    """Static key-value attribute folded into `.rodata` at compile time."""
    return StaticAttr[key, val]()


def attr[key: ValueAttr, val: StaticString]() -> StaticAttr[key, val]:
    """Static key-value attribute folded into `.rodata` at compile time."""
    return StaticAttr[key, val]()


def attr[
    key: ValueAttr, V: Writable & Movable & Deinitable
](var value: V) -> DynAttr[key, V]:
    """Dynamic attribute with IDE-checked `ValueAttr` key and auto-escaped value.
    """
    return DynAttr[key, V](value^)


def sflag[key: BoolAttr]() -> StaticBoolAttr[key]:
    """Static boolean attribute folded into `.rodata` at compile time."""
    return StaticBoolAttr[key]()


def flag[key: BoolAttr]() -> StaticBoolAttr[key]:
    """Static boolean attribute folded into `.rodata` at compile time."""
    return StaticBoolAttr[key]()


def flag[key: BoolAttr](enabled: Bool) -> DynBoolAttr[key]:
    """Dynamic boolean attribute (` disabled` if `enabled`, omitted otherwise).
    """
    return DynBoolAttr[key](enabled)


def cls[names: StaticString]() -> StaticAttr[.class_, names]:
    """Static CSS class list (`class="..."`), validated and folded at comptime.
    """
    comptime assert is_valid_class_list(names), String(
        t"Invalid static CSS class list '{names}'."
    )
    return StaticAttr[.class_, names]()


def cls[
    V: Writable & Movable & Deinitable
](var value: V) -> DynAttr[.class_, V]:
    """Dynamic `class="..."` attribute escaped in a single pass."""
    return DynAttr[.class_, V](value^)


def id[val: StaticString]() -> StaticAttr[.id, val]:
    """Static HTML `id="..."`, validated and folded at comptime."""
    comptime assert is_valid_id(val), String(
        t"Invalid static HTML id '{val}': must be non-empty without whitespace"
        t" or quote/angle-bracket characters."
    )
    return StaticAttr[.id, val]()


def id[V: Writable & Movable & Deinitable](var value: V) -> DynAttr[.id, V]:
    """Dynamic HTML `id="..."` attribute escaped in a single pass."""
    return DynAttr[.id, V](value^)


def sdata[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["data-", suffix](), val]:
    """Static `data-*` attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["data-", suffix](), val]()


def data[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["data-", suffix](), val]:
    """Static `data-*` attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["data-", suffix](), val]()


def data[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[get_static_string["data-", suffix](), V]:
    """Dynamic `data-*` attribute with comptime-validated suffix."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return DynCustomAttr[get_static_string["data-", suffix](), V](value^)


def shx[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["hx-", suffix](), val]:
    """Static `hx-*` (HTMX) attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["hx-", suffix](), val]()


def hx[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["hx-", suffix](), val]:
    """Static `hx-*` (HTMX) attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["hx-", suffix](), val]()


def hx[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[get_static_string["hx-", suffix](), V]:
    """Dynamic `hx-*` attribute with comptime-validated suffix."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return DynCustomAttr[get_static_string["hx-", suffix](), V](value^)


def saria[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["aria-", suffix](), val]:
    """Static `aria-*` attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid aria-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["aria-", suffix](), val]()


def aria[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["aria-", suffix](), val]:
    """Static `aria-*` attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid aria-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["aria-", suffix](), val]()


def aria[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[get_static_string["aria-", suffix](), V]:
    """Dynamic `aria-*` attribute with comptime-validated suffix."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid aria-* attribute suffix '{suffix}'."
    )
    return DynCustomAttr[get_static_string["aria-", suffix](), V](value^)


def scustom_attr[
    name: StaticString, val: StaticString
]() -> StaticCustomAttr[name, val]:
    """Static custom attribute with strict HTML5 attribute-name validation."""
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return StaticCustomAttr[name, val]()


def custom_attr[
    name: StaticString, val: StaticString
]() -> StaticCustomAttr[name, val]:
    """Static custom attribute with strict HTML5 attribute-name validation."""
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return StaticCustomAttr[name, val]()


def custom_attr[
    name: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[name, V]:
    """Dynamic custom attribute with strict HTML5 attribute-name validation."""
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return DynCustomAttr[name, V](value^)


def opt_attr[
    key: ValueAttr, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptAttr[key, V]:
    """Optional attribute: omitted cleanly when `value` is `None`."""
    return OptAttr[key, V](value^)


def opt_attr[key: ValueAttr](value: NoneType) -> OptAttr[key, StaticString]:
    """Convenience overload allowing `opt_attr[.title](None)` without type hint.
    """
    return OptAttr[key, StaticString](None)


def opt_data[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptCustomAttr[
    get_static_string["data-", suffix](), V
]:
    """Optional `data-*` attribute: omitted cleanly when `value` is `None`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["data-", suffix](), V](value^)


def opt_data[
    suffix: StaticString
](value: NoneType) -> OptCustomAttr[
    get_static_string["data-", suffix](), StaticString
]:
    """Convenience overload allowing `opt_data["id"](None)` without type hint.
    """
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["data-", suffix](), StaticString](
        None
    )


def opt_aria[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptCustomAttr[
    get_static_string["aria-", suffix](), V
]:
    """Optional `aria-*` attribute: omitted cleanly when `value` is `None`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid aria-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["aria-", suffix](), V](value^)


def opt_aria[
    suffix: StaticString
](value: NoneType) -> OptCustomAttr[
    get_static_string["aria-", suffix](), StaticString
]:
    """Convenience overload allowing `opt_aria["label"](None)` without type hint.
    """
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid aria-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["aria-", suffix](), StaticString](
        None
    )


def opt_hx[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptCustomAttr[
    get_static_string["hx-", suffix](), V
]:
    """Optional `hx-*` attribute: omitted cleanly when `value` is `None`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["hx-", suffix](), V](value^)


def opt_hx[
    suffix: StaticString
](value: NoneType) -> OptCustomAttr[
    get_static_string["hx-", suffix](), StaticString
]:
    """Convenience overload allowing `opt_hx["get"](None)` without type hint."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return OptCustomAttr[get_static_string["hx-", suffix](), StaticString](None)


def opt_custom_attr[
    name: StaticString, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptCustomAttr[name, V]:
    """Optional custom attribute: omitted cleanly when `value` is `None`."""
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return OptCustomAttr[name, V](value^)


def opt_custom_attr[
    name: StaticString
](value: NoneType) -> OptCustomAttr[name, StaticString]:
    """Convenience overload allowing `opt_custom_attr["x-foo"](None)` without type hint.
    """
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return OptCustomAttr[name, StaticString](None)


# SVG attribute helpers


def svg_sattr[key: SvgAttr, val: StaticString]() -> StaticSvgAttr[key, val]:
    """Static SVG attribute folded into `.rodata` at compile time."""
    return StaticSvgAttr[key, val]()


def svg_attr[key: SvgAttr, val: StaticString]() -> StaticSvgAttr[key, val]:
    """Static SVG attribute folded into `.rodata` at compile time."""
    return StaticSvgAttr[key, val]()


def svg_attr[
    key: SvgAttr, V: Writable & Movable & Deinitable
](var value: V) -> DynSvgAttr[key, V]:
    """Dynamic SVG attribute with IDE-checked `SvgAttr` key."""
    return DynSvgAttr[key, V](value^)


def opt_svg_attr[
    key: SvgAttr, V: Writable & Movable & Deinitable
](var value: Optional[V]) -> OptSvgAttr[key, V]:
    """Optional SVG attribute: omitted cleanly when `value` is `None`."""
    return OptSvgAttr[key, V](value^)


def opt_svg_attr[
    key: SvgAttr
](value: NoneType) -> OptSvgAttr[key, StaticString]:
    """Convenience overload allowing `opt_svg_attr[.fill](None)` without type hint.
    """
    return OptSvgAttr[key, StaticString](None)


# ===-----------------------------------------------------------------------===#
# Constrained-enum attributes (static `.rodata` AND runtime overloads)
# ===-----------------------------------------------------------------------===#


def input_type[
    val: InputType
]() -> StaticAttr[.type, InputType.wire_value[val]()]:
    """Typed `<input type="...">` static attribute."""
    return StaticAttr[.type, InputType.wire_value[val]()]()


def input_type(val: InputType) -> DynAttr[.type, InputType]:
    """Typed `<input type="...">` runtime attribute."""
    return DynAttr[.type, InputType](val)


def http_method[
    val: HttpMethod
]() -> StaticAttr[.method, HttpMethod.wire_value[val]()]:
    """Typed `<form method="...">` static attribute."""
    return StaticAttr[.method, HttpMethod.wire_value[val]()]()


def http_method(val: HttpMethod) -> DynAttr[.method, HttpMethod]:
    """Typed `<form method="...">` runtime attribute."""
    return DynAttr[.method, HttpMethod](val)


def link_target[
    val: LinkTarget
]() -> StaticAttr[.target, LinkTarget.wire_value[val]()]:
    """Typed `<a target="...">` static attribute."""
    return StaticAttr[.target, LinkTarget.wire_value[val]()]()


def link_target(val: LinkTarget) -> DynAttr[.target, LinkTarget]:
    """Typed `<a target="...">` runtime attribute."""
    return DynAttr[.target, LinkTarget](val)


def button_type[
    val: ButtonType
]() -> StaticAttr[.type, ButtonType.wire_value[val]()]:
    """Typed `<button type="...">` static attribute."""
    return StaticAttr[.type, ButtonType.wire_value[val]()]()


def button_type(val: ButtonType) -> DynAttr[.type, ButtonType]:
    """Typed `<button type="...">` runtime attribute."""
    return DynAttr[.type, ButtonType](val)


def dir_[val: Dir]() -> StaticAttr[.dir, Dir.wire_value[val]()]:
    """Typed `dir="..."` static attribute."""
    return StaticAttr[.dir, Dir.wire_value[val]()]()


def dir_(val: Dir) -> DynAttr[.dir, Dir]:
    """Typed `dir="..."` runtime attribute."""
    return DynAttr[.dir, Dir](val)


def dir[val: Dir]() -> StaticAttr[.dir, Dir.wire_value[val]()]:
    """Typed `dir="..."` static attribute."""
    return StaticAttr[.dir, Dir.wire_value[val]()]()


def dir(val: Dir) -> DynAttr[.dir, Dir]:
    """Typed `dir="..."` runtime attribute."""
    return DynAttr[.dir, Dir](val)


def loading[
    val: LoadingMode
]() -> StaticAttr[.loading, LoadingMode.wire_value[val]()]:
    """Typed `loading="..."` static attribute."""
    return StaticAttr[.loading, LoadingMode.wire_value[val]()]()


def loading(val: LoadingMode) -> DynAttr[.loading, LoadingMode]:
    """Typed `loading="..."` runtime attribute."""
    return DynAttr[.loading, LoadingMode](val)


def decoding[
    val: DecodingMode
]() -> StaticAttr[.decoding, DecodingMode.wire_value[val]()]:
    """Typed `decoding="..."` static attribute."""
    return StaticAttr[.decoding, DecodingMode.wire_value[val]()]()


def decoding(val: DecodingMode) -> DynAttr[.decoding, DecodingMode]:
    """Typed `decoding="..."` runtime attribute."""
    return DynAttr[.decoding, DecodingMode](val)


def crossorigin[
    val: CrossOrigin
]() -> StaticAttr[.crossorigin, CrossOrigin.wire_value[val]()]:
    """Typed `crossorigin="..."` static attribute."""
    return StaticAttr[.crossorigin, CrossOrigin.wire_value[val]()]()


def crossorigin(val: CrossOrigin) -> DynAttr[.crossorigin, CrossOrigin]:
    """Typed `crossorigin="..."` runtime attribute."""
    return DynAttr[.crossorigin, CrossOrigin](val)


def referrer_policy[
    val: ReferrerPolicy
]() -> StaticAttr[.referrerpolicy, ReferrerPolicy.wire_value[val]()]:
    """Typed `referrerpolicy="..."` static attribute."""
    return StaticAttr[.referrerpolicy, ReferrerPolicy.wire_value[val]()]()


def referrer_policy(
    val: ReferrerPolicy,
) -> DynAttr[.referrerpolicy, ReferrerPolicy]:
    """Typed `referrerpolicy="..."` runtime attribute."""
    return DynAttr[.referrerpolicy, ReferrerPolicy](val)


def aria_live[
    val: AriaLive
]() -> StaticAttr[.aria_live, AriaLive.wire_value[val]()]:
    """Typed `aria-live="..."` static attribute."""
    return StaticAttr[.aria_live, AriaLive.wire_value[val]()]()


def aria_live(val: AriaLive) -> DynAttr[.aria_live, AriaLive]:
    """Typed `aria-live="..."` runtime attribute."""
    return DynAttr[.aria_live, AriaLive](val)


def enctype[val: EncType]() -> StaticAttr[.enctype, EncType.wire_value[val]()]:
    """Typed `<form enctype="...">` static attribute."""
    return StaticAttr[.enctype, EncType.wire_value[val]()]()


def enctype(val: EncType) -> DynAttr[.enctype, EncType]:
    """Typed `<form enctype="...">` runtime attribute."""
    return DynAttr[.enctype, EncType](val)


def fetch_priority[
    val: FetchPriority
]() -> StaticAttr[.fetchpriority, FetchPriority.wire_value[val]()]:
    """Typed `fetchpriority="..."` static attribute."""
    return StaticAttr[.fetchpriority, FetchPriority.wire_value[val]()]()


def fetch_priority(
    val: FetchPriority,
) -> DynAttr[.fetchpriority, FetchPriority]:
    """Typed `fetchpriority="..."` runtime attribute."""
    return DynAttr[.fetchpriority, FetchPriority](val)


def preload[
    val: PreloadMode
]() -> StaticAttr[.preload, PreloadMode.wire_value[val]()]:
    """Typed `preload="..."` static attribute."""
    return StaticAttr[.preload, PreloadMode.wire_value[val]()]()


def preload(val: PreloadMode) -> DynAttr[.preload, PreloadMode]:
    """Typed `preload="..."` runtime attribute."""
    return DynAttr[.preload, PreloadMode](val)


def th_scope[val: ThScope]() -> StaticAttr[.scope, ThScope.wire_value[val]()]:
    """Typed `<th scope="...">` static attribute."""
    return StaticAttr[.scope, ThScope.wire_value[val]()]()


def th_scope(val: ThScope) -> DynAttr[.scope, ThScope]:
    """Typed `<th scope="...">` runtime attribute."""
    return DynAttr[.scope, ThScope](val)


def popover_mode[
    val: PopoverMode
]() -> StaticAttr[.popover, PopoverMode.wire_value[val]()]:
    """Typed `popover="..."` static attribute."""
    return StaticAttr[.popover, PopoverMode.wire_value[val]()]()


def popover_mode(val: PopoverMode) -> DynAttr[.popover, PopoverMode]:
    """Typed `popover="..."` runtime attribute."""
    return DynAttr[.popover, PopoverMode](val)


def aria_current[
    val: AriaCurrent
]() -> StaticAttr[.aria_current, AriaCurrent.wire_value[val]()]:
    """Typed `aria-current="..."` static attribute."""
    return StaticAttr[.aria_current, AriaCurrent.wire_value[val]()]()


def aria_current(val: AriaCurrent) -> DynAttr[.aria_current, AriaCurrent]:
    """Typed `aria-current="..."` runtime attribute."""
    return DynAttr[.aria_current, AriaCurrent](val)


# ===-----------------------------------------------------------------------===#
# Attrs pack (comptime static folding, nested AttrPack & case-insensitive dupes)
# ===-----------------------------------------------------------------------===#


struct NoAttrs(AttrPack, TrivialRegisterPassable):
    """Empty attribute pack (zero size, zero runtime work)."""

    comptime folded_static_html = StaticString("")
    comptime has_dynamic = False
    comptime key_count = 0

    def __init__(out self):
        pass

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return StaticString("")

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


def _pack_key_count[*As: AnyType]() -> Int:
    var total = 0
    comptime for i in range(As.length):
        comptime assert conforms_to(As[i], AttrPack), String(
            t"Attribute {i} of type '{reflect[As[i]].name()}' does not conform"
            t" to `HtmlAttr` or `AttrPack`."
        )
        total += downcast[As[i], AttrPack].key_count
    return total


def _pack_key_at[
    *As: AnyType, target: Int, start_i: Int = 0, acc: Int = 0
]() -> StaticString:
    comptime if start_i >= As.length:
        return StaticString("")
    else:
        comptime cnt = downcast[As[start_i], AttrPack].key_count
        comptime if target < acc + cnt:
            return downcast[As[start_i], AttrPack].key_at[target - acc]()
        else:
            return _pack_key_at[
                *As, target=target, start_i=start_i + 1, acc=acc + cnt
            ]()


def _validate_attr_pack[*As: AnyType]():
    comptime total = _pack_key_count[*As]()
    comptime for i in range(total):
        comptime key_i = _pack_key_at[*As, target=i]()
        comptime for j in range(i):
            comptime key_j = _pack_key_at[*As, target=j]()
            comptime assert not ascii_eq_ignore_case(key_i, key_j), String(
                t"Duplicate HTML attribute '{key_i}' on element."
            )


def _validate_and_fold_attrs[*As: AnyType]() -> String:
    _validate_attr_pack[*As]()
    var out = String()
    comptime for i in range(As.length):
        comptime assert conforms_to(As[i], AttrPack)
        out += downcast[As[i], AttrPack].folded_static_html
    return out^


def _has_any_dynamic_attr[*As: AnyType]() -> Bool:
    comptime for i in range(As.length):
        comptime if conforms_to(As[i], AttrPack):
            comptime if downcast[As[i], AttrPack].has_dynamic:
                return True
    return False


struct Attrs[*As: AnyType](
    AttrPack,
    Copyable where As.all_conforms_to[Copyable](),
    Deinitable where As.all_conforms_to[Deinitable](),
    Movable where As.all_conforms_to[Movable](),
):
    """Typed attribute pack: folds static attrs into `.rodata`, supports nested
    `AttrPack`s, and rejects case-insensitive duplicate keys at compile time.
    """

    comptime folded_static_html = get_static_string[
        _validate_and_fold_attrs[*Self.As]()
    ]()
    comptime has_dynamic = _has_any_dynamic_attr[*Self.As]()
    comptime key_count = _pack_key_count[*Self.As]()

    var items: Tuple[*Self.As]

    def __init__(
        out self, var *items: *Self.As
    ) where Self.As.all_conforms_to[Movable]():
        _validate_attr_pack[*Self.As]()
        self.items = Tuple[*Self.As](*items^)

    @staticmethod
    def key_at[idx: Int]() -> StaticString:
        return _pack_key_at[*Self.As, target=idx]()

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        comptime for i in range(Self.As.length):
            comptime assert conforms_to(Self.As[i], AttrPack)
            comptime if downcast[Self.As[i], AttrPack].has_dynamic:
                self.items[i].write_dynamic_attrs(writer)


def attrs[
    *As: AnyType
](var *items: *As) -> Attrs[*As] where As.all_conforms_to[Movable]():
    """Construct a compile-time validated attribute pack for an element."""
    return Attrs[*As](*items^)
