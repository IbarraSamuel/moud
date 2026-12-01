"""Typed static & dynamic HTML attributes with compile-time folding and duplicate detection."""

from std.builtin.rebind import downcast
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.escape import EscapingWriter, comptime_escape_html
from ..vocab.attrs import (
    AriaLive,
    BoolAttr,
    ButtonType,
    CrossOrigin,
    DecodingMode,
    Dir,
    HttpMethod,
    InputType,
    LinkTarget,
    LoadingMode,
    ReferrerPolicy,
    ValueAttr,
)
from ..vocab.names import (
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_id,
)


# ===-----------------------------------------------------------------------===#
# Attribute traits
# ===-----------------------------------------------------------------------===#


trait HtmlAttr:
    """Single HTML attribute (static `.rodata`-folded or runtime-dynamic)."""

    comptime is_static: Bool
    comptime key_wire_name: StaticString
    comptime static_html: StaticString

    def write_dynamic(self, mut writer: Some[Writer]):
        """Write dynamic attribute HTML; guaranteed no-op when `is_static`."""
        ...


trait AttrPack:
    """Pack of HTML attributes whose static portion folds into one `.rodata` slice.
    """

    comptime folded_static_html: StaticString
    comptime has_dynamic: Bool

    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        """Emit only non-static attributes into `writer`."""
        ...


# ===-----------------------------------------------------------------------===#
# Static attributes (100% `.rodata`, zero runtime bytes or instructions)
# ===-----------------------------------------------------------------------===#


struct StaticAttr[key: ValueAttr, val: StaticString](
    HtmlAttr, ImplicitlyCopyable, TrivialRegisterPassable
):
    """Compile-time key-value attribute baked pre-escaped into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = ValueAttr.wire_name[Self.key]()
    comptime static_html = get_static_string[
        " ", Self.key_wire_name, '="', comptime_escape_html(Self.val), '"'
    ]()

    def __init__(out self):
        pass

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass


struct StaticBoolAttr[key: BoolAttr](
    HtmlAttr, ImplicitlyCopyable, TrivialRegisterPassable
):
    """Compile-time boolean attribute (` disabled`) baked into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = BoolAttr.wire_name[Self.key]()
    comptime static_html = BoolAttr.static_html[Self.key]()

    def __init__(out self):
        pass

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass


struct StaticCustomAttr[name: StaticString, val: StaticString](
    HtmlAttr, ImplicitlyCopyable, TrivialRegisterPassable
):
    """Compile-time validated custom/prefixed attribute baked into `.rodata`."""

    comptime is_static = True
    comptime key_wire_name = Self.name
    comptime static_html = get_static_string[
        " ", Self.name, '="', comptime_escape_html(Self.val), '"'
    ]()

    def __init__(out self):
        comptime assert is_valid_attr_name(Self.name), String(
            t"Invalid HTML attribute name '{Self.name}'."
        )

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        pass


# Static attribute factory helpers (IDE autocomplete via contextual `.case`)


def sattr[key: ValueAttr, val: StaticString]() -> StaticAttr[key, val]:
    """Static key-value attribute folded into `.rodata` at compile time."""
    return StaticAttr[key, val]()


def sflag[key: BoolAttr]() -> StaticBoolAttr[key]:
    """Static boolean attribute folded into `.rodata` at compile time."""
    return StaticBoolAttr[key]()


def cls[names: StaticString]() -> StaticAttr[.class_, names]:
    """Static CSS class list (`class="..."`), validated and folded at comptime.
    """
    comptime assert is_valid_class_list(names), String(
        t"Invalid static CSS class list '{names}'."
    )
    return StaticAttr[.class_, names]()


def id[val: StaticString]() -> StaticAttr[.id, val]:
    """Static HTML `id="..."`, validated and folded at comptime."""
    comptime assert is_valid_id(val), String(
        t"Invalid static HTML id '{val}': must be non-empty without whitespace"
        t" or quote/angle-bracket characters."
    )
    return StaticAttr[.id, val]()


def sdata[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["data-", suffix](), val]:
    """Static `data-*` attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["data-", suffix](), val]()


def shx[
    suffix: StaticString, val: StaticString
]() -> StaticCustomAttr[get_static_string["hx-", suffix](), val]:
    """Static `hx-*` (HTMX) attribute validated and folded into `.rodata`."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return StaticCustomAttr[get_static_string["hx-", suffix](), val]()


# Constrained-enum static attributes (IDE autocomplete on BOTH key and value)


def input_type[
    val: InputType
]() -> StaticAttr[.type, InputType.wire_value[val]()]:
    """Typed `<input type="...">` static attribute."""
    return StaticAttr[.type, InputType.wire_value[val]()]()


def http_method[
    val: HttpMethod
]() -> StaticAttr[.method, HttpMethod.wire_value[val]()]:
    """Typed `<form method="...">` static attribute."""
    return StaticAttr[.method, HttpMethod.wire_value[val]()]()


def link_target[
    val: LinkTarget
]() -> StaticAttr[.target, LinkTarget.wire_value[val]()]:
    """Typed `<a target="...">` static attribute."""
    return StaticAttr[.target, LinkTarget.wire_value[val]()]()


def button_type[
    val: ButtonType
]() -> StaticAttr[.type, ButtonType.wire_value[val]()]:
    """Typed `<button type="...">` static attribute."""
    return StaticAttr[.type, ButtonType.wire_value[val]()]()


def dir_[val: Dir]() -> StaticAttr[.dir, Dir.wire_value[val]()]:
    """Typed `dir="..."` static attribute."""
    return StaticAttr[.dir, Dir.wire_value[val]()]()


def loading[
    val: LoadingMode
]() -> StaticAttr[.loading, LoadingMode.wire_value[val]()]:
    """Typed `loading="..."` static attribute."""
    return StaticAttr[.loading, LoadingMode.wire_value[val]()]()


def decoding[
    val: DecodingMode
]() -> StaticAttr[.decoding, DecodingMode.wire_value[val]()]:
    """Typed `decoding="..."` static attribute."""
    return StaticAttr[.decoding, DecodingMode.wire_value[val]()]()


def crossorigin[
    val: CrossOrigin
]() -> StaticAttr[.crossorigin, CrossOrigin.wire_value[val]()]:
    """Typed `crossorigin="..."` static attribute."""
    return StaticAttr[.crossorigin, CrossOrigin.wire_value[val]()]()


def referrer_policy[
    val: ReferrerPolicy
]() -> StaticAttr[.referrerpolicy, ReferrerPolicy.wire_value[val]()]:
    """Typed `referrerpolicy="..."` static attribute."""
    return StaticAttr[.referrerpolicy, ReferrerPolicy.wire_value[val]()]()


def aria_live[
    val: AriaLive
]() -> StaticAttr[.aria_live, AriaLive.wire_value[val]()]:
    """Typed `aria-live="..."` static attribute."""
    return StaticAttr[.aria_live, AriaLive.wire_value[val]()]()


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

    var value: Self.V

    def __init__(out self, var value: Self.V):
        self.value = value^

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        writer.write_string(ValueAttr.attr_prefix[Self.key]())
        var esc = EscapingWriter(Pointer(to=writer))
        self.value.write_to(esc)
        writer.write_string(StaticString('"'))


struct OptAttr[key: ValueAttr, V: Writable & Copyable & Deinitable](
    Copyable, Deinitable, HtmlAttr, Movable
):
    """Optional runtime attribute: omitted cleanly when `None`."""

    comptime is_static = False
    comptime key_wire_name = ValueAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")

    var value: Optional[Self.V]

    def __init__(out self, var value: Optional[Self.V]):
        self.value = value^

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if case .Some(ref v) = self.value:
            writer.write_string(ValueAttr.attr_prefix[Self.key]())
            var esc = EscapingWriter(Pointer(to=writer))
            v.write_to(esc)
            writer.write_string(StaticString('"'))


struct DynBoolAttr[key: BoolAttr](
    HtmlAttr, ImplicitlyCopyable, TrivialRegisterPassable
):
    """Runtime boolean attribute: emits ` key` when `True`, nothing when `False`.
    """

    comptime is_static = False
    comptime key_wire_name = BoolAttr.wire_name[Self.key]()
    comptime static_html = StaticString("")

    var enabled: Bool

    def __init__(out self, enabled: Bool):
        self.enabled = enabled

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        if self.enabled:
            writer.write_string(BoolAttr.static_html[Self.key]())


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

    var value: Self.V

    def __init__(out self, var value: Self.V):
        comptime assert is_valid_attr_name(Self.name), String(
            t"Invalid HTML attribute name '{Self.name}'."
        )
        self.value = value^

    @inline(.always)
    def write_dynamic(self, mut writer: Some[Writer]):
        writer.write_string(get_static_string[" ", Self.name, '="']())
        var esc = EscapingWriter(Pointer(to=writer))
        self.value.write_to(esc)
        writer.write_string(StaticString('"'))


# Dynamic attribute factory helpers


def attr[
    key: ValueAttr, V: Writable & Movable & Deinitable
](var value: V) -> DynAttr[key, V]:
    """Dynamic attribute with IDE-checked `ValueAttr` key and auto-escaped value.
    """
    return DynAttr[key, V](value^)


def opt_attr[
    key: ValueAttr, V: Writable & Copyable & Deinitable
](var value: Optional[V]) -> OptAttr[key, V]:
    """Optional attribute: omitted cleanly when `value` is `None`."""
    return OptAttr[key, V](value^)


def flag[key: BoolAttr](enabled: Bool) -> DynBoolAttr[key]:
    """Dynamic boolean attribute (` disabled` if `enabled`, omitted otherwise).
    """
    return DynBoolAttr[key](enabled)


def data[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[get_static_string["data-", suffix](), V]:
    """Dynamic `data-*` attribute with comptime-validated suffix."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid data-* attribute suffix '{suffix}'."
    )
    return DynCustomAttr[get_static_string["data-", suffix](), V](value^)


def hx[
    suffix: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[get_static_string["hx-", suffix](), V]:
    """Dynamic `hx-*` attribute with comptime-validated suffix."""
    comptime assert is_valid_attr_name(suffix), String(
        t"Invalid hx-* attribute suffix '{suffix}'."
    )
    return DynCustomAttr[get_static_string["hx-", suffix](), V](value^)


def custom_attr[
    name: StaticString, V: Writable & Movable & Deinitable
](var value: V) -> DynCustomAttr[name, V]:
    """Dynamic custom attribute with strict HTML5 attribute-name validation."""
    comptime assert is_valid_attr_name(name), String(
        t"Invalid HTML attribute name '{name}'."
    )
    return DynCustomAttr[name, V](value^)


# ===-----------------------------------------------------------------------===#
# Attrs pack (comptime static folding + duplicate key rejection)
# ===-----------------------------------------------------------------------===#


struct NoAttrs(AttrPack, ImplicitlyCopyable, TrivialRegisterPassable):
    """Empty attribute pack (zero size, zero runtime work)."""

    comptime folded_static_html = StaticString("")
    comptime has_dynamic = False

    def __init__(out self):
        pass

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        pass


def _validate_attr_pack[*As: AnyType]():
    comptime for i in range(As.length):
        comptime assert conforms_to(As[i], HtmlAttr), String(
            t"Attribute {i} of type '{reflect[As[i]].name()}' does not conform"
            t" to `HtmlAttr`."
        )
        comptime key_i = downcast[As[i], HtmlAttr].key_wire_name
        comptime for j in range(i):
            comptime key_j = downcast[As[j], HtmlAttr].key_wire_name
            comptime assert key_i != key_j, String(
                t"Duplicate HTML attribute '{key_i}' on element."
            )


def _validate_and_fold_attrs[*As: AnyType]() -> String:
    _validate_attr_pack[*As]()
    var out = String()
    comptime for i in range(As.length):
        comptime assert conforms_to(As[i], HtmlAttr)
        comptime if downcast[As[i], HtmlAttr].is_static:
            out += downcast[As[i], HtmlAttr].static_html
    return out^


def _has_any_dynamic_attr[*As: AnyType]() -> Bool:
    comptime for i in range(As.length):
        comptime if conforms_to(As[i], HtmlAttr):
            comptime if not downcast[As[i], HtmlAttr].is_static:
                return True
    return False


struct Attrs[*As: AnyType](
    AttrPack,
    Copyable where As.all_conforms_to[Copyable](),
    Deinitable where As.all_conforms_to[Deinitable](),
    Movable where As.all_conforms_to[Movable](),
):
    """Typed attribute pack: folds all static attrs into `.rodata` and rejects duplicates.
    """

    comptime folded_static_html = get_static_string[
        _validate_and_fold_attrs[*Self.As]()
    ]()
    comptime has_dynamic = _has_any_dynamic_attr[*Self.As]()

    var items: Tuple[*Self.As]

    def __init__(
        out self, var *items: *Self.As
    ) where Self.As.all_conforms_to[Movable]():
        _validate_attr_pack[*Self.As]()
        self.items = Tuple[*Self.As](*items^)

    @inline(.always)
    def write_dynamic_attrs(self, mut writer: Some[Writer]):
        comptime for i in range(Self.As.length):
            comptime assert conforms_to(Self.As[i], HtmlAttr)
            comptime if not downcast[Self.As[i], HtmlAttr].is_static:
                self.items[i].write_dynamic(writer)


def attrs[
    *As: AnyType
](var *items: *As) -> Attrs[*As] where As.all_conforms_to[Movable]():
    """Construct a compile-time validated attribute pack for an element."""
    return Attrs[*As](*items^)
