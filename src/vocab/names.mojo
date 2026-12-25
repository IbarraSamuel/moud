"""Pure-comptime HTML5 wire-name derivation, lookup, and WHATWG spec validators."""

from std.collections.string import Codepoint
from std.collections.string.string_span import get_static_string

from .._compat import EnumLike, ParameterList, __Enum


trait _WireWritable(Writable):
    """Internal marker for Layer 0 HTML5/SVG enums with custom wire-name `write_to`.
    """

    pass


@inline(.always)
def _is_ascii_lower(b: Byte) -> Bool:
    return Byte(ord("a")) <= b <= Byte(ord("z"))


@inline(.always)
def _is_ascii_upper(b: Byte) -> Bool:
    return Byte(ord("A")) <= b <= Byte(ord("Z"))


@inline(.always)
def _is_ascii_digit(b: Byte) -> Bool:
    return Byte(ord("0")) <= b <= Byte(ord("9"))


@inline(.always)
def _is_ascii_whitespace(b: Byte) -> Bool:
    return (
        b == Byte(ord(" "))
        or b == Byte(ord("\t"))
        or b == Byte(ord("\n"))
        or b == Byte(ord("\r"))
        or b == Byte(0x0C)
    )


def _normalize_wire_name(raw: StaticString) -> String:
    """Normalize a Mojo `enum` case name to its HTML5 wire spelling.

    - Strips a trailing `_` used to escape Mojo keywords (`class_` -> `class`,
      `for_` -> `for`, `var_` -> `var`, `del_` -> `del`, `async_` -> `async`).
    - Converts internal `_` to `-` (`aria_label` -> `aria-label`,
      `http_equiv` -> `http-equiv`, `datetime_local` -> `datetime-local`).
    """
    var bytes = raw.as_bytes()
    var n = len(bytes)
    if n > 0 and bytes[n - 1] == Byte(ord("_")):
        n -= 1

    var out = String(capacity_bytes=n)
    for i in range(n):
        var b = bytes[i]
        if b == Byte(ord("_")):
            out.write("-")
        else:
            out.write(Codepoint(b))
    return out^


def _matches_wire_name(candidate: StaticString, raw_case: StaticString) -> Bool:
    """Zero-allocation byte comparison of `candidate` against normalized `raw_case`.
    """
    var c_bytes = candidate.as_bytes()
    var r_bytes = raw_case.as_bytes()
    var r_len = len(r_bytes)
    if r_len > 0 and r_bytes[r_len - 1] == Byte(ord("_")):
        r_len -= 1

    if len(c_bytes) != r_len:
        return False

    for i in range(r_len):
        var rb = r_bytes[i]
        if rb == Byte(ord("_")):
            rb = Byte(ord("-"))
        if c_bytes[i] != rb:
            return False
    return True


def enum_wire_name_by_idx[E: EnumLike, case_idx: Int]() -> StaticString:
    """Return the compile-time `.rodata` HTML5 wire name for case `case_idx` of `E`.
    """
    comptime raw = StaticString(
        StringLiteral[ParameterList[E._enum_case_names]()[case_idx]]()
    )
    return get_static_string[_normalize_wire_name(raw)]()


def enum_wire_name[E: EnumLike, val: E]() -> StaticString:
    """Return the compile-time `.rodata` HTML5 wire name for compile-time enum value `val`.
    """
    return enum_wire_name_by_idx[E, val._get_enum_discriminant()]()


def enum_wire_name_runtime[E: EnumLike](discriminant: Int) -> StaticString:
    """Return the `.rodata` HTML5 wire name for a runtime enum discriminant."""
    comptime raw_names = ParameterList[E._enum_case_names]()
    comptime for i in range(raw_names.length):
        if discriminant == i:
            return enum_wire_name_by_idx[E, i]()
    return StaticString("")


@inline(.always)
def _ascii_to_lower(b: Byte) -> Byte:
    if _is_ascii_upper(b):
        return b + Byte(32)
    return b


def ascii_eq_ignore_case(a: StaticString, b: StaticString) -> Bool:
    """Return True if `a` and `b` are equal under ASCII case-insensitive comparison.
    """
    var ab = a.as_bytes()
    var bb = b.as_bytes()
    var n = len(ab)
    if n != len(bb):
        return False
    for i in range(n):
        if _ascii_to_lower(ab[i]) != _ascii_to_lower(bb[i]):
            return False
    return True


def lookup_enum_case_idx[E: EnumLike](name: StaticString) -> Optional[Int]:
    """Look up the discriminant index in `E` matching HTML5 wire name `name`."""
    comptime raw_names = ParameterList[E._enum_case_names]()
    comptime for i in range(raw_names.length):
        if _matches_wire_name(
            name, StaticString(StringLiteral[raw_names[i]]())
        ):
            return i
    return None


def lookup_enum_case[
    E: __Enum & Copyable & Deinitable
](name: StaticString) -> Optional[E]:
    """Look up an `enum` value in `E` matching HTML5 wire name `name`."""
    comptime raw_names = ParameterList[E._enum_case_names]()
    comptime for i in range(raw_names.length):
        if _matches_wire_name(
            name, StaticString(StringLiteral[raw_names[i]]())
        ):
            return E.__enum_init[i]()
    return None


def is_valid_custom_tag(name: StaticString) -> Bool:
    """Validate a WHATWG custom element name (Web Component).

    Rules:
    - Must start with an ASCII lowercase letter (`a`-`z`).
    - Must contain at least one `-`.
    - Subsequent ASCII characters must be lowercase letter, digit, `-`, `.`, or `_`.
    - Must not be one of the 8 WHATWG reserved hyphenated names.
    """
    var bytes = name.as_bytes()
    var n = len(bytes)
    if n < 2:
        return False

    if not _is_ascii_lower(bytes[0]):
        return False

    var has_hyphen = False
    for i in range(1, n):
        var b = bytes[i]
        if b == Byte(ord("-")):
            has_hyphen = True
        elif (
            _is_ascii_lower(b)
            or _is_ascii_digit(b)
            or b == Byte(ord("."))
            or b == Byte(ord("_"))
        ):
            continue
        else:
            return False

    if not has_hyphen:
        return False

    match name:
        case (
            "annotation-xml"
            | "color-profile"
            | "font-face"
            | "font-face-src"
            | "font-face-uri"
            | "font-face-format"
            | "font-face-name"
            | "missing-glyph"
        ):
            return False
        case _:
            return True


def is_valid_attr_name(name: StaticString) -> Bool:
    """Validate an HTML5 attribute name per WHATWG §13.1.2.3.

    Must be non-empty and contain no ASCII whitespace, C0/DEL control bytes,
    quotes (`"`, `'`), `>`, `/`, `=`, or `<`.
    """
    var bytes = name.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False

    for i in range(n):
        var b = bytes[i]
        if b <= Byte(0x20) or b == Byte(0x7F):
            return False
        if b == Byte(0xC2) and i + 1 < n:
            var nb = bytes[i + 1]
            if Byte(0x80) <= nb <= Byte(0x9F):
                return False
        if (
            b == Byte(ord('"'))
            or b == Byte(ord("'"))
            or b == Byte(ord(">"))
            or b == Byte(ord("<"))
            or b == Byte(ord("/"))
            or b == Byte(ord("="))
        ):
            return False
    return True


def is_valid_class_list(classes: StaticString) -> Bool:
    """Validate a static CSS class list (non-empty, non-whitespace, no C0/C1/DEL control chars).

    Allows modern CSS/Tailwind arbitrary syntax (e.g. `[&>svg]:w-4`,
    `before:content-['*']`); callers must HTML-escape attribute values via
    `comptime_escape_html`.
    """
    var bytes = classes.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False

    var has_non_space = False
    for i in range(n):
        var b = bytes[i]
        if b < Byte(0x20) or b == Byte(0x7F):
            return False
        if b == Byte(0xC2) and i + 1 < n:
            var nb = bytes[i + 1]
            if Byte(0x80) <= nb <= Byte(0x9F):
                return False
        if b != Byte(ord(" ")):
            has_non_space = True
    return has_non_space


def is_valid_html_comment(text: StaticString) -> Bool:
    """Validate HTML5 comment text per WHATWG §13.1.6.

    Rejects NUL bytes, `--` sequences (which cover `<!--`, `-->`, `--!>`),
    leading `>` or `->`, and trailing `-`.
    """
    var bytes = text.as_bytes()
    var n = len(bytes)
    if n == 0:
        return True

    if bytes[0] == Byte(ord(">")):
        return False
    if n >= 2 and bytes[0] == Byte(ord("-")) and bytes[1] == Byte(ord(">")):
        return False
    if bytes[n - 1] == Byte(ord("-")):
        return False

    for i in range(n):
        var b = bytes[i]
        if b == Byte(0):
            return False
        if b == Byte(ord("-")) and i + 1 < n and bytes[i + 1] == Byte(ord("-")):
            return False
    return True


def is_valid_id(id_val: StaticString) -> Bool:
    """Validate a static HTML `id` attribute (non-empty, no whitespace, quotes, or `<>`).
    """
    var bytes = id_val.as_bytes()
    var n = len(bytes)
    if n == 0:
        return False

    for i in range(n):
        var b = bytes[i]
        if b <= Byte(0x20) or b == Byte(0x7F):
            return False
        if (
            b == Byte(ord('"'))
            or b == Byte(ord("'"))
            or b == Byte(ord("<"))
            or b == Byte(ord(">"))
        ):
            return False
    return True


def is_valid_prefixed_attr(name: StaticString) -> Bool:
    """Return True if `name` is a valid `data-*`, `aria-*`, or `hx-*` attribute.
    """
    if not is_valid_attr_name(name):
        return False
    if name.startswith("data-") and name.byte_length() > 5:
        return True
    if name.startswith("aria-") and name.byte_length() > 5:
        return True
    if name.startswith("hx-") and name.byte_length() > 3:
        return True
    return False
