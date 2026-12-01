"""Strict, total, non-raising `comptime` Maud DSL lexer, validator, and IR compiler."""

from std.builtin.enum_like import EnumLike
from std.builtin.rebind import downcast
from std.reflection import reflect
from std.utils import StaticTuple

from ..core.escape import comptime_escape_html
from ..core.render import is_html_value_renderable
from ..vocab.attrs import BoolAttr, ValueAttr
from ..vocab.names import (
    is_valid_attr_name,
    is_valid_custom_tag,
    is_valid_prefixed_attr,
)
from ..vocab.tags import ContainerTag, Doctype, VoidTag
from .ir import (
    CompileError,
    CompileOutcome,
    CompiledHeader,
    ErrorKind,
    TemplateOp,
)


# ===-----------------------------------------------------------------------===#
# Compile-time struct reflection queries (non-raising, used during parsing)
# ===-----------------------------------------------------------------------===#


def _find_field_idx[T: AnyType](name: StaticString) -> Optional[Int]:
    comptime if not reflect[T].is_struct():
        return None
    comptime names = reflect[T].field_names()
    comptime for i in range(names.length):
        if comptime (names[i]) == name:
            return i
    return None


def _is_optional_type[T: AnyType]() -> Bool:
    return conforms_to(T, EnumLike) and (
        reflect[T].base_name() == "Optional"
        or reflect[T].base_name() == "OptionalReg"
    )


def _field_is_boolable[T: AnyType](idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == idx:
            return conforms_to(types[i], Boolable)
    return False


def _field_is_optional[T: AnyType](idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == idx:
            return _is_optional_type[types[i]]()
    return False


def _field_is_iterable[T: AnyType](idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == idx:
            return conforms_to(types[i], Iterable)
    return False


def _field_is_renderable[T: AnyType](idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == idx:
            return is_html_value_renderable[types[i]]()
    return False


def _field_is_struct[T: AnyType](idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == idx:
            return reflect[types[i]].is_struct()
    return False


def _find_nested_field_idx[
    T: AnyType
](parent_idx: Int, child_name: StaticString) -> Optional[Int]:
    comptime if not reflect[T].is_struct():
        return None
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == parent_idx:
            return _find_field_idx[types[i]](child_name)
    return None


def _nested_field_is_renderable[
    T: AnyType
](parent_idx: Int, child_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == parent_idx:
            return _field_is_renderable[types[i]](child_idx)
    return False


def _loop_elem_is_renderable[T: AnyType](list_field_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return is_html_value_renderable[ElemT]()
    return False


def _loop_elem_is_struct[T: AnyType](list_field_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return reflect[ElemT].is_struct()
    return False


def _find_loop_elem_field_idx[
    T: AnyType
](list_field_idx: Int, sub_name: StaticString) -> Optional[Int]:
    comptime if not reflect[T].is_struct():
        return None
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return _find_field_idx[ElemT](sub_name)
    return None


def _loop_elem_field_is_renderable[
    T: AnyType
](list_field_idx: Int, sub_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return _field_is_renderable[ElemT](sub_idx)
    return False


def _loop_elem_field_is_boolable[
    T: AnyType
](list_field_idx: Int, sub_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return _field_is_boolable[ElemT](sub_idx)
    return False


def _loop_elem_field_is_optional[
    T: AnyType
](list_field_idx: Int, sub_idx: Int) -> Bool:
    comptime if not reflect[T].is_struct():
        return False
    comptime types = reflect[T].field_types()
    comptime for i in range(types.length):
        if i == list_field_idx:
            comptime if conforms_to(types[i], Iterable):
                comptime ElemT = downcast[types[i], Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return _field_is_optional[ElemT](sub_idx)
    return False


# ===-----------------------------------------------------------------------===#
# Byte-level helpers for fast comptime lexing
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _is_ws(b: Byte) -> Bool:
    return (
        b == Byte(ord(" "))
        or b == Byte(ord("\t"))
        or b == Byte(ord("\n"))
        or b == Byte(ord("\r"))
    )


@inline(.always)
def _is_ident_start(b: Byte) -> Bool:
    return (
        (Byte(ord("a")) <= b <= Byte(ord("z")))
        or (Byte(ord("A")) <= b <= Byte(ord("Z")))
        or b == Byte(ord("_"))
    )


@inline(.always)
def _is_ident_char(b: Byte) -> Bool:
    return (
        _is_ident_start(b)
        or (Byte(ord("0")) <= b <= Byte(ord("9")))
        or b == Byte(ord("-"))
        or b == Byte(ord(":"))
    )


@inline(.always)
def _is_css_char(b: Byte) -> Bool:
    return (
        _is_ident_char(b)
        or b == Byte(ord("/"))
        or b == Byte(ord("["))
        or b == Byte(ord("]"))
    )


@inline(.always)
def _is_field_char(b: Byte) -> Bool:
    return _is_ident_start(b) or (Byte(ord("0")) <= b <= Byte(ord("9")))


def _escape_raw_text_static(text: String, is_script: Bool) -> String:
    """Guard static string literals inside `<script>` / `<style>` against `</` breakout.
    """
    var bytes = text.as_bytes()
    var n = len(bytes)
    var ptr = bytes.unsafe_ptr()
    var out = String(capacity_bytes=n)
    var i = 0
    while i < n:
        if (
            ptr[unsafe_offset=i] == Byte(ord("<"))
            and i + 1 < n
            and ptr[unsafe_offset=i + 1] == Byte(ord("/"))
        ):
            if is_script:
                out += "<\\/"
            else:
                out += "\\3c /"
            i += 2
        else:
            var b = ptr[unsafe_offset=i]
            out += StringSpan(
                unsafe_from_utf8=Span(unsafe_ptr=Pointer(to=b), length=1)
            )
            i += 1
    return out^


# ===-----------------------------------------------------------------------===#
# Comptime recursive-descent parser & IR builder
# ===-----------------------------------------------------------------------===#


comptime _max_nesting = 64


struct _DslCompiler[T: AnyType, is_positional: Bool, strict_attrs: Bool]:
    var src: StaticString
    var pos: Int
    var line: Int
    var col: Int
    var bytes: List[Byte]
    var ops: List[TemplateOp]
    var can_coalesce: Bool
    var slot_count: Int
    var depth: Int
    var in_loop: Bool
    var loop_var: StaticString
    var loop_field_idx: Int
    var raw_text_mode: Int  # 0 = normal, 1 = script, 2 = style
    var error: Optional[CompileError]

    def __init__(out self, src: StaticString):
        self.src = src
        self.pos = 0
        self.line = 1
        self.col = 1
        self.bytes = List[Byte]()
        self.ops = List[TemplateOp]()
        self.can_coalesce = False
        self.slot_count = 0
        self.depth = 0
        self.in_loop = False
        self.loop_var = StaticString("")
        self.loop_field_idx = -1
        self.raw_text_mode = 0
        self.error = None

    @inline(.always)
    def _len(self) -> Int:
        return self.src.byte_length()

    @inline(.always)
    def _eof(self) -> Bool:
        return self.pos >= self._len()

    @inline(.always)
    def _peek(self) -> Byte:
        return self.src.as_bytes().unsafe_ptr()[unsafe_offset=self.pos]

    @inline(.always)
    def _peek_at(self, offset: Int) -> Byte:
        return self.src.as_bytes().unsafe_ptr()[unsafe_offset=self.pos + offset]

    @inline(.always)
    def _advance(mut self) -> Byte:
        var b = self._peek()
        self.pos += 1
        if b == Byte(ord("\n")):
            self.line += 1
            self.col = 1
        else:
            self.col += 1
        return b

    @inline(.always)
    def _slice(self, start: Int, end: Int) -> StaticString:
        return StaticString(
            unsafe_from_utf8=Span(
                unsafe_ptr=self.src.as_bytes()
                .unsafe_ptr()
                .unsafe_offset(start),
                length=end - start,
            )
        )

    def _fail(
        mut self,
        kind: ErrorKind,
        line: Int,
        col: Int,
        var token: String,
        var hint: String,
    ):
        if self.error is None:
            self.error = CompileError(kind, line, col, token^, hint^)

    def _skip_ws_and_comments(mut self):
        while not self._eof():
            var b = self._peek()
            if _is_ws(b):
                _ = self._advance()
            elif (
                b == Byte(ord("/"))
                and self.pos + 1 < self._len()
                and self._peek_at(1) == Byte(ord("/"))
            ):
                while not self._eof() and self._peek() != Byte(ord("\n")):
                    _ = self._advance()
            else:
                break

    def _emit_static_bytes(mut self, text: StringSpan):
        var b_span = text.as_bytes()
        var n = len(b_span)
        if n == 0:
            return
        var start_off = len(self.bytes)
        var ptr = b_span.unsafe_ptr()
        for i in range(n):
            self.bytes.append(ptr[unsafe_offset=i])

        if self.can_coalesce and len(self.ops) > 0:
            var last_idx = len(self.ops) - 1
            if case .static_slice(prev_off, prev_len) = self.ops[last_idx]:
                if Int(prev_off) + Int(prev_len) == start_off:
                    self.ops[last_idx] = TemplateOp.static_slice(
                        prev_off, prev_len + UInt32(n)
                    )
                    return

        self.ops.append(TemplateOp.static_slice(UInt32(start_off), UInt32(n)))
        self.can_coalesce = True

    def _emit_rodata_only(mut self, text: StringSpan) -> Tuple[UInt32, UInt32]:
        """Append bytes to `.rodata` without emitting a `static_slice` op."""
        var b_span = text.as_bytes()
        var n = len(b_span)
        var start_off = len(self.bytes)
        var ptr = b_span.unsafe_ptr()
        for i in range(n):
            self.bytes.append(ptr[unsafe_offset=i])
        self.can_coalesce = False
        return (UInt32(start_off), UInt32(n))

    def _emit_op(mut self, op: TemplateOp):
        self.ops.append(op)
        self.can_coalesce = False

    def _read_ident(mut self) -> StaticString:
        var start = self.pos
        while not self._eof() and _is_ident_char(self._peek()):
            _ = self._advance()
        return self._slice(start, self.pos)

    def _read_css_token(mut self) -> StaticString:
        var start = self.pos
        while not self._eof() and _is_css_char(self._peek()):
            _ = self._advance()
        return self._slice(start, self.pos)

    def _read_field_ident(mut self) -> StaticString:
        var start = self.pos
        while not self._eof() and _is_field_char(self._peek()):
            _ = self._advance()
        return self._slice(start, self.pos)

    def _read_string_lit(mut self) -> Optional[String]:
        var start_line = self.line
        var start_col = self.col
        _ = self._advance()  # opening '"'
        var out = String()
        while not self._eof():
            var b = self._advance()
            if b == Byte(ord('"')):
                return out^
            if b == Byte(ord("\\")):
                if self._eof():
                    self._fail(
                        .unterminated_string,
                        start_line,
                        start_col,
                        String('"'),
                        String(
                            "Unterminated escape sequence in string literal."
                        ),
                    )
                    return None
                var esc = self._advance()
                match esc:
                    case 110:  # 'n'
                        out += "\n"
                    case 116:  # 't'
                        out += "\t"
                    case 114:  # 'r'
                        out += "\r"
                    case 34:  # '"'
                        out += '"'
                    case 92:  # '\\'
                        out += "\\"
                    case _:
                        var ch = esc
                        out += StringSpan(
                            unsafe_from_utf8=Span(
                                unsafe_ptr=Pointer(to=ch), length=1
                            )
                        )
            else:
                var ch = b
                out += StringSpan(
                    unsafe_from_utf8=Span(unsafe_ptr=Pointer(to=ch), length=1)
                )
        self._fail(
            .unterminated_string,
            start_line,
            start_col,
            String('"'),
            String("Unterminated string literal."),
        )
        return None

    def _parse_slot(mut self, is_raw: Bool):
        var start_line = self.line
        var start_col = self.col
        _ = self._advance()  # '{'
        self._skip_ws_and_comments()

        if self._eof():
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String("{"),
                String("Unclosed interpolation slot '{'."),
            )
            return

        if self._peek() == Byte(ord("}")):
            _ = self._advance()
            comptime if not Self.is_positional:
                self._fail(
                    .positional_slot_in_struct_template,
                    start_line,
                    start_col,
                    String("{}"),
                    String(
                        "Positional '{}' slot is not valid inside Template[T,"
                        " ...]; use a named field '{field}'."
                    ),
                )
                return
            self._emit_op(TemplateOp.arg_slot(UInt16(self.slot_count), is_raw))
            self.slot_count += 1
            return

        comptime if Self.is_positional:
            var bad = self._read_field_ident()
            self._fail(
                .named_slot_in_positional_template,
                start_line,
                start_col,
                String(bad),
                String(
                    "Named slot '{field}' is not valid in positional html[...];"
                    " use '{}' or Template[MyStruct, ...]."
                ),
            )
            return

        var f_line = self.line
        var f_col = self.col
        var first = self._read_field_ident()
        if first.byte_length() == 0:
            self._fail(
                .invalid_slot_syntax,
                f_line,
                f_col,
                String("{"),
                String("Expected field identifier inside '{...}'."),
            )
            return

        self._skip_ws_and_comments()
        var has_sub = False
        var second = StaticString("")
        if not self._eof() and self._peek() == Byte(ord(".")):
            _ = self._advance()
            self._skip_ws_and_comments()
            second = self._read_field_ident()
            if second.byte_length() == 0:
                self._fail(
                    .invalid_slot_syntax,
                    self.line,
                    self.col,
                    String("."),
                    String("Expected nested field name after '.'."),
                )
                return
            has_sub = True
            self._skip_ws_and_comments()

        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String(first),
                String("Expected '}' to close interpolation slot."),
            )
            return
        _ = self._advance()  # '}'

        # Check active loop variable first
        if self.in_loop and first == self.loop_var:
            if not has_sub:
                if not _loop_elem_is_renderable[Self.T](self.loop_field_idx):
                    self._fail(
                        .unrenderable_field,
                        f_line,
                        f_col,
                        String(first),
                        String(
                            "Loop element type does not conform to Render or"
                            " Writable."
                        ),
                    )
                    return
                self._emit_op(TemplateOp.loop_var_slot(is_raw))
                return
            else:
                if not _loop_elem_is_struct[Self.T](self.loop_field_idx):
                    self._fail(
                        .nested_field_not_struct,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String(
                            "Cannot access nested field on non-struct loop"
                            " element."
                        ),
                    )
                    return
                var sub_opt = _find_loop_elem_field_idx[Self.T](
                    self.loop_field_idx, second
                )
                guard case .Some(sub_idx) = sub_opt else:
                    self._fail(
                        .unknown_field,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String(
                            "Loop element struct has no field '", second, "'."
                        ),
                    )
                    return
                if not _loop_elem_field_is_renderable[Self.T](
                    self.loop_field_idx, sub_idx
                ):
                    self._fail(
                        .unrenderable_field,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String("Field does not conform to Render or Writable."),
                    )
                    return
                self._emit_op(
                    TemplateOp.loop_var_field_slot(UInt16(sub_idx), is_raw)
                )
                return

        # Resolve against root struct T
        var idx_opt = _find_field_idx[Self.T](first)
        guard case .Some(f_idx) = idx_opt else:
            self._fail(
                .unknown_field,
                f_line,
                f_col,
                String(first),
                String(
                    "Struct '",
                    reflect[Self.T].name(),
                    "' has no field '",
                    first,
                    "'.",
                ),
            )
            return

        if not has_sub:
            if not _field_is_renderable[Self.T](f_idx):
                self._fail(
                    .unrenderable_field,
                    f_line,
                    f_col,
                    String(first),
                    String(
                        "Field '",
                        first,
                        "' does not conform to Render or Writable.",
                    ),
                )
                return
            self._emit_op(TemplateOp.field_slot(UInt16(f_idx), is_raw))
        else:
            if not _field_is_struct[Self.T](f_idx):
                self._fail(
                    .nested_field_not_struct,
                    f_line,
                    f_col,
                    String(first, ".", second),
                    String("Field '", first, "' is not a struct."),
                )
                return
            var child_opt = _find_nested_field_idx[Self.T](f_idx, second)
            guard case .Some(c_idx) = child_opt else:
                self._fail(
                    .unknown_field,
                    f_line,
                    f_col,
                    String(first, ".", second),
                    String(
                        "Nested struct '",
                        first,
                        "' has no field '",
                        second,
                        "'.",
                    ),
                )
                return
            if not _nested_field_is_renderable[Self.T](f_idx, c_idx):
                self._fail(
                    .unrenderable_field,
                    f_line,
                    f_col,
                    String(first, ".", second),
                    String(
                        "Nested field '",
                        second,
                        "' does not conform to Render or Writable.",
                    ),
                )
                return
            self._emit_op(
                TemplateOp.nested_field_slot(
                    UInt16(f_idx), UInt16(c_idx), is_raw
                )
            )

    def _parse_cond_slot_field(
        mut self, attr_name: StaticString, is_bool_attr: Bool
    ):
        """Parse `{field}` or `{item.field}` for `attr?={slot}`."""
        var start_line = self.line
        var start_col = self.col
        if self._eof() or self._peek() != Byte(ord("{")):
            self._fail(
                .expected_lbrace,
                start_line,
                start_col,
                String(attr_name),
                String("Expected '{field}' after '?='."),
            )
            return
        _ = self._advance()  # '{'
        self._skip_ws_and_comments()
        var first = self._read_field_ident()
        self._skip_ws_and_comments()
        var has_sub = False
        var second = StaticString("")
        if not self._eof() and self._peek() == Byte(ord(".")):
            _ = self._advance()
            self._skip_ws_and_comments()
            second = self._read_field_ident()
            has_sub = True
            self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String(first),
                String("Expected '}' after conditional attribute field."),
            )
            return
        _ = self._advance()

        comptime if Self.is_positional:
            self._fail(
                .named_slot_in_positional_template,
                start_line,
                start_col,
                String(first),
                String(
                    "Conditional '?=' attributes require a struct Template[T,"
                    " ...]."
                ),
            )
            return

        if self.in_loop and first == self.loop_var and has_sub:
            var sub_opt = _find_loop_elem_field_idx[Self.T](
                self.loop_field_idx, second
            )
            guard case .Some(sub_idx) = sub_opt else:
                self._fail(
                    .unknown_field,
                    start_line,
                    start_col,
                    String(first, ".", second),
                    String("Loop element has no field '", second, "'."),
                )
                return
            if is_bool_attr:
                if not _loop_elem_field_is_boolable[Self.T](
                    self.loop_field_idx, sub_idx
                ):
                    self._fail(
                        .non_boolable_attr_field,
                        start_line,
                        start_col,
                        String(second),
                        String(
                            "Boolean attribute '?=' requires a Boolable field."
                        ),
                    )
                    return
                var off, ln = self._emit_rodata_only(String(" ", attr_name))
                self._emit_op(
                    TemplateOp.loop_bool_attr_slot(off, ln, UInt16(sub_idx))
                )
            else:
                if not _loop_elem_field_is_optional[Self.T](
                    self.loop_field_idx, sub_idx
                ):
                    self._fail(
                        .non_optional_attr_field,
                        start_line,
                        start_col,
                        String(second),
                        String(
                            "Optional value attribute '?=' requires an Optional"
                            " field."
                        ),
                    )
                    return
                var off, ln = self._emit_rodata_only(
                    String(" ", attr_name, '="')
                )
                self._emit_op(
                    TemplateOp.loop_opt_attr_slot(off, ln, UInt16(sub_idx))
                )
            return

        var idx_opt = _find_field_idx[Self.T](first)
        guard case .Some(f_idx) = idx_opt else:
            self._fail(
                .unknown_field,
                start_line,
                start_col,
                String(first),
                String(
                    "Struct '",
                    reflect[Self.T].name(),
                    "' has no field '",
                    first,
                    "'.",
                ),
            )
            return

        if is_bool_attr:
            if not _field_is_boolable[Self.T](f_idx):
                self._fail(
                    .non_boolable_attr_field,
                    start_line,
                    start_col,
                    String(first),
                    String(
                        "Boolean attribute '",
                        attr_name,
                        "?=' requires a Boolable field.",
                    ),
                )
                return
            var off, ln = self._emit_rodata_only(String(" ", attr_name))
            self._emit_op(TemplateOp.bool_attr_slot(off, ln, UInt16(f_idx)))
        else:
            if not _field_is_optional[Self.T](f_idx):
                self._fail(
                    .non_optional_attr_field,
                    start_line,
                    start_col,
                    String(first),
                    String(
                        "Optional value attribute '",
                        attr_name,
                        "?=' requires an Optional field.",
                    ),
                )
                return
            var off, ln = self._emit_rodata_only(String(" ", attr_name, '="'))
            self._emit_op(TemplateOp.opt_attr_slot(off, ln, UInt16(f_idx)))

    def _validate_attr_name(
        mut self, name: StaticString, line: Int, col: Int
    ) -> Tuple[Bool, Bool]:
        """Return `(ok, is_bool_attr)`. Rejects invalid or unknown attributes.
        """
        if not is_valid_attr_name(name):
            self._fail(
                .invalid_attr_name,
                line,
                col,
                String(name),
                String("Attribute name contains illegal HTML5 characters."),
            )
            return (False, False)
        if BoolAttr.from_name(name) is not None:
            return (True, True)
        if ValueAttr.from_name(name) is not None:
            return (True, False)
        if is_valid_prefixed_attr(name):
            return (True, False)
        comptime if Self.strict_attrs:
            self._fail(
                .unknown_attr,
                line,
                col,
                String(name),
                String(
                    "Unknown HTML5 attribute '",
                    name,
                    (
                        "'. Use a standard ValueAttr/BoolAttr, a"
                        " data-/aria-/hx- prefix, or set strict_attrs=False."
                    ),
                ),
            )
            return (False, False)
        return (True, False)

    def _parse_element(mut self):
        var start_line = self.line
        var start_col = self.col

        # Tag name (or implicit `div` when starting with `.` or `#`)
        var tag_name = StaticString("div")
        var b = self._peek()
        if b != Byte(ord(".")) and b != Byte(ord("#")):
            tag_name = self._read_ident()

        var is_void: Bool
        var is_raw_text_tag = 0
        if ContainerTag.from_name(tag_name) is not None:
            is_void = False
            if tag_name == "script":
                is_raw_text_tag = 1
            elif tag_name == "style":
                is_raw_text_tag = 2
        elif VoidTag.from_name(tag_name) is not None:
            is_void = True
        elif is_valid_custom_tag(tag_name):
            is_void = False
        else:
            self._fail(
                .unknown_tag,
                start_line,
                start_col,
                String(tag_name),
                String(
                    "Unknown HTML5 tag '",
                    tag_name,
                    (
                        "'. Must be a standard HTML5 tag or valid hyphenated"
                        " custom element."
                    ),
                ),
            )
            return

        # Parse CSS shorthand `.class` and `#id` selectors immediately after tag name
        var classes = List[StaticString]()
        var id_val = Optional[StaticString](None)
        while not self._eof():
            var ch = self._peek()
            if ch == Byte(ord(".")):
                _ = self._advance()
                var c_line = self.line
                var c_col = self.col
                var cls_tok = self._read_css_token()
                if cls_tok.byte_length() == 0:
                    self._fail(
                        .expected_ident,
                        c_line,
                        c_col,
                        String("."),
                        String("Expected CSS class name after '.'."),
                    )
                    return
                classes.append(cls_tok)
            elif ch == Byte(ord("#")):
                _ = self._advance()
                var i_line = self.line
                var i_col = self.col
                var id_tok = self._read_css_token()
                if id_tok.byte_length() == 0:
                    self._fail(
                        .expected_ident,
                        i_line,
                        i_col,
                        String("#"),
                        String("Expected id name after '#'."),
                    )
                    return
                if id_val is not None:
                    self._fail(
                        .duplicate_id_selector,
                        i_line,
                        i_col,
                        String("#", id_tok),
                        String("Multiple '#id' selectors on the same element."),
                    )
                    return
                id_val = id_tok
            else:
                break

        # Emit `<tag`
        self._emit_static_bytes(String("<", tag_name))

        var seen_attrs = List[StaticString]()
        if case .Some(id_s) = id_val:
            seen_attrs.append(StaticString("id"))
            self._emit_static_bytes(
                String(' id="', comptime_escape_html(id_s), '"')
            )

        # Defer flushing `.class` selectors until we check if static `class="..."` also appears
        var merged_static_classes = String()
        for ci in range(len(classes)):
            if ci > 0:
                merged_static_classes += " "
            merged_static_classes += comptime_escape_html(classes[ci])
        var classes_flushed = False

        # Parse attributes until `{` or `;`
        while True:
            self._skip_ws_and_comments()
            if self._eof():
                self._fail(
                    ErrorKind.expected_lbrace if not is_void else ErrorKind.expected_semicolon,
                    self.line,
                    self.col,
                    String(tag_name),
                    String(
                        "Unexpected end of template while parsing <",
                        tag_name,
                        ">.",
                    ),
                )
                return

            var next_b = self._peek()
            if next_b == Byte(ord("{")) or next_b == Byte(ord(";")):
                break

            var a_line = self.line
            var a_col = self.col
            var attr_name = self._read_ident()
            if attr_name.byte_length() == 0:
                self._fail(
                    .unexpected_token,
                    a_line,
                    a_col,
                    String(self._slice(self.pos, self.pos + 1)),
                    String(
                        "Expected attribute name, '{', or ';' inside <",
                        tag_name,
                        ">.",
                    ),
                )
                return

            var ok, is_bool_attr = self._validate_attr_name(
                attr_name, a_line, a_col
            )
            if not ok:
                return

            # Duplicate attribute check (allow `.cls` + static `class="..."` merging)
            var is_class_merge = (
                attr_name == "class"
                and not classes_flushed
                and len(classes) > 0
            )
            for si in range(len(seen_attrs)):
                if seen_attrs[si] == attr_name:
                    self._fail(
                        .duplicate_attr,
                        a_line,
                        a_col,
                        String(attr_name),
                        String(
                            "Duplicate attribute '",
                            attr_name,
                            "' on <",
                            tag_name,
                            ">.",
                        ),
                    )
                    return

            self._skip_ws_and_comments()
            if not self._eof() and self._peek() == Byte(ord("=")):
                _ = self._advance()
                self._skip_ws_and_comments()
                if self._eof():
                    self._fail(
                        .expected_attr_value,
                        a_line,
                        a_col,
                        String(attr_name),
                        String("Expected attribute value after '='."),
                    )
                    return
                if self._peek() == Byte(ord('"')):
                    var lit_opt = self._read_string_lit()
                    guard case .Some(lit) = lit_opt else:
                        return
                    if is_class_merge:
                        if lit.byte_length() > 0:
                            merged_static_classes += " "
                            merged_static_classes += comptime_escape_html(lit)
                        self._emit_static_bytes(
                            String(' class="', merged_static_classes, '"')
                        )
                        classes_flushed = True
                        seen_attrs.append(attr_name)
                    else:
                        if not classes_flushed and len(classes) > 0:
                            self._emit_static_bytes(
                                String(' class="', merged_static_classes, '"')
                            )
                            classes_flushed = True
                            seen_attrs.append(StaticString("class"))
                        seen_attrs.append(attr_name)
                        self._emit_static_bytes(
                            String(
                                " ",
                                attr_name,
                                '="',
                                comptime_escape_html(lit),
                                '"',
                            )
                        )
                elif self._peek() == Byte(ord("{")):
                    if is_class_merge:
                        self._fail(
                            .duplicate_attr,
                            a_line,
                            a_col,
                            String("class"),
                            String(
                                (
                                    "Cannot combine static '.class' selector"
                                    " with dynamic 'class={...}' on <"
                                ),
                                tag_name,
                                ">.",
                            ),
                        )
                        return
                    if not classes_flushed and len(classes) > 0:
                        self._emit_static_bytes(
                            String(' class="', merged_static_classes, '"')
                        )
                        classes_flushed = True
                        seen_attrs.append(StaticString("class"))
                    seen_attrs.append(attr_name)
                    self._emit_static_bytes(String(" ", attr_name, '="'))
                    self._parse_slot(is_raw=False)
                    if self.error is not None:
                        return
                    self._emit_static_bytes(StaticString('"'))
                else:
                    self._fail(
                        .expected_attr_value,
                        self.line,
                        self.col,
                        String(attr_name),
                        String(
                            "Expected string literal or '{slot}' after '",
                            attr_name,
                            "='.",
                        ),
                    )
                    return
            elif (
                not self._eof()
                and self._peek() == Byte(ord("?"))
                and self.pos + 1 < self._len()
                and self._peek_at(1) == Byte(ord("="))
            ):
                _ = self._advance()  # '?'
                _ = self._advance()  # '='
                self._skip_ws_and_comments()
                if is_class_merge:
                    self._fail(
                        .duplicate_attr,
                        a_line,
                        a_col,
                        String("class"),
                        String(
                            "Cannot combine '.class' selector with conditional"
                            " 'class?={...}'."
                        ),
                    )
                    return
                if not classes_flushed and len(classes) > 0:
                    self._emit_static_bytes(
                        String(' class="', merged_static_classes, '"')
                    )
                    classes_flushed = True
                    seen_attrs.append(StaticString("class"))
                seen_attrs.append(attr_name)
                self._parse_cond_slot_field(attr_name, is_bool_attr)
                if self.error is not None:
                    return
            else:
                # Bare boolean attribute (`disabled`, `required`, ...)
                comptime if Self.strict_attrs:
                    if not is_bool_attr:
                        self._fail(
                            .expected_attr_value,
                            a_line,
                            a_col,
                            String(attr_name),
                            String(
                                "Attribute '",
                                attr_name,
                                (
                                    "' is not a boolean attribute; expected"
                                    " '=\"...\"' or '={slot}'."
                                ),
                            ),
                        )
                        return
                if not classes_flushed and len(classes) > 0:
                    self._emit_static_bytes(
                        String(' class="', merged_static_classes, '"')
                    )
                    classes_flushed = True
                    seen_attrs.append(StaticString("class"))
                seen_attrs.append(attr_name)
                self._emit_static_bytes(String(" ", attr_name))

        # Flush any remaining `.class` selectors before closing `>`
        if not classes_flushed and len(classes) > 0:
            self._emit_static_bytes(
                String(' class="', merged_static_classes, '"')
            )

        self._emit_static_bytes(StaticString(">"))

        var term = self._peek()
        if is_void:
            if term == Byte(ord("{")):
                self._fail(
                    .void_tag_with_children,
                    self.line,
                    self.col,
                    String(tag_name),
                    String(
                        "Void HTML5 tag <",
                        tag_name,
                        "> cannot have a '{ ... }' body; end it with ';'.",
                    ),
                )
                return
            _ = self._advance()  # ';'
            return

        if term == Byte(ord(";")):
            self._fail(
                .container_tag_missing_body,
                self.line,
                self.col,
                String(tag_name),
                String(
                    "Container HTML5 tag <",
                    tag_name,
                    "> requires a '{ ... }' body (not ';').",
                ),
            )
            return

        _ = self._advance()  # '{'
        self.depth += 1
        if self.depth > _max_nesting:
            self._fail(
                .max_nesting_exceeded,
                self.line,
                self.col,
                String(tag_name),
                String("Template nesting depth exceeded limit of 64."),
            )
            return

        var prev_raw_mode = self.raw_text_mode
        if is_raw_text_tag != 0:
            self.raw_text_mode = is_raw_text_tag

        self._parse_nodes(stop_at_rbrace=True)
        self.raw_text_mode = prev_raw_mode
        self.depth -= 1
        if self.error is not None:
            return

        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String(tag_name),
                String("Unclosed '{' for <", tag_name, ">."),
            )
            return
        _ = self._advance()  # '}'
        self._emit_static_bytes(String("</", tag_name, ">"))

    def _parse_directive(mut self):
        var start_line = self.line
        var start_col = self.col
        _ = self._advance()  # '@'
        var kw = self._read_ident()

        if kw == "doctype":
            self._skip_ws_and_comments()
            if self._eof() or self._peek() != Byte(ord(";")):
                self._fail(
                    .expected_semicolon,
                    self.line,
                    self.col,
                    String("@doctype"),
                    String("Expected ';' after '@doctype'."),
                )
                return
            _ = self._advance()
            self._emit_static_bytes(Doctype.wire_bytes[.html5]())
            return

        if kw == "raw":
            self._skip_ws_and_comments()
            if self._eof():
                self._fail(
                    .unexpected_token,
                    start_line,
                    start_col,
                    String("@raw"),
                    String("Expected string literal or '{slot}' after '@raw'."),
                )
                return
            if self._peek() == Byte(ord('"')):
                var lit_opt = self._read_string_lit()
                guard case .Some(lit) = lit_opt else:
                    return
                self._emit_static_bytes(lit)
                return
            if self._peek() == Byte(ord("{")):
                self._parse_slot(is_raw=True)
                return
            self._fail(
                .unexpected_token,
                self.line,
                self.col,
                String("@raw"),
                String("Expected string literal or '{slot}' after '@raw'."),
            )
            return

        if kw == "if":
            comptime if Self.is_positional:
                self._fail(
                    .named_slot_in_positional_template,
                    start_line,
                    start_col,
                    String("@if"),
                    String(
                        "'@if' is only supported in struct Template[T, ...]."
                    ),
                )
                return
            self._skip_ws_and_comments()
            var f_line = self.line
            var f_col = self.col
            var first = self._read_field_ident()
            if first.byte_length() == 0:
                self._fail(
                    .expected_ident,
                    f_line,
                    f_col,
                    String("@if"),
                    String("Expected field name after '@if'."),
                )
                return
            self._skip_ws_and_comments()
            var is_loop_cond = False
            var cond_idx: Int
            if not self._eof() and self._peek() == Byte(ord(".")):
                _ = self._advance()
                self._skip_ws_and_comments()
                var second = self._read_field_ident()
                if not self.in_loop or first != self.loop_var:
                    self._fail(
                        .unknown_field,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String(
                            "'@if a.b' is supported on the active loop variable"
                            " inside '@for'."
                        ),
                    )
                    return
                var sub_opt = _find_loop_elem_field_idx[Self.T](
                    self.loop_field_idx, second
                )
                guard case .Some(sub_idx) = sub_opt else:
                    self._fail(
                        .unknown_field,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String("Loop element has no field '", second, "'."),
                    )
                    return
                if not _loop_elem_field_is_boolable[Self.T](
                    self.loop_field_idx, sub_idx
                ):
                    self._fail(
                        .non_boolable_if_field,
                        f_line,
                        f_col,
                        String(first, ".", second),
                        String(
                            "'@if' condition field must conform to Boolable."
                        ),
                    )
                    return
                is_loop_cond = True
                cond_idx = sub_idx
            else:
                var idx_opt = _find_field_idx[Self.T](first)
                guard case .Some(f_idx) = idx_opt else:
                    self._fail(
                        .unknown_field,
                        f_line,
                        f_col,
                        String(first),
                        String(
                            "Struct '",
                            reflect[Self.T].name(),
                            "' has no field '",
                            first,
                            "'.",
                        ),
                    )
                    return
                if not _field_is_boolable[Self.T](f_idx):
                    self._fail(
                        .non_boolable_if_field,
                        f_line,
                        f_col,
                        String(first),
                        String(
                            "'@if ",
                            first,
                            "' requires field '",
                            first,
                            "' to conform to Boolable.",
                        ),
                    )
                    return
                cond_idx = f_idx

            self._skip_ws_and_comments()
            if self._eof() or self._peek() != Byte(ord("{")):
                self._fail(
                    .expected_lbrace,
                    self.line,
                    self.col,
                    String("@if"),
                    String("Expected '{' to open '@if' body."),
                )
                return
            _ = self._advance()  # '{'

            # Reserve placeholder op for if_block
            var op_pos = len(self.ops)
            self._emit_op(TemplateOp.if_block(0, 0, 0, 0, 0))
            var then_start = len(self.ops)
            self.can_coalesce = False
            self._parse_nodes(stop_at_rbrace=True)
            if self.error is not None:
                return
            if self._eof() or self._peek() != Byte(ord("}")):
                self._fail(
                    .unclosed_brace,
                    start_line,
                    start_col,
                    String("@if"),
                    String("Unclosed '{' in '@if' body."),
                )
                return
            _ = self._advance()  # '}'
            var then_end = len(self.ops)
            var else_start = then_end
            var else_end = then_end

            # Optional `@else { ... }`
            var saved_pos = self.pos
            var saved_line = self.line
            var saved_col = self.col
            self._skip_ws_and_comments()
            if not self._eof() and self._peek() == Byte(ord("@")):
                _ = self._advance()
                var maybe_else = self._read_ident()
                if maybe_else == "else":
                    self._skip_ws_and_comments()
                    if self._eof() or self._peek() != Byte(ord("{")):
                        self._fail(
                            .expected_lbrace,
                            self.line,
                            self.col,
                            String("@else"),
                            String("Expected '{' after '@else'."),
                        )
                        return
                    _ = self._advance()
                    self.can_coalesce = False
                    self._parse_nodes(stop_at_rbrace=True)
                    if self.error is not None:
                        return
                    if self._eof() or self._peek() != Byte(ord("}")):
                        self._fail(
                            .unclosed_brace,
                            self.line,
                            self.col,
                            String("@else"),
                            String("Unclosed '{' in '@else' body."),
                        )
                        return
                    _ = self._advance()
                    else_end = len(self.ops)
                else:
                    self.pos = saved_pos
                    self.line = saved_line
                    self.col = saved_col
            else:
                self.pos = saved_pos
                self.line = saved_line
                self.col = saved_col

            if is_loop_cond:
                self.ops[op_pos] = TemplateOp.loop_if_block(
                    UInt16(cond_idx),
                    UInt16(then_start),
                    UInt16(then_end),
                    UInt16(else_start),
                    UInt16(else_end),
                )
            else:
                self.ops[op_pos] = TemplateOp.if_block(
                    UInt16(cond_idx),
                    UInt16(then_start),
                    UInt16(then_end),
                    UInt16(else_start),
                    UInt16(else_end),
                )
            self.can_coalesce = False
            return

        if kw == "for":
            comptime if Self.is_positional:
                self._fail(
                    .named_slot_in_positional_template,
                    start_line,
                    start_col,
                    String("@for"),
                    String(
                        "'@for' is only supported in struct Template[T, ...]."
                    ),
                )
                return
            if self.in_loop:
                self._fail(
                    .nested_for_not_supported,
                    start_line,
                    start_col,
                    String("@for"),
                    String(
                        "Nested '@for' loops are not supported in a single"
                        " template; compose a child Render struct instead."
                    ),
                )
                return
            self._skip_ws_and_comments()
            var var_name = self._read_field_ident()
            if var_name.byte_length() == 0:
                self._fail(
                    .expected_ident,
                    self.line,
                    self.col,
                    String("@for"),
                    String("Expected loop variable name after '@for'."),
                )
                return
            self._skip_ws_and_comments()
            var in_kw = self._read_ident()
            if in_kw != "in":
                self._fail(
                    .expected_in_keyword,
                    self.line,
                    self.col,
                    String(in_kw),
                    String("Expected 'in' keyword in '@for var in field'."),
                )
                return
            self._skip_ws_and_comments()
            var list_line = self.line
            var list_col = self.col
            var list_field = self._read_field_ident()
            if list_field.byte_length() == 0:
                self._fail(
                    .expected_ident,
                    list_line,
                    list_col,
                    String("in"),
                    String("Expected iterable struct field name after 'in'."),
                )
                return
            var idx_opt = _find_field_idx[Self.T](list_field)
            guard case .Some(f_idx) = idx_opt else:
                self._fail(
                    .unknown_field,
                    list_line,
                    list_col,
                    String(list_field),
                    String(
                        "Struct '",
                        reflect[Self.T].name(),
                        "' has no field '",
                        list_field,
                        "'.",
                    ),
                )
                return
            if not _field_is_iterable[Self.T](f_idx):
                self._fail(
                    .non_iterable_for_field,
                    list_line,
                    list_col,
                    String(list_field),
                    String(
                        "Field '",
                        list_field,
                        "' does not conform to Iterable.",
                    ),
                )
                return

            self._skip_ws_and_comments()
            if self._eof() or self._peek() != Byte(ord("{")):
                self._fail(
                    .expected_lbrace,
                    self.line,
                    self.col,
                    String("@for"),
                    String("Expected '{' to open '@for' body."),
                )
                return
            _ = self._advance()

            var op_pos = len(self.ops)
            self._emit_op(TemplateOp.for_block(0, 0, 0))
            var body_start = len(self.ops)
            self.can_coalesce = False

            self.in_loop = True
            self.loop_var = var_name
            self.loop_field_idx = f_idx
            self._parse_nodes(stop_at_rbrace=True)
            self.in_loop = False
            self.loop_var = StaticString("")
            self.loop_field_idx = -1

            if self.error is not None:
                return
            if self._eof() or self._peek() != Byte(ord("}")):
                self._fail(
                    .unclosed_brace,
                    start_line,
                    start_col,
                    String("@for"),
                    String("Unclosed '{' in '@for' body."),
                )
                return
            _ = self._advance()
            var body_end = len(self.ops)
            self.ops[op_pos] = TemplateOp.for_block(
                UInt16(f_idx), UInt16(body_start), UInt16(body_end)
            )
            self.can_coalesce = False
            return

        self._fail(
            .unexpected_token,
            start_line,
            start_col,
            String("@", kw),
            String(
                "Unknown directive '@",
                kw,
                "'. Supported: @doctype, @raw, @if, @else, @for.",
            ),
        )

    def _parse_nodes(mut self, stop_at_rbrace: Bool):
        while True:
            self._skip_ws_and_comments()
            if self.error is not None or self._eof():
                return

            var b = self._peek()
            if b == Byte(ord("}")):
                if stop_at_rbrace:
                    return
                self._fail(
                    .unexpected_rbrace,
                    self.line,
                    self.col,
                    String("}"),
                    String("Unexpected '}' with no matching opening '{'."),
                )
                return

            if b == Byte(ord('"')):
                var lit_opt = self._read_string_lit()
                guard case .Some(lit) = lit_opt else:
                    return
                if self.raw_text_mode == 1:
                    self._emit_static_bytes(
                        _escape_raw_text_static(lit, is_script=True)
                    )
                elif self.raw_text_mode == 2:
                    self._emit_static_bytes(
                        _escape_raw_text_static(lit, is_script=False)
                    )
                else:
                    self._emit_static_bytes(comptime_escape_html(lit))
            elif b == Byte(ord("{")):
                self._parse_slot(is_raw=False)
            elif b == Byte(ord("@")):
                self._parse_directive()
            elif (
                _is_ident_start(b) or b == Byte(ord(".")) or b == Byte(ord("#"))
            ):
                self._parse_element()
            else:
                self._fail(
                    .unexpected_token,
                    self.line,
                    self.col,
                    String(self._slice(self.pos, self.pos + 1)),
                    String(
                        "Unexpected character in template; expected tag, string"
                        " literal, '{slot}', or '@directive'."
                    ),
                )
                return

    def run(mut self):
        self._parse_nodes(stop_at_rbrace=False)


# ===-----------------------------------------------------------------------===#
# Two-pass comptime compiler entry points
# ===-----------------------------------------------------------------------===#


def compile_measure[
    T: AnyType, dsl: StaticString, is_positional: Bool, strict_attrs: Bool
]() -> CompileOutcome:
    """Pass 1: strictly validate `dsl` and return exact `.rodata` & op sizes or `CompileError`.
    """
    var compiler = _DslCompiler[T, is_positional, strict_attrs](dsl)
    compiler.run()
    if case .Some(err) = compiler.error:
        return CompileOutcome.err(err.copy())
    return CompileOutcome.ok(
        CompiledHeader(
            byte_len=len(compiler.bytes),
            op_count=len(compiler.ops),
            slot_count=compiler.slot_count,
        )
    )


def compile_emit_bytes[
    T: AnyType,
    dsl: StaticString,
    is_positional: Bool,
    strict_attrs: Bool,
    buf_len: Int,
]() -> StaticTuple[Byte, buf_len]:
    """Pass 2a: emit baked `.rodata` byte array."""
    var compiler = _DslCompiler[T, is_positional, strict_attrs](dsl)
    compiler.run()
    var out = StaticTuple[Byte, buf_len](fill=0)
    for i in range(len(compiler.bytes)):
        out[i] = compiler.bytes[i]
    return out


def compile_emit_ops[
    T: AnyType,
    dsl: StaticString,
    is_positional: Bool,
    strict_attrs: Bool,
    arr_len: Int,
]() -> StaticTuple[TemplateOp, arr_len]:
    """Pass 2b: emit compile-time `TemplateOp` sequence."""
    var compiler = _DslCompiler[T, is_positional, strict_attrs](dsl)
    compiler.run()
    var out = StaticTuple[TemplateOp, arr_len](
        fill=TemplateOp.static_slice(0, 0)
    )
    for i in range(len(compiler.ops)):
        out[i] = compiler.ops[i]
    return out
