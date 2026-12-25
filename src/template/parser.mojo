"""Strict, total, non-raising `comptime` Maud DSL lexer, validator, and IR compiler."""

from std.reflection import reflect
from std.utils import StaticTuple

from .._compat import (
    EnumLike,
    ParameterList,
    TypeList,
    __TupleLike,
    downcast,
    is_optional_type,
)
from ..core import (
    Render,
    _RefVisit,
    comptime_escape_html,
    comptime_escape_raw_text,
)
from ..vocab import (
    BoolAttr,
    ContainerTag,
    Doctype,
    SvgAttr,
    SvgTag,
    ValueAttr,
    VoidTag,
    ascii_eq_ignore_case,
    is_valid_attr_name,
    is_valid_custom_tag,
    is_valid_prefixed_attr,
)
from .ir import (
    CompileError,
    CompileOutcome,
    CompiledHeader,
    CompiledPlan,
    ErrorKind,
    FieldPath,
    SlotMode,
    TemplateOp,
)


# ===-----------------------------------------------------------------------===#
# Compile-time type & scope reflection queries (total, non-raising, safe)
# ===-----------------------------------------------------------------------===#

comptime _q_is_nav_struct = 0
comptime _q_find_field = 1
comptime _q_is_boolable = 2
comptime _q_is_optional = 3
comptime _q_is_iterable = 4
comptime _q_is_slot_renderable = 5
comptime _q_is_enum_like = 6
comptime _q_find_enum_case = 7
comptime _q_enum_case_arity = 8
comptime _q_enum_case_name = 9

comptime _slot_err_none = 0
comptime _slot_err_render_in_attr = 1
comptime _slot_err_collection = 2
comptime _slot_err_unrenderable = 3


@fieldwise_init
struct _TypeQueryResult(TrivialRegisterPassable):
    var flag: Bool
    var flag2: Bool
    var int_val: Int
    var text_val: StaticString

    @staticmethod
    def empty() -> Self:
        return Self(False, False, -1, StaticString(""))


@fieldwise_init
struct _ScopeStep(TrivialRegisterPassable):
    """Describes one active `@for` or `@match` binding frame during parsing."""

    var kind: UInt8  # 0 = unused, 1 = @for element, 2 = @match payload
    var base_path: FieldPath
    var case_idx: UInt16


def _is_optional_type[T: AnyType]() -> Bool:
    return is_optional_type[T]()


def _is_disallowed_collection[T: AnyType]() -> Bool:
    comptime if reflect[T].is_struct():
        comptime base = reflect[T].base_name()
        return (
            base == "List"
            or base == "Array"
            or base == "Dict"
            or base == "Span"
            or base == "Set"
            or base == "Deque"
        )
    else:
        return False


def _is_navigable_struct[T: AnyType]() -> Bool:
    """True only for user structs whose fields may be dot-navigated in DSL paths.
    """
    comptime if not reflect[T].is_struct():
        return False
    else:
        comptime if conforms_to(T, EnumLike) or conforms_to(T, __TupleLike):
            return False
        else:
            comptime base = reflect[T].base_name()
            return not (
                base == "SIMD"
                or base == "Int"
                or base == "UInt"
                or base == "Bool"
                or base == "NoneType"
                or base == "String"
                or base == "StringSpan"
                or base == "StaticString"
                or base == "StringLiteral"
                or base == "IntLiteral"
                or base == "FloatLiteral"
                or base == "List"
                or base == "Span"
                or base == "Array"
                or base == "Dict"
                or base == "Set"
                or base == "Tuple"
                or base == "StaticTuple"
                or base == "Variant"
                or base == "Pointer"
                or base == "Allocation"
                or base == "ThinAllocation"
                or base == "Markup"
                or base == "PreEscaped"
                or base == "Element"
                or base == "VoidElement"
                or base == "CustomElement"
                or base == "SvgElement"
                or base == "Fragment"
                or base == "When"
                or base == "Each"
                or base == "EachEl"
                or base == "EachStream"
                or base == "StreamNode"
                or base == "Borrow"
                or base == "DoctypeNode"
                or base == "EmptyNode"
                or base == "CommentNode"
                or base == "BoundTemplate"
                or base == "BorrowedTemplate"
                or base == "PositionalTemplate"
                or base == "TableView"
                or base == "Attrs"
                or base == "NoAttrs"
                or base == "DynClasses"
            )


def _is_enum_payload_renderable[E: EnumLike, attr_only: Bool]() -> Bool:
    comptime if E._enum_has_no_payloads:
        return True
    else:
        comptime CaseTypes = TypeList[Trait=AnyType, E._enum_case_types]()
        comptime for ci in range(CaseTypes.length):
            comptime CT = CaseTypes[ci]
            comptime if conforms_to(CT, __TupleLike):
                comptime Elts = TypeList[
                    Trait=AnyType, downcast[CT, __TupleLike].__element_types
                ]()
                comptime for j in range(Elts.length):
                    comptime if attr_only:
                        if not _type_is_attr_renderable[Elts[j]]():
                            return False
                    else:
                        if not _type_is_text_renderable[Elts[j]]():
                            return False
            else:
                return False
        return True


def _type_is_attr_renderable[T: AnyType]() -> Bool:
    """True iff `T` can safely be escaped into an HTML attribute value."""
    comptime if conforms_to(T, Render):
        return False
    elif _is_optional_type[T]():
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[T, EnumLike]._enum_case_types
        ]()[1]
        comptime if conforms_to(SomeTuple, __TupleLike):
            comptime Inner = TypeList[
                Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
            ]()
            comptime if Inner.length == 1:
                return _type_is_attr_renderable[Inner[0]]()
            else:
                return False
        else:
            return False
    elif _is_disallowed_collection[T]():
        return False
    elif conforms_to(T, Writable):
        return True
    elif conforms_to(T, EnumLike):
        return _is_enum_payload_renderable[
            downcast[T, EnumLike], attr_only=True
        ]()
    else:
        return False


def _type_is_text_renderable[T: AnyType]() -> Bool:
    """True iff `T` can render into HTML body text (Render / Optional / EnumLike / Writable).
    """
    comptime if conforms_to(T, Render):
        return True
    elif _is_optional_type[T]():
        comptime SomeTuple = TypeList[
            Trait=AnyType, downcast[T, EnumLike]._enum_case_types
        ]()[1]
        comptime if conforms_to(SomeTuple, __TupleLike):
            comptime Inner = TypeList[
                Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
            ]()
            comptime if Inner.length == 1:
                return _type_is_text_renderable[Inner[0]]()
            else:
                return False
        else:
            return False
    elif _is_disallowed_collection[T]():
        return False
    elif conforms_to(T, EnumLike):
        return _is_enum_payload_renderable[
            downcast[T, EnumLike], attr_only=False
        ]()
    elif conforms_to(T, Writable):
        return True
    else:
        return False


def _type_is_for_iterable[T: AnyType]() -> Bool:
    comptime if conforms_to(T, _RefVisit) or conforms_to(T, Iterable):
        return True
    else:
        return False


def _eval_on_type[
    T: AnyType
](q: Int, name: StaticString, arg_int: Int) -> _TypeQueryResult:
    if q == _q_is_nav_struct:
        comptime if _is_navigable_struct[T]():
            return _TypeQueryResult(True, False, 0, reflect[T].name())
        else:
            comptime if reflect[T].is_struct():
                return _TypeQueryResult(False, False, 0, reflect[T].name())
            else:
                return _TypeQueryResult(
                    False, False, 0, StaticString("<non-struct>")
                )

    if q == _q_find_field:
        comptime if _is_navigable_struct[T]():
            comptime names = reflect[T].field_names()
            comptime for i in range(names.length):
                if comptime (names[i]) == name:
                    return _TypeQueryResult(True, False, i, reflect[T].name())
            return _TypeQueryResult(False, False, -1, reflect[T].name())
        else:
            comptime if reflect[T].is_struct():
                return _TypeQueryResult(False, False, -1, reflect[T].name())
            else:
                return _TypeQueryResult(
                    False, False, -1, StaticString("<non-struct>")
                )

    if q == _q_is_boolable:
        return _TypeQueryResult(
            conforms_to(T, Boolable), False, 0, StaticString("")
        )

    if q == _q_is_optional:
        comptime if _is_optional_type[T]():
            comptime SomeTuple = TypeList[
                Trait=AnyType, downcast[T, EnumLike]._enum_case_types
            ]()[1]
            comptime if conforms_to(SomeTuple, __TupleLike):
                comptime Inner = TypeList[
                    Trait=AnyType,
                    downcast[SomeTuple, __TupleLike].__element_types,
                ]()
                comptime if Inner.length == 1:
                    var attr_ok = _type_is_attr_renderable[Inner[0]]()
                    return _TypeQueryResult(
                        True, attr_ok, 1 if attr_ok else 0, StaticString("")
                    )
                else:
                    return _TypeQueryResult(True, False, 0, StaticString(""))
            else:
                return _TypeQueryResult(True, False, 0, StaticString(""))
        else:
            return _TypeQueryResult(False, False, 0, StaticString(""))

    if q == _q_is_iterable:
        return _TypeQueryResult(
            _type_is_for_iterable[T](), False, 0, StaticString("")
        )

    if q == _q_is_slot_renderable:
        # arg_int encodes SlotMode discriminant:
        # 0=html_text, 1=html_attr, 2=raw_html, 3=raw_script, 4=raw_style
        if arg_int == 1:  # html_attr
            comptime if conforms_to(T, Render):
                return _TypeQueryResult(
                    False, False, _slot_err_render_in_attr, StaticString("")
                )
            elif _is_disallowed_collection[T]():
                return _TypeQueryResult(
                    False, False, _slot_err_collection, StaticString("")
                )
            elif _type_is_attr_renderable[T]():
                return _TypeQueryResult(
                    True, False, _slot_err_none, StaticString("")
                )
            else:
                return _TypeQueryResult(
                    False, False, _slot_err_unrenderable, StaticString("")
                )
        else:
            comptime if _is_disallowed_collection[T]():
                return _TypeQueryResult(
                    False, False, _slot_err_collection, StaticString("")
                )
            elif _type_is_text_renderable[T]():
                return _TypeQueryResult(
                    True, False, _slot_err_none, StaticString("")
                )
            else:
                return _TypeQueryResult(
                    False, False, _slot_err_unrenderable, StaticString("")
                )

    if q == _q_is_enum_like:
        comptime if conforms_to(T, EnumLike):
            comptime E = downcast[T, EnumLike]
            comptime names = ParameterList[E._enum_case_names]()
            return _TypeQueryResult(
                True, E._enum_is_exhaustive, names.length, reflect[T].name()
            )
        else:
            return _TypeQueryResult(False, False, 0, StaticString(""))

    if q == _q_find_enum_case:
        comptime if conforms_to(T, EnumLike):
            comptime E = downcast[T, EnumLike]
            comptime names = ParameterList[E._enum_case_names]()
            comptime for i in range(names.length):
                if StaticString(StringLiteral[names[i]]()) == name:
                    return _TypeQueryResult(True, False, i, reflect[T].name())
            return _TypeQueryResult(False, False, -1, reflect[T].name())
        else:
            return _TypeQueryResult(False, False, -1, StaticString(""))

    if q == _q_enum_case_arity:
        comptime if conforms_to(T, EnumLike):
            comptime CaseTypes = TypeList[
                Trait=AnyType, downcast[T, EnumLike]._enum_case_types
            ]()
            comptime for ci in range(CaseTypes.length):
                if ci == arg_int:
                    comptime CT = CaseTypes[ci]
                    comptime if conforms_to(CT, __TupleLike):
                        comptime Elts = TypeList[
                            Trait=AnyType,
                            downcast[CT, __TupleLike].__element_types,
                        ]()
                        return _TypeQueryResult(
                            True, False, Elts.length, StaticString("")
                        )
                    else:
                        return _TypeQueryResult(
                            True, False, 0, StaticString("")
                        )
            return _TypeQueryResult(False, False, -1, StaticString(""))
        else:
            return _TypeQueryResult(False, False, -1, StaticString(""))

    if q == _q_enum_case_name:
        comptime if conforms_to(T, EnumLike):
            comptime names = ParameterList[
                downcast[T, EnumLike]._enum_case_names
            ]()
            comptime for i in range(names.length):
                if i == arg_int:
                    return _TypeQueryResult(
                        True,
                        False,
                        i,
                        StaticString(StringLiteral[names[i]]()),
                    )
            return _TypeQueryResult(False, False, -1, StaticString(""))
        else:
            return _TypeQueryResult(False, False, -1, StaticString(""))

    return _TypeQueryResult.empty()


def _walk_fields[
    CurT: AnyType, rem: Int
](
    path: FieldPath,
    step: Int,
    q: Int,
    name: StaticString,
    arg_int: Int,
) -> _TypeQueryResult:
    if step >= Int(path.depth):
        return _eval_on_type[CurT](q, name, arg_int)
    comptime if rem > 0 and _is_navigable_struct[CurT]():
        var f_idx = path.field_at(step)
        comptime types = reflect[CurT].field_types()
        comptime for i in range(types.length):
            if i == f_idx:
                return _walk_fields[types[i], rem - 1](
                    path, step + 1, q, name, arg_int
                )
        return _TypeQueryResult.empty()
    else:
        return _TypeQueryResult.empty()


def _walk_then_unwrap[
    CurT: AnyType, rem_field: Int, rem_scope: Int
](
    steps: StaticTuple[_ScopeStep, 4],
    chain: StaticTuple[UInt8, 4],
    chain_pos: Int,
    chain_len: Int,
    base_path: FieldPath,
    step: Int,
    kind: UInt8,
    case_idx: Int,
    final_path: FieldPath,
    q: Int,
    name: StaticString,
    arg_int: Int,
) -> _TypeQueryResult:
    if step >= Int(base_path.depth):
        if kind == 1:  # @for element unwrap
            comptime if conforms_to(CurT, IterableOwned):
                comptime ElemT = downcast[
                    CurT, IterableOwned
                ].IteratorOwnedType.Element
                return _walk_scope_chain[ElemT, rem_scope - 1](
                    steps,
                    chain,
                    chain_pos + 1,
                    chain_len,
                    final_path,
                    q,
                    name,
                    arg_int,
                )
            elif conforms_to(CurT, Iterable):
                comptime ElemT = downcast[CurT, Iterable].IteratorType[
                    ImmStaticOrigin
                ].Element
                return _walk_scope_chain[ElemT, rem_scope - 1](
                    steps,
                    chain,
                    chain_pos + 1,
                    chain_len,
                    final_path,
                    q,
                    name,
                    arg_int,
                )
            else:
                return _TypeQueryResult.empty()
        elif kind == 2:  # @match single-element payload unwrap
            comptime if conforms_to(CurT, EnumLike):
                comptime CaseTypes = TypeList[
                    Trait=AnyType, downcast[CurT, EnumLike]._enum_case_types
                ]()
                comptime for ci in range(CaseTypes.length):
                    if ci == case_idx:
                        comptime CT = CaseTypes[ci]
                        comptime if conforms_to(CT, __TupleLike):
                            comptime Elts = TypeList[
                                Trait=AnyType,
                                downcast[CT, __TupleLike].__element_types,
                            ]()
                            comptime if Elts.length == 1:
                                return _walk_scope_chain[
                                    Elts[0], rem_scope - 1
                                ](
                                    steps,
                                    chain,
                                    chain_pos + 1,
                                    chain_len,
                                    final_path,
                                    q,
                                    name,
                                    arg_int,
                                )
                return _TypeQueryResult.empty()
            else:
                return _TypeQueryResult.empty()
        else:
            return _TypeQueryResult.empty()

    comptime if rem_field > 0 and _is_navigable_struct[CurT]():
        var f_idx = base_path.field_at(step)
        comptime types = reflect[CurT].field_types()
        comptime for i in range(types.length):
            if i == f_idx:
                return _walk_then_unwrap[types[i], rem_field - 1, rem_scope](
                    steps,
                    chain,
                    chain_pos,
                    chain_len,
                    base_path,
                    step + 1,
                    kind,
                    case_idx,
                    final_path,
                    q,
                    name,
                    arg_int,
                )
        return _TypeQueryResult.empty()
    else:
        return _TypeQueryResult.empty()


def _walk_scope_chain[
    CurT: AnyType, rem: Int
](
    steps: StaticTuple[_ScopeStep, 4],
    chain: StaticTuple[UInt8, 4],
    chain_pos: Int,
    chain_len: Int,
    final_path: FieldPath,
    q: Int,
    name: StaticString,
    arg_int: Int,
) -> _TypeQueryResult:
    if chain_pos >= chain_len:
        return _walk_fields[CurT, 4](final_path, 0, q, name, arg_int)
    comptime if rem > 0:
        var st = steps[Int(chain[chain_pos])]
        return _walk_then_unwrap[CurT, 4, rem](
            steps,
            chain,
            chain_pos,
            chain_len,
            st.base_path,
            0,
            st.kind,
            Int(st.case_idx),
            final_path,
            q,
            name,
            arg_int,
        )
    else:
        return _TypeQueryResult.empty()


def _query_path[
    RootT: AnyType
](
    steps: StaticTuple[_ScopeStep, 4],
    path: FieldPath,
    q: Int,
    name: StaticString = StaticString(""),
    arg_int: Int = 0,
) -> _TypeQueryResult:
    """Resolve `path` across active `@for`/`@match` scopes and evaluate query `q`.
    """
    if path.scope >= 11:
        if path.depth == 0:
            return _eval_on_type[Int](q, name, arg_int)
        return _TypeQueryResult.empty()

    if path.scope == 0:
        return _walk_fields[RootT, 4](path, 0, q, name, arg_int)

    # Build forward scope chain from root -> ... -> path.scope (max 4 hops)
    var rev = StaticTuple[UInt8, 4](fill=0)
    var n = 0
    var cur = Int(path.scope)
    while cur > 0 and n < 4:
        var idx = cur - 1
        rev[n] = UInt8(idx)
        n += 1
        cur = Int(steps[idx].base_path.scope)

    var chain = StaticTuple[UInt8, 4](fill=0)
    for i in range(n):
        chain[i] = rev[n - 1 - i]

    return _walk_scope_chain[RootT, 4](
        steps, chain, 0, n, path, q, name, arg_int
    )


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
def _is_digit(b: Byte) -> Bool:
    return Byte(ord("0")) <= b <= Byte(ord("9"))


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
        or _is_digit(b)
        or b == Byte(ord("-"))
        or b == Byte(ord(":"))
    )


@inline(.always)
def _is_relaxed_attr_start(b: Byte) -> Bool:
    return _is_ident_start(b) or b == Byte(ord("@")) or b == Byte(ord(":"))


@inline(.always)
def _is_relaxed_attr_char(b: Byte) -> Bool:
    return _is_ident_char(b) or b == Byte(ord(".")) or b == Byte(ord("@"))


@inline(.always)
def _is_css_char(b: Byte) -> Bool:
    return _is_ident_char(b) or b == Byte(ord("/")) or b == Byte(ord("!"))


@inline(.always)
def _is_field_char(b: Byte) -> Bool:
    return _is_ident_start(b) or _is_digit(b)


@inline(.always)
def _is_quote(b: Byte) -> Bool:
    return b == Byte(ord('"')) or b == Byte(ord("'"))


@inline(.always)
def _slot_mode_code(mode: SlotMode) -> Int:
    match mode:
        case .html_text:
            return 0
        case .html_attr:
            return 1
        case .raw_html:
            return 2
        case .raw_script:
            return 3
        case .raw_style:
            return 4


# ===-----------------------------------------------------------------------===#
# Comptime recursive-descent parser & out-of-line flat-block IR builder
# ===-----------------------------------------------------------------------===#


comptime _max_nesting = 64
comptime _max_scope_depth = 4
comptime _max_field_depth = 4


struct _DslCompiler[T: AnyType, is_positional: Bool, strict_attrs: Bool]:
    var src: StaticString
    var pos: Int
    var line: Int
    var col: Int
    var bytes: String
    var cur_ops: List[TemplateOp]
    var final_ops: List[TemplateOp]
    var root_start: Int
    var root_end: Int
    var can_coalesce: Bool
    var next_auto_slot: Int
    var slot_count: Int
    var depth: Int
    var svg_depth: Int
    var raw_text_mode: Int  # 0 = normal, 1 = script, 2 = style
    var scope_depth: Int
    var scope_steps: StaticTuple[_ScopeStep, 4]
    var scope_var_names: StaticTuple[StaticString, 4]
    var scope_idx_names: StaticTuple[StaticString, 4]
    var just_closed_dquote_pos: Int
    var error: Optional[CompileError]

    def __init__(out self, src: StaticString):
        self.src = src
        self.pos = 0
        self.line = 1
        self.col = 1
        self.bytes = String()
        self.cur_ops = List[TemplateOp]()
        self.final_ops = List[TemplateOp]()
        self.root_start = 0
        self.root_end = 0
        self.can_coalesce = False
        self.next_auto_slot = 0
        self.slot_count = 0
        self.depth = 0
        self.svg_depth = 0
        self.raw_text_mode = 0
        self.scope_depth = 0
        self.scope_steps = StaticTuple[_ScopeStep, 4](
            fill=_ScopeStep(0, FieldPath.root(), 0)
        )
        self.scope_var_names = StaticTuple[StaticString, 4](
            fill=StaticString("")
        )
        self.scope_idx_names = StaticTuple[StaticString, 4](
            fill=StaticString("")
        )
        self.just_closed_dquote_pos = -1
        self.error = None

    @inline(.always)
    def _len(self) -> Int:
        return self.src.byte_length()

    @inline(.always)
    def _eof(self) -> Bool:
        return self.pos >= self._len()

    @inline(.always)
    def _peek(self) -> Byte:
        return self.src.as_bytes()[self.pos]

    @inline(.always)
    def _peek_at(self, offset: Int) -> Byte:
        return self.src.as_bytes()[self.pos + offset]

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
        # SAFETY: `self.src` is valid UTF-8 and callers slice only at ASCII or
        # validated UTF-8 codepoint boundaries (`_slice_utf8_char`).
        return StaticString(unsafe_from_utf8=self.src.as_bytes()[start:end])

    def _slice_utf8_char(self, pos: Int) -> StaticString:
        """Return a valid single UTF-8 codepoint slice starting at `pos`."""
        var n = self._len()
        if pos >= n:
            return StaticString("")
        var b = self.src.as_bytes()[pos]
        var clen = 1
        if (b & Byte(0xF8)) == Byte(0xF0):
            clen = 4
        elif (b & Byte(0xF0)) == Byte(0xE0):
            clen = 3
        elif (b & Byte(0xE0)) == Byte(0xC0):
            clen = 2
        if pos + clen > n:
            clen = n - pos
        return self._slice(pos, pos + clen)

    def _extract_source_line(self, target_line: Int) -> String:
        """Extract 1-based line `target_line` from `self.src` for error caret display.
        """
        var bytes = self.src.as_bytes()
        var n = len(bytes)
        var cur_line = 1
        var line_start = 0
        var i = 0
        while i < n and cur_line < target_line:
            if bytes[i] == Byte(ord("\n")):
                cur_line += 1
                line_start = i + 1
            i += 1
        if cur_line != target_line:
            return String("")
        var line_end = line_start
        while (
            line_end < n
            and bytes[line_end] != Byte(ord("\n"))
            and bytes[line_end] != Byte(ord("\r"))
        ):
            line_end += 1
        return String(self._slice(line_start, line_end))

    def _fail(
        mut self,
        kind: ErrorKind,
        line: Int,
        col: Int,
        var token: String,
        var hint: String,
    ):
        if self.error is None:
            var src_line = self._extract_source_line(line)
            self.error = CompileError(kind, line, col, token^, hint^, src_line^)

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
        var n = text.byte_length()
        if n == 0:
            return
        var start_off = self.bytes.byte_length()
        self.bytes += text

        if self.can_coalesce and len(self.cur_ops) > 0:
            var last_idx = len(self.cur_ops) - 1
            if case .static_slice(prev_off, prev_len) = self.cur_ops[last_idx]:
                if Int(prev_off) + Int(prev_len) == start_off:
                    self.cur_ops[last_idx] = TemplateOp.static_slice(
                        prev_off, prev_len + UInt32(n)
                    )
                    return

        self.cur_ops.append(
            TemplateOp.static_slice(UInt32(start_off), UInt32(n))
        )
        self.can_coalesce = True

    def _emit_rodata_only(mut self, text: StringSpan) -> Tuple[UInt32, UInt32]:
        """Append bytes to `.rodata` without emitting a `static_slice` op."""
        var n = text.byte_length()
        var start_off = self.bytes.byte_length()
        self.bytes += text
        self.can_coalesce = False
        return (UInt32(start_off), UInt32(n))

    def _emit_op(mut self, op: TemplateOp):
        self.cur_ops.append(op)
        self.can_coalesce = False

    def _flush_list_to_final(
        mut self, ops: List[TemplateOp]
    ) -> Tuple[UInt16, UInt16]:
        var start = UInt16(len(self.final_ops))
        for i in range(len(ops)):
            self.final_ops.append(ops[i])
        var end = UInt16(len(self.final_ops))
        return (start, end)

    def _parse_block(mut self, stop_at_rbrace: Bool) -> Tuple[UInt16, UInt16]:
        """Parse a sequence of nodes into an out-of-line contiguous range in `final_ops`.
        """
        var saved_ops = self.cur_ops^
        var saved_coalesce = self.can_coalesce
        self.cur_ops = List[TemplateOp]()
        self.can_coalesce = False

        self._parse_nodes(stop_at_rbrace=stop_at_rbrace)

        var block_ops = self.cur_ops^
        self.cur_ops = saved_ops^
        self.can_coalesce = saved_coalesce

        return self._flush_list_to_final(block_ops)

    def _read_ident(mut self) -> StaticString:
        var start = self.pos
        while not self._eof() and _is_ident_char(self._peek()):
            _ = self._advance()
        return self._slice(start, self.pos)

    def _read_attr_name(mut self) -> StaticString:
        comptime if Self.strict_attrs:
            return self._read_ident()
        else:
            var start = self.pos
            if not self._eof() and _is_relaxed_attr_start(self._peek()):
                _ = self._advance()
                while not self._eof() and _is_relaxed_attr_char(self._peek()):
                    _ = self._advance()
            return self._slice(start, self.pos)

    def _read_css_token(mut self) -> StaticString:
        """Read a CSS class/id token, supporting Tailwind balanced `[...]` arbitrary values.
        """
        var start = self.pos
        var bracket_depth = 0
        while not self._eof():
            var ch = self._peek()
            if ch == Byte(ord("[")):
                bracket_depth += 1
                _ = self._advance()
            elif ch == Byte(ord("]")):
                if bracket_depth > 0:
                    bracket_depth -= 1
                    _ = self._advance()
                else:
                    break
            elif bracket_depth > 0:
                # Inside `[...]`, allow Tailwind chars like `#`, `.`, `(`, `)`, `%`, `=`, `&`, `>`, `'`, `,`
                if (
                    _is_ws(ch)
                    or ch == Byte(ord("{"))
                    or ch == Byte(ord("}"))
                    or ch == Byte(ord(";"))
                    or ch == Byte(ord('"'))
                ):
                    break
                _ = self._advance()
            elif _is_css_char(ch):
                _ = self._advance()
            else:
                break
        return self._slice(start, self.pos)

    def _read_field_ident(mut self) -> StaticString:
        var start = self.pos
        while not self._eof() and _is_field_char(self._peek()):
            _ = self._advance()
        return self._slice(start, self.pos)

    def _read_string_lit(mut self) -> Optional[String]:
        """Read `"..."` or `'...'` string literal with clean-run appends & preserved unknown escapes.
        """
        var start_line = self.line
        var start_col = self.col
        var delim = self._advance()  # opening '"' or '\''
        var out = String()
        var seg_start = self.pos

        while not self._eof():
            var b = self._peek()
            if b == delim:
                if self.pos > seg_start:
                    out += self._slice(seg_start, self.pos)
                _ = self._advance()
                if delim == Byte(ord('"')):
                    self.just_closed_dquote_pos = self.pos
                return out^
            if b == Byte(ord("\\")):
                if self.pos > seg_start:
                    out += self._slice(seg_start, self.pos)
                _ = self._advance()  # '\\'
                if self._eof():
                    self._fail(
                        .unterminated_string,
                        start_line,
                        start_col,
                        String(self._slice(self.pos - 1, self.pos)),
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
                    case 39:  # '\''
                        out += "'"
                    case 92:  # '\\'
                        out += "\\"
                    case _:
                        # Preserve unknown escape sequences (e.g. JS regex `\d`, CSS `\2022`)
                        out += "\\"
                        out += self._slice(self.pos - 1, self.pos)
                seg_start = self.pos
            else:
                _ = self._advance()

        self._fail(
            .unterminated_string,
            start_line,
            start_col,
            String('"' if delim == Byte(ord('"')) else "'"),
            String("Unterminated string literal."),
        )
        return None

    def _parse_uint_digits(self, s: StaticString) -> Optional[Int]:
        var bs = s.as_bytes()
        var n = len(bs)
        if n == 0:
            return None
        var val = 0
        for i in range(n):
            var b = bs[i]
            if not _is_digit(b):
                return None
            val = val * 10 + Int(b - Byte(ord("0")))
            if val > 65535:
                return None
        return val

    def _parse_positional_slot_idx(
        mut self, start_line: Int, start_col: Int
    ) -> Optional[Int]:
        """Parse `{}` or `{0}` after opening `{` has been consumed in positional mode.
        """
        self._skip_ws_and_comments()
        if self._eof():
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String("{"),
                String("Unclosed positional interpolation slot '{'."),
            )
            return None

        if self._peek() == Byte(ord("}")):
            _ = self._advance()
            var idx = self.next_auto_slot
            self.next_auto_slot += 1
            if idx + 1 > self.slot_count:
                self.slot_count = idx + 1
            return idx

        var tok_line = self.line
        var tok_col = self.col
        var tok = self._read_field_ident()
        if tok.byte_length() == 0:
            self._fail(
                .invalid_slot_syntax,
                tok_line,
                tok_col,
                String(self._slice_utf8_char(self.pos)),
                String("Expected '}' or integer slot index inside '{...}'."),
            )
            return None

        var num_opt = self._parse_uint_digits(tok)
        guard case .some(idx) = num_opt else:
            self._fail(
                .named_slot_in_positional_template,
                start_line,
                start_col,
                String(tok),
                String(
                    "Named slot '{",
                    tok,
                    (
                        "}' is not valid in positional html[...]; use '{}',"
                        " '{0}', or Template[MyStruct, ...]."
                    ),
                ),
            )
            return None

        self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String(tok),
                String("Expected '}' after positional slot index."),
            )
            return None
        _ = self._advance()  # '}'

        if idx + 1 > self.slot_count:
            self.slot_count = idx + 1
        return idx

    def _resolve_root_or_scope(
        mut self, first: StaticString, line: Int, col: Int
    ) -> Optional[FieldPath]:
        """Resolve an initial identifier against active scopes (innermost first), then root `T`.
        """
        # Search innermost scope -> outermost scope so inner bindings shadow outer/root
        var s = self.scope_depth - 1
        while s >= 0:
            if (
                self.scope_idx_names[s].byte_length() > 0
                and self.scope_idx_names[s] == first
            ):
                return FieldPath.scoped(UInt8(11 + s))
            if (
                self.scope_var_names[s].byte_length() > 0
                and self.scope_var_names[s] == first
            ):
                return FieldPath.scoped(UInt8(1 + s))
            s -= 1

        var root_q = _query_path[Self.T](
            self.scope_steps, FieldPath.root(), _q_find_field, first
        )
        if not root_q.flag:
            self._fail(
                .unknown_field,
                line,
                col,
                String(first),
                String(
                    "Struct '",
                    root_q.text_val,
                    "' has no field '",
                    first,
                    "'.",
                ),
            )
            return None
        return FieldPath.root().with_field(UInt16(root_q.int_val))

    def _parse_field_path(mut self) -> Optional[Tuple[FieldPath, String]]:
        """Parse `a`, `a.b`, `a.b.c`, or `a.b.c.d` and validate every field hop at comptime.
        """
        var f_line = self.line
        var f_col = self.col
        var first = self._read_field_ident()
        if first.byte_length() == 0:
            self._fail(
                .expected_ident,
                f_line,
                f_col,
                String(self._slice_utf8_char(self.pos)),
                String("Expected field identifier."),
            )
            return None

        var path_opt = self._resolve_root_or_scope(first, f_line, f_col)
        guard case .some(var path) = path_opt else:
            return None

        var display = String(first)

        while True:
            var saved_pos = self.pos
            var saved_line = self.line
            var saved_col = self.col
            self._skip_ws_and_comments()
            if self._eof() or self._peek() != Byte(ord(".")):
                self.pos = saved_pos
                self.line = saved_line
                self.col = saved_col
                break

            _ = self._advance()  # '.'
            self._skip_ws_and_comments()
            var sub_line = self.line
            var sub_col = self.col
            var sub = self._read_field_ident()
            if sub.byte_length() == 0:
                self._fail(
                    .invalid_slot_syntax,
                    sub_line,
                    sub_col,
                    String("."),
                    String("Expected field name after '.'."),
                )
                return None

            display += "."
            display += sub

            if Int(path.depth) >= _max_field_depth:
                self._fail(
                    .field_path_too_deep,
                    sub_line,
                    sub_col,
                    display.copy(),
                    String("Field path exceeds maximum depth of 4 segments."),
                )
                return None

            var nav_q = _query_path[Self.T](
                self.scope_steps, path, _q_is_nav_struct
            )
            if not nav_q.flag:
                self._fail(
                    .nested_field_not_struct,
                    f_line,
                    f_col,
                    display.copy(),
                    String(
                        "Cannot access field '",
                        sub,
                        "' on non-struct type '",
                        nav_q.text_val,
                        "'.",
                    ),
                )
                return None

            var fld_q = _query_path[Self.T](
                self.scope_steps, path, _q_find_field, sub
            )
            if not fld_q.flag:
                self._fail(
                    .unknown_field,
                    sub_line,
                    sub_col,
                    display.copy(),
                    String(
                        "Struct '",
                        fld_q.text_val,
                        "' has no field '",
                        sub,
                        "'.",
                    ),
                )
                return None

            path = path.with_field(UInt16(fld_q.int_val))

        return (path, display^)

    def _validate_path_renderable(
        mut self,
        path: FieldPath,
        mode: SlotMode,
        line: Int,
        col: Int,
        display: String,
    ) -> Bool:
        var rq = _query_path[Self.T](
            self.scope_steps,
            path,
            _q_is_slot_renderable,
            StaticString(""),
            _slot_mode_code(mode),
        )
        if rq.flag:
            return True

        if rq.int_val == _slot_err_render_in_attr:
            self._fail(
                .unrenderable_attr_field,
                line,
                col,
                display.copy(),
                String(
                    "HTML Render type in '",
                    display,
                    (
                        "' cannot be used as an attribute value (would risk"
                        " attribute injection); pass a Writable value instead."
                    ),
                ),
            )
        elif rq.int_val == _slot_err_collection:
            self._fail(
                .unrenderable_field,
                line,
                col,
                display.copy(),
                String(
                    "Cannot render collection '",
                    display,
                    (
                        "' directly (would emit debug repr); iterate with '@for"
                        " item in "
                    ),
                    display,
                    " { ... }'.",
                ),
            )
        else:
            self._fail(
                .unrenderable_field,
                line,
                col,
                display.copy(),
                String(
                    "Field '",
                    display,
                    (
                        "' does not conform to Render, Writable, or renderable"
                        " EnumLike."
                    ),
                ),
            )
        return False

    def _parse_slot(mut self, mode: SlotMode):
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

        comptime if Self.is_positional:
            var idx_opt = self._parse_positional_slot_idx(start_line, start_col)
            guard case .some(idx) = idx_opt else:
                return
            self._emit_op(TemplateOp.arg_slot(UInt16(idx), mode))
            return

        if self._peek() == Byte(ord("}")):
            _ = self._advance()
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

        var f_line = self.line
        var f_col = self.col
        var res_opt = self._parse_field_path()
        guard case .some((path, var display)) = res_opt^ else:
            return

        self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                display^,
                String("Expected '}' to close interpolation slot."),
            )
            return
        _ = self._advance()  # '}'

        if not self._validate_path_renderable(
            path, mode, f_line, f_col, display
        ):
            return
        self._emit_op(TemplateOp.path_slot(path, mode))

    def _parse_braced_path(
        mut self, context_tok: StaticString
    ) -> Optional[Tuple[FieldPath, String]]:
        """Parse `{field.path}` in struct mode."""
        var start_line = self.line
        var start_col = self.col
        if self._eof() or self._peek() != Byte(ord("{")):
            self._fail(
                .expected_lbrace,
                start_line,
                start_col,
                String(context_tok),
                String("Expected '{field}' after '?='."),
            )
            return None
        _ = self._advance()  # '{'
        self._skip_ws_and_comments()
        var res_opt = self._parse_field_path()
        guard case .some(var res) = res_opt else:
            return None
        self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                res[1].copy(),
                String("Expected '}' after conditional field path."),
            )
            return None
        _ = self._advance()  # '}'
        return res^

    def _parse_cond_attr_slot(
        mut self,
        attr_name: StaticString,
        can_be_bool: Bool,
        can_be_val: Bool,
    ):
        """Parse `{slot}` after `attr?=` for boolean, optional-value, or dual attrs.
        """
        var start_line = self.line
        var start_col = self.col
        if self._eof() or self._peek() != Byte(ord("{")):
            self._fail(
                .expected_lbrace,
                start_line,
                start_col,
                String(attr_name),
                String("Expected '{slot}' after '?='."),
            )
            return

        comptime if Self.is_positional:
            _ = self._advance()  # '{'
            var idx_opt = self._parse_positional_slot_idx(start_line, start_col)
            guard case .some(idx) = idx_opt else:
                return
            if can_be_bool and can_be_val:
                var off, ln = self._emit_rodata_only(String(" ", attr_name))
                self._emit_op(TemplateOp.pos_dual_attr(off, ln, UInt16(idx)))
            elif can_be_bool and not can_be_val:
                var off, ln = self._emit_rodata_only(String(" ", attr_name))
                self._emit_op(TemplateOp.pos_bool_attr(off, ln, UInt16(idx)))
            else:
                var off, ln = self._emit_rodata_only(
                    String(" ", attr_name, '="')
                )
                self._emit_op(TemplateOp.pos_opt_attr(off, ln, UInt16(idx)))
            return

        var res_opt = self._parse_braced_path(attr_name)
        guard case .some((path, var display)) = res_opt^ else:
            return

        var is_opt_q = _query_path[Self.T](
            self.scope_steps, path, _q_is_optional
        )
        var is_bool_q = _query_path[Self.T](
            self.scope_steps, path, _q_is_boolable
        )

        # Dual attrs (e.g., `download`, `hidden`, `popover`, `crossorigin`, or non-strict):
        # Optional field -> optional value attr; Boolable field -> boolean attr.
        if can_be_val and is_opt_q.flag:
            if not is_opt_q.flag2:
                self._fail(
                    .unrenderable_attr_field,
                    start_line,
                    start_col,
                    display^,
                    String(
                        "Optional attribute '",
                        attr_name,
                        "?=' inner type must be attribute-safe Writable.",
                    ),
                )
                return
            var off, ln = self._emit_rodata_only(String(" ", attr_name, '="'))
            self._emit_op(TemplateOp.opt_attr(off, ln, path))
            return

        if can_be_bool:
            if not is_bool_q.flag:
                self._fail(
                    .non_boolable_attr_field,
                    start_line,
                    start_col,
                    display^,
                    String(
                        "Boolean attribute '",
                        attr_name,
                        "?=' requires a Boolable field.",
                    ),
                )
                return
            var off, ln = self._emit_rodata_only(String(" ", attr_name))
            self._emit_op(TemplateOp.bool_attr(off, ln, path))
            return

        # Pure value attribute requires Optional[Writable]
        self._fail(
            .non_optional_attr_field,
            start_line,
            start_col,
            display^,
            String(
                "Optional value attribute '",
                attr_name,
                "?=' requires an Optional field.",
            ),
        )

    def _validate_attr_name(
        mut self,
        name: StaticString,
        line: Int,
        col: Int,
        in_svg: Bool,
    ) -> Tuple[Bool, Bool, Bool]:
        """Return `(ok, can_be_bool, can_be_val)`. Rejects illegal or unknown attributes.
        """
        if not is_valid_attr_name(name):
            self._fail(
                .invalid_attr_name,
                line,
                col,
                String(name),
                String("Attribute name contains illegal HTML5 characters."),
            )
            return (False, False, False)

        # Fast-path prefixed attributes (`data-*`, `aria-*`, `hx-*`) before scanning 170+ enum cases
        if is_valid_prefixed_attr(name):
            return (True, False, True)

        var is_b = BoolAttr.from_name(name) is not None
        var is_v = ValueAttr.from_name(name) is not None
        if in_svg and not is_v:
            is_v = SvgAttr.from_name(name) is not None

        # HTML5 dual boolean/value attrs (`crossorigin` can be bare or valued)
        if name == "crossorigin":
            is_b = True
            is_v = True

        if is_b or is_v:
            return (True, is_b, is_v)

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
            return (False, False, False)
        return (True, True, True)

    def _parse_compound_attr_pieces(
        mut self, attr_name: StaticString
    ) -> Optional[List[TemplateOp]]:
        """Parse `("prefix" {slot} "suffix")` attribute value pieces into a list of ops.
        """
        var start_line = self.line
        var start_col = self.col
        _ = self._advance()  # '('

        var saved_ops = self.cur_ops^
        var saved_coalesce = self.can_coalesce
        self.cur_ops = List[TemplateOp]()
        self.can_coalesce = False

        var piece_count = 0
        while True:
            self._skip_ws_and_comments()
            if self._eof():
                self.cur_ops = saved_ops^
                self.can_coalesce = saved_coalesce
                self._fail(
                    .unclosed_brace,
                    start_line,
                    start_col,
                    String(attr_name),
                    String(
                        "Unclosed '(' in compound attribute '", attr_name, "='."
                    ),
                )
                return None

            var ch = self._peek()
            if ch == Byte(ord(")")):
                _ = self._advance()
                break
            elif _is_quote(ch):
                var lit_opt = self._read_string_lit()
                guard case .some(lit) = lit_opt else:
                    self.cur_ops = saved_ops^
                    self.can_coalesce = saved_coalesce
                    return None
                self._emit_static_bytes(comptime_escape_html(lit))
                piece_count += 1
            elif ch == Byte(ord("{")):
                self._parse_slot(SlotMode.html_attr)
                if self.error is not None:
                    self.cur_ops = saved_ops^
                    self.can_coalesce = saved_coalesce
                    return None
                piece_count += 1
            else:
                self.cur_ops = saved_ops^
                self.can_coalesce = saved_coalesce
                self._fail(
                    .expected_attr_value,
                    self.line,
                    self.col,
                    String(self._slice_utf8_char(self.pos)),
                    String(
                        (
                            "Expected string literal, '{slot}', or ')' inside"
                            " compound attribute '"
                        ),
                        attr_name,
                        "=(...)'.",
                    ),
                )
                return None

        var pieces = self.cur_ops^
        self.cur_ops = saved_ops^
        self.can_coalesce = saved_coalesce

        if piece_count == 0:
            self._fail(
                .expected_attr_value,
                start_line,
                start_col,
                String(attr_name),
                String(
                    "Compound attribute '", attr_name, "=()' cannot be empty."
                ),
            )
            return None

        return pieces^

    def _relocate_and_replay_ops(
        mut self,
        ops: List[TemplateOp],
        src_bytes: String,
    ):
        """Replay attribute ops into `self.cur_ops`, relocating byte slices from `src_bytes`
        into `self.bytes` so static opening tags + attributes coalesce into one `.rodata` slice.
        """
        var src_span = src_bytes.as_bytes()
        for i in range(len(ops)):
            var op = ops[i]
            match op:
                case .static_slice(off, ln):
                    if ln > 0:
                        # SAFETY: `src_bytes` only stores valid UTF-8 emitted by
                        # this compiler at recorded `(off, ln)` boundaries.
                        var span = StringSpan(
                            unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                        )
                        self._emit_static_bytes(span)
                case .bool_attr(off, ln, path):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    self._emit_op(TemplateOp.bool_attr(new_off, new_ln, path))
                case .opt_attr(off, ln, path):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    self._emit_op(TemplateOp.opt_attr(new_off, new_ln, path))
                case .pos_bool_attr(off, ln, idx):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    self._emit_op(
                        TemplateOp.pos_bool_attr(new_off, new_ln, idx)
                    )
                case .pos_opt_attr(off, ln, idx):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    self._emit_op(TemplateOp.pos_opt_attr(new_off, new_ln, idx))
                case .pos_dual_attr(off, ln, idx):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    self._emit_op(
                        TemplateOp.pos_dual_attr(new_off, new_ln, idx)
                    )
                case _:
                    self._emit_op(op)

    def _relocate_list_ops(
        mut self, ops: List[TemplateOp], src_bytes: String
    ) -> List[TemplateOp]:
        """Relocate `.rodata` slices inside `ops` from `src_bytes` into `self.bytes`.
        """
        var src_span = src_bytes.as_bytes()
        var out = List[TemplateOp]()
        for i in range(len(ops)):
            var op = ops[i]
            match op:
                case .static_slice(off, ln):
                    if ln > 0:
                        # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                        var span = StringSpan(
                            unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                        )
                        var new_off, new_ln = self._emit_rodata_only(span)
                        out.append(TemplateOp.static_slice(new_off, new_ln))
                case .cond_class(off, ln, path):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    out.append(TemplateOp.cond_class(new_off, new_ln, path))
                case .pos_cond_class(off, ln, idx):
                    # SAFETY: `(off, ln)` was recorded by `_emit_rodata_only` on UTF-8.
                    var span = StringSpan(
                        unsafe_from_utf8=src_span[Int(off) : Int(off + ln)]
                    )
                    var new_off, new_ln = self._emit_rodata_only(span)
                    out.append(TemplateOp.pos_cond_class(new_off, new_ln, idx))
                case .compound_class(cs, ce):
                    var sub = List[TemplateOp]()
                    for j in range(Int(cs), Int(ce)):
                        sub.append(self.final_ops[j])
                    var relocated_sub = self._relocate_list_ops(sub, src_bytes)
                    var ns, ne = self._flush_list_to_final(relocated_sub)
                    out.append(TemplateOp.compound_class(ns, ne))
                case _:
                    out.append(op)
        return out^

    def _parse_element(mut self):
        var start_line = self.line
        var start_col = self.col
        var immediately_after_dquote = self.just_closed_dquote_pos == self.pos

        # Tag name (or implicit `div` when starting with `.` or `#`)
        var tag_name = StaticString("div")
        var b = self._peek()
        if b != Byte(ord(".")) and b != Byte(ord("#")):
            tag_name = self._read_ident()

        var is_void = False
        var is_svg_child = False
        var is_svg_root = False
        var is_raw_text_tag = 0

        if self.svg_depth > 0 and SvgTag.from_name(tag_name) is not None:
            is_svg_child = True
        elif ContainerTag.from_name(tag_name) is not None:
            is_void = False
            if tag_name == "script":
                is_raw_text_tag = 1
            elif tag_name == "style":
                is_raw_text_tag = 2
            elif tag_name == "svg":
                is_svg_root = True
        elif VoidTag.from_name(tag_name) is not None:
            is_void = True
        elif is_valid_custom_tag(tag_name):
            is_void = False
        else:
            var hint = String(
                "Unknown HTML5 tag '",
                tag_name,
                (
                    "'. Must be a standard HTML5 tag or valid hyphenated"
                    " custom element."
                ),
            )
            if immediately_after_dquote:
                hint += (
                    ' Hint: inside Mojo """...""" strings, \\" is unescaped'
                    ' before moud sees it — use r"""...""" or single-quoted'
                    " '...' string literals instead."
                )
            self._fail(
                .unknown_tag,
                start_line,
                start_col,
                String(tag_name),
                hint^,
            )
            return

        var in_svg_attrs = is_svg_root or is_svg_child or self.svg_depth > 0

        # Parse CSS shorthand `.class`, `."quoted"`, `.active?={slot}`, and `#id`
        var static_classes = String()
        var dyn_class_ops = List[TemplateOp]()
        var id_val = Optional[StaticString](None)

        while not self._eof():
            var ch = self._peek()
            if ch == Byte(ord(".")):
                _ = self._advance()
                var c_line = self.line
                var c_col = self.col
                var cls_text: String
                if not self._eof() and _is_quote(self._peek()):
                    var q_opt = self._read_string_lit()
                    guard case .some(q_lit) = q_opt else:
                        return
                    if q_lit.byte_length() == 0:
                        self._fail(
                            .expected_ident,
                            c_line,
                            c_col,
                            String("."),
                            String("Empty quoted CSS class name after '.'."),
                        )
                        return
                    cls_text = q_lit.copy()
                else:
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
                    cls_text = String(cls_tok)

                # Check for conditional class toggling `.active?={slot}`
                if (
                    not self._eof()
                    and self._peek() == Byte(ord("?"))
                    and self.pos + 1 < self._len()
                    and self._peek_at(1) == Byte(ord("="))
                ):
                    _ = self._advance()  # '?'
                    _ = self._advance()  # '='
                    self._skip_ws_and_comments()
                    var escaped_cls = comptime_escape_html(cls_text)
                    comptime if Self.is_positional:
                        if self._eof() or self._peek() != Byte(ord("{")):
                            self._fail(
                                .expected_lbrace,
                                self.line,
                                self.col,
                                cls_text^,
                                String("Expected '{slot}' after '?='."),
                            )
                            return
                        var sl = self.line
                        var sc = self.col
                        _ = self._advance()  # '{'
                        var idx_opt = self._parse_positional_slot_idx(sl, sc)
                        guard case .some(idx) = idx_opt else:
                            return
                        var off, ln = self._emit_rodata_only(escaped_cls)
                        dyn_class_ops.append(
                            TemplateOp.pos_cond_class(off, ln, UInt16(idx))
                        )
                    else:
                        var res_opt = self._parse_braced_path(
                            StaticString("class")
                        )
                        guard case .some((path, var display)) = res_opt^ else:
                            return
                        var bq = _query_path[Self.T](
                            self.scope_steps, path, _q_is_boolable
                        )
                        if not bq.flag:
                            self._fail(
                                .non_boolable_attr_field,
                                c_line,
                                c_col,
                                display^,
                                String(
                                    "Conditional class '.",
                                    cls_text,
                                    "?=' requires a Boolable field.",
                                ),
                            )
                            return
                        var off, ln = self._emit_rodata_only(escaped_cls)
                        dyn_class_ops.append(
                            TemplateOp.cond_class(off, ln, path)
                        )
                else:
                    if static_classes.byte_length() > 0:
                        static_classes += " "
                    static_classes += comptime_escape_html(cls_text)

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

        var seen_attrs = List[StaticString]()
        if id_val is not None:
            seen_attrs.append(StaticString("id"))
        var seen_explicit_class = False

        # Buffer attribute ops & bytes so `class` can appear in ANY order and
        # still merge cleanly with `.class` selectors while coalescing `.rodata`!
        var saved_ops = self.cur_ops^
        var saved_bytes = self.bytes^
        var saved_coalesce = self.can_coalesce
        self.cur_ops = List[TemplateOp]()
        self.bytes = String()
        self.can_coalesce = False

        while True:
            self._skip_ws_and_comments()
            if self._eof():
                self.cur_ops = saved_ops^
                self.bytes = saved_bytes^
                self.can_coalesce = saved_coalesce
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
            var attr_name = self._read_attr_name()
            if attr_name.byte_length() == 0:
                self.cur_ops = saved_ops^
                self.bytes = saved_bytes^
                self.can_coalesce = saved_coalesce
                self._fail(
                    .unexpected_token,
                    a_line,
                    a_col,
                    String(self._slice_utf8_char(self.pos)),
                    String(
                        "Expected attribute name, '{', or ';' inside <",
                        tag_name,
                        ">.",
                    ),
                )
                return

            var ok, can_be_bool, can_be_val = self._validate_attr_name(
                attr_name, a_line, a_col, in_svg_attrs
            )
            if not ok:
                self.cur_ops = saved_ops^
                self.bytes = saved_bytes^
                self.can_coalesce = saved_coalesce
                return

            var is_class_attr = ascii_eq_ignore_case(
                attr_name, StaticString("class")
            )
            if is_class_attr:
                if seen_explicit_class:
                    self.cur_ops = saved_ops^
                    self.bytes = saved_bytes^
                    self.can_coalesce = saved_coalesce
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
                seen_explicit_class = True
            else:
                for si in range(len(seen_attrs)):
                    if ascii_eq_ignore_case(seen_attrs[si], attr_name):
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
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
                seen_attrs.append(attr_name)

            self._skip_ws_and_comments()
            if not self._eof() and self._peek() == Byte(ord("=")):
                _ = self._advance()
                self._skip_ws_and_comments()
                if self._eof():
                    self.cur_ops = saved_ops^
                    self.bytes = saved_bytes^
                    self.can_coalesce = saved_coalesce
                    self._fail(
                        .expected_attr_value,
                        a_line,
                        a_col,
                        String(attr_name),
                        String("Expected attribute value after '='."),
                    )
                    return

                var val_ch = self._peek()
                if _is_quote(val_ch):
                    var lit_opt = self._read_string_lit()
                    guard case .some(lit) = lit_opt else:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        return
                    if is_class_attr:
                        if lit.byte_length() > 0:
                            if static_classes.byte_length() > 0:
                                static_classes += " "
                            static_classes += comptime_escape_html(lit)
                    else:
                        self._emit_static_bytes(
                            String(
                                " ",
                                attr_name,
                                '="',
                                comptime_escape_html(lit),
                                '"',
                            )
                        )
                elif val_ch == Byte(ord("{")):
                    if can_be_bool and not can_be_val:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        self._fail(
                            .bool_attr_value_slot,
                            a_line,
                            a_col,
                            String(attr_name),
                            String(
                                "Boolean attribute '",
                                attr_name,
                                (
                                    "={...}' always evaluates truthy in HTML5;"
                                    " use '"
                                ),
                                attr_name,
                                "?={...}' instead.",
                            ),
                        )
                        return
                    if is_class_attr:
                        var sl = self.line
                        var sc = self.col
                        _ = self._advance()  # '{'
                        comptime if Self.is_positional:
                            var idx_opt = self._parse_positional_slot_idx(
                                sl, sc
                            )
                            guard case .some(idx) = idx_opt else:
                                self.cur_ops = saved_ops^
                                self.bytes = saved_bytes^
                                self.can_coalesce = saved_coalesce
                                return
                            dyn_class_ops.append(
                                TemplateOp.pos_dyn_class(UInt16(idx))
                            )
                        else:
                            self._skip_ws_and_comments()
                            var res_opt = self._parse_field_path()
                            guard case .some(var res) = res_opt else:
                                self.cur_ops = saved_ops^
                                self.bytes = saved_bytes^
                                self.can_coalesce = saved_coalesce
                                return
                            self._skip_ws_and_comments()
                            if self._eof() or self._peek() != Byte(ord("}")):
                                self.cur_ops = saved_ops^
                                self.bytes = saved_bytes^
                                self.can_coalesce = saved_coalesce
                                self._fail(
                                    .unclosed_brace,
                                    sl,
                                    sc,
                                    res[1].copy(),
                                    String("Expected '}' after class slot."),
                                )
                                return
                            _ = self._advance()
                            if not self._validate_path_renderable(
                                res[0], SlotMode.html_attr, sl, sc, res[1]
                            ):
                                self.cur_ops = saved_ops^
                                self.bytes = saved_bytes^
                                self.can_coalesce = saved_coalesce
                                return
                            dyn_class_ops.append(TemplateOp.dyn_class(res[0]))
                    else:
                        self._emit_static_bytes(String(" ", attr_name, '="'))
                        self._parse_slot(SlotMode.html_attr)
                        if self.error is not None:
                            self.cur_ops = saved_ops^
                            self.bytes = saved_bytes^
                            self.can_coalesce = saved_coalesce
                            return
                        self._emit_static_bytes(StaticString('"'))
                elif val_ch == Byte(ord("(")):
                    if can_be_bool and not can_be_val:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        self._fail(
                            .bool_attr_value_slot,
                            a_line,
                            a_col,
                            String(attr_name),
                            String(
                                "Boolean attribute '",
                                attr_name,
                                "=(...)' is invalid; use '",
                                attr_name,
                                "?={...}'.",
                            ),
                        )
                        return
                    var pieces_opt = self._parse_compound_attr_pieces(attr_name)
                    guard case .some(pieces) = pieces_opt else:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        return
                    if is_class_attr:
                        var cs, ce = self._flush_list_to_final(pieces)
                        dyn_class_ops.append(TemplateOp.compound_class(cs, ce))
                    else:
                        self._emit_static_bytes(String(" ", attr_name, '="'))
                        for pi in range(len(pieces)):
                            var pop = pieces[pi]
                            if case .static_slice(off, ln) = pop:
                                if self.can_coalesce and len(self.cur_ops) > 0:
                                    var li = len(self.cur_ops) - 1
                                    if case .static_slice(po, pl) = (
                                        self.cur_ops[li]
                                    ):
                                        if Int(po) + Int(pl) == Int(off):
                                            self.cur_ops[
                                                li
                                            ] = TemplateOp.static_slice(
                                                po, pl + ln
                                            )
                                            continue
                                self.cur_ops.append(pop)
                                self.can_coalesce = True
                            else:
                                self._emit_op(pop)
                        self._emit_static_bytes(StaticString('"'))
                else:
                    self.cur_ops = saved_ops^
                    self.bytes = saved_bytes^
                    self.can_coalesce = saved_coalesce
                    self._fail(
                        .expected_attr_value,
                        self.line,
                        self.col,
                        String(attr_name),
                        String(
                            (
                                "Expected string literal, '{slot}', or '(...)'"
                                " after '"
                            ),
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
                if is_class_attr:
                    var sl = self.line
                    var sc = self.col
                    if self._eof() or self._peek() != Byte(ord("{")):
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        self._fail(
                            .expected_lbrace,
                            sl,
                            sc,
                            String("class"),
                            String("Expected '{slot}' after 'class?='."),
                        )
                        return
                    comptime if Self.is_positional:
                        _ = self._advance()  # '{'
                        var idx_opt = self._parse_positional_slot_idx(sl, sc)
                        guard case .some(idx) = idx_opt else:
                            self.cur_ops = saved_ops^
                            self.bytes = saved_bytes^
                            self.can_coalesce = saved_coalesce
                            return
                        dyn_class_ops.append(
                            TemplateOp.pos_opt_class(UInt16(idx))
                        )
                    else:
                        var res_opt = self._parse_braced_path(
                            StaticString("class")
                        )
                        guard case .some(var res) = res_opt else:
                            self.cur_ops = saved_ops^
                            self.bytes = saved_bytes^
                            self.can_coalesce = saved_coalesce
                            return
                        var oq = _query_path[Self.T](
                            self.scope_steps, res[0], _q_is_optional
                        )
                        if not oq.flag:
                            self.cur_ops = saved_ops^
                            self.bytes = saved_bytes^
                            self.can_coalesce = saved_coalesce
                            self._fail(
                                .non_optional_attr_field,
                                sl,
                                sc,
                                res[1].copy(),
                                String(
                                    "Optional attribute 'class?=' requires an"
                                    " Optional field."
                                ),
                            )
                            return
                        if not oq.flag2:
                            self.cur_ops = saved_ops^
                            self.bytes = saved_bytes^
                            self.can_coalesce = saved_coalesce
                            self._fail(
                                .unrenderable_attr_field,
                                sl,
                                sc,
                                res[1].copy(),
                                String(
                                    "Optional 'class?=' inner type must be"
                                    " attribute-safe Writable."
                                ),
                            )
                            return
                        dyn_class_ops.append(TemplateOp.opt_class(res[0]))
                else:
                    self._parse_cond_attr_slot(
                        attr_name, can_be_bool, can_be_val
                    )
                    if self.error is not None:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
                        return
            else:
                # Bare boolean attribute (`disabled`, `required`, `download`, ...)
                comptime if Self.strict_attrs:
                    if not can_be_bool:
                        self.cur_ops = saved_ops^
                        self.bytes = saved_bytes^
                        self.can_coalesce = saved_coalesce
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
                self._emit_static_bytes(String(" ", attr_name))

        var attr_ops = self.cur_ops^
        var attr_bytes = self.bytes^
        self.cur_ops = saved_ops^
        self.bytes = saved_bytes^
        self.can_coalesce = saved_coalesce

        # Emit opening tag `<tag`, `#id`, unified `class`, then other attrs, then `>`
        self._emit_static_bytes(String("<", tag_name))
        if case .some(id_s) = id_val:
            self._emit_static_bytes(
                String(' id="', comptime_escape_html(id_s), '"')
            )

        if len(dyn_class_ops) == 0:
            if static_classes.byte_length() > 0:
                self._emit_static_bytes(String(' class="', static_classes, '"'))
            elif seen_explicit_class:
                self._emit_static_bytes(StaticString(' class=""'))
        else:
            # Relocate any compound_class sub-slices that pointed into attr_bytes
            var final_dyn_classes = List[TemplateOp]()
            for ci in range(len(dyn_class_ops)):
                var cop = dyn_class_ops[ci]
                if case .compound_class(cs, ce) = cop:
                    var sub = List[TemplateOp]()
                    for j in range(Int(cs), Int(ce)):
                        sub.append(self.final_ops[j])
                    var relocated_sub = self._relocate_list_ops(sub, attr_bytes)
                    var ns, ne = self._flush_list_to_final(relocated_sub)
                    final_dyn_classes.append(TemplateOp.compound_class(ns, ne))
                else:
                    final_dyn_classes.append(cop)

            var ps, pe = self._flush_list_to_final(final_dyn_classes)
            var soff = UInt32(0)
            var slen = UInt32(0)
            if static_classes.byte_length() > 0:
                soff, slen = self._emit_rodata_only(static_classes)
            self._emit_op(TemplateOp.class_attr(soff, slen, ps, pe))

        self._relocate_and_replay_ops(attr_ops, attr_bytes)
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

        if is_svg_child and term == Byte(ord(";")):
            _ = self._advance()  # ';'
            self._emit_static_bytes(String("</", tag_name, ">"))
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
        var entering_raw_text = is_raw_text_tag != 0 and self.raw_text_mode == 0
        if is_raw_text_tag != 0:
            self.raw_text_mode = is_raw_text_tag
        if is_svg_root:
            self.svg_depth += 1

        if entering_raw_text:
            var raw_saved_ops = self.cur_ops^
            var raw_saved_coalesce = self.can_coalesce
            var raw_byte_start = self.bytes.byte_length()
            self.cur_ops = List[TemplateOp]()
            self.can_coalesce = False

            self._parse_nodes(stop_at_rbrace=True)

            var raw_ops = self.cur_ops^
            self.cur_ops = raw_saved_ops^
            self.can_coalesce = raw_saved_coalesce

            if is_svg_root:
                self.svg_depth -= 1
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

            var has_dynamic_raw = False
            if len(raw_ops) > 1:
                has_dynamic_raw = True
            elif len(raw_ops) == 1:
                if case .static_slice(_, _) = raw_ops[0]:
                    has_dynamic_raw = False
                else:
                    has_dynamic_raw = True

            if not has_dynamic_raw:
                var raw_end = self.bytes.byte_length()
                if raw_end > raw_byte_start:
                    # SAFETY: `self.bytes` stores valid UTF-8 written by this
                    # compiler and `raw_byte_start` precedes raw literal bytes.
                    var raw_copy = String(
                        StringSpan(
                            unsafe_from_utf8=self.bytes.as_bytes()[
                                raw_byte_start:raw_end
                            ]
                        )
                    )
                    self.bytes.resize(raw_byte_start)
                    if is_raw_text_tag == 1:
                        self._emit_static_bytes(
                            comptime_escape_raw_text[.script](raw_copy)
                        )
                    else:
                        self._emit_static_bytes(
                            comptime_escape_raw_text[.style](raw_copy)
                        )
            else:
                var bs, be = self._flush_list_to_final(raw_ops)
                self._emit_op(
                    TemplateOp.raw_text_block(is_raw_text_tag == 2, bs, be)
                )

            self._emit_static_bytes(String("</", tag_name, ">"))
            return

        self._parse_nodes(stop_at_rbrace=True)

        if is_svg_root:
            self.svg_depth -= 1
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

    def _parse_if_chain(
        mut self, start_line: Int, start_col: Int, directive_tok: StaticString
    ) -> Optional[TemplateOp]:
        """Parse `[not] <path> { then } [@elif ... | @else { else }]` and return `if_block` op.
        """
        self._skip_ws_and_comments()
        var negate = False
        var f_line = self.line
        var f_col = self.col

        # Peek for `not` keyword followed by whitespace
        var save_p = self.pos
        var save_l = self.line
        var save_c = self.col
        var maybe_not = self._read_field_ident()
        if maybe_not == "not" and not self._eof() and _is_ws(self._peek()):
            negate = True
            self._skip_ws_and_comments()
            f_line = self.line
            f_col = self.col
        else:
            self.pos = save_p
            self.line = save_l
            self.col = save_c

        var res_opt = self._parse_field_path()
        guard case .some((path, var display)) = res_opt^ else:
            return None

        var bq = _query_path[Self.T](self.scope_steps, path, _q_is_boolable)
        if not bq.flag:
            self._fail(
                .non_boolable_if_field,
                f_line,
                f_col,
                display.copy(),
                String(
                    "'",
                    directive_tok,
                    " ",
                    display,
                    "' requires field '",
                    display,
                    "' to conform to Boolable.",
                ),
            )
            return None

        self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("{")):
            self._fail(
                .expected_lbrace,
                self.line,
                self.col,
                String(directive_tok),
                String("Expected '{' to open '", directive_tok, "' body."),
            )
            return None
        _ = self._advance()  # '{'

        self.depth += 1
        if self.depth > _max_nesting:
            self._fail(
                .max_nesting_exceeded,
                self.line,
                self.col,
                String(directive_tok),
                String("Template nesting depth exceeded limit of 64."),
            )
            return None

        var then_s, then_e = self._parse_block(stop_at_rbrace=True)
        self.depth -= 1
        if self.error is not None:
            return None
        if self._eof() or self._peek() != Byte(ord("}")):
            self._fail(
                .unclosed_brace,
                start_line,
                start_col,
                String(directive_tok),
                String("Unclosed '{' in '", directive_tok, "' body."),
            )
            return None
        _ = self._advance()  # '}'

        var else_s = UInt16(0)
        var else_e = UInt16(0)

        # Look ahead for `@elif` or `@else`
        var saved_pos = self.pos
        var saved_line = self.line
        var saved_col = self.col
        self._skip_ws_and_comments()
        if not self._eof() and self._peek() == Byte(ord("@")):
            var d_line = self.line
            var d_col = self.col
            _ = self._advance()
            var next_kw = self._read_ident()
            if next_kw == "elif":
                var nested_opt = self._parse_if_chain(
                    d_line, d_col, StaticString("@elif")
                )
                guard case .some(nested_op) = nested_opt else:
                    return None
                var tmp = List[TemplateOp]()
                tmp.append(nested_op)
                else_s, else_e = self._flush_list_to_final(tmp)
            elif next_kw == "else":
                self._skip_ws_and_comments()
                # Also allow `@else @if ...`? Prefer `@elif`, check `{`
                if self._eof() or self._peek() != Byte(ord("{")):
                    self._fail(
                        .expected_lbrace,
                        self.line,
                        self.col,
                        String("@else"),
                        String(
                            "Expected '{' after '@else' (use '@elif' for"
                            " else-if chains)."
                        ),
                    )
                    return None
                _ = self._advance()
                self.depth += 1
                if self.depth > _max_nesting:
                    self._fail(
                        .max_nesting_exceeded,
                        self.line,
                        self.col,
                        String("@else"),
                        String("Template nesting depth exceeded limit of 64."),
                    )
                    return None
                else_s, else_e = self._parse_block(stop_at_rbrace=True)
                self.depth -= 1
                if self.error is not None:
                    return None
                if self._eof() or self._peek() != Byte(ord("}")):
                    self._fail(
                        .unclosed_brace,
                        d_line,
                        d_col,
                        String("@else"),
                        String("Unclosed '{' in '@else' body."),
                    )
                    return None
                _ = self._advance()
            else:
                self.pos = saved_pos
                self.line = saved_line
                self.col = saved_col
        else:
            self.pos = saved_pos
            self.line = saved_line
            self.col = saved_col

        return TemplateOp.if_block(path, negate, then_s, then_e, else_s, else_e)

    def _parse_match_directive(mut self, start_line: Int, start_col: Int):
        """Parse `@match <path> { .case[(bind)] { ... } ... [_ { ... }] }`."""
        comptime if Self.is_positional:
            self._fail(
                .named_slot_in_positional_template,
                start_line,
                start_col,
                String("@match"),
                String(
                    "'@match' is only supported in struct Template[T, ...]."
                ),
            )
            return

        self._skip_ws_and_comments()
        var p_line = self.line
        var p_col = self.col
        var res_opt = self._parse_field_path()
        guard case .some((path, var display)) = res_opt^ else:
            return

        var eq = _query_path[Self.T](self.scope_steps, path, _q_is_enum_like)
        if not eq.flag:
            self._fail(
                .non_enum_match_field,
                p_line,
                p_col,
                display^,
                String(
                    "'@match ",
                    display,
                    "' requires an EnumLike (enum, union, or Optional) field.",
                ),
            )
            return

        var num_cases = eq.int_val
        var is_exhaustive = eq.flag2

        self._skip_ws_and_comments()
        if self._eof() or self._peek() != Byte(ord("{")):
            self._fail(
                .expected_lbrace,
                self.line,
                self.col,
                String("@match"),
                String("Expected '{' to open '@match' block."),
            )
            return
        _ = self._advance()  # '{'

        self.depth += 1
        if self.depth > _max_nesting:
            self._fail(
                .max_nesting_exceeded,
                self.line,
                self.col,
                String("@match"),
                String("Template nesting depth exceeded limit of 64."),
            )
            return

        var arms = List[TemplateOp]()
        var seen_cases = List[Bool]()
        for _ in range(num_cases):
            seen_cases.append(False)
        var has_wildcard = False
        var slot_idx = UInt8(self.scope_depth)

        while True:
            self._skip_ws_and_comments()
            if self._eof():
                self.depth -= 1
                self._fail(
                    .unclosed_brace,
                    start_line,
                    start_col,
                    String("@match"),
                    String("Unclosed '{' in '@match' block."),
                )
                return

            var ch = self._peek()
            if ch == Byte(ord("}")):
                _ = self._advance()
                break

            var arm_line = self.line
            var arm_col = self.col

            if ch == Byte(ord("_")):
                _ = self._advance()
                if has_wildcard:
                    self.depth -= 1
                    self._fail(
                        .duplicate_match_case,
                        arm_line,
                        arm_col,
                        String("_"),
                        String("Duplicate wildcard '_' arm in '@match'."),
                    )
                    return
                has_wildcard = True
                self._skip_ws_and_comments()
                if self._eof() or self._peek() != Byte(ord("{")):
                    self.depth -= 1
                    self._fail(
                        .expected_lbrace,
                        self.line,
                        self.col,
                        String("_"),
                        String("Expected '{' after '_' wildcard in '@match'."),
                    )
                    return
                _ = self._advance()
                var bs, be = self._parse_block(stop_at_rbrace=True)
                if self.error is not None:
                    self.depth -= 1
                    return
                if self._eof() or self._peek() != Byte(ord("}")):
                    self.depth -= 1
                    self._fail(
                        .unclosed_brace,
                        arm_line,
                        arm_col,
                        String("_"),
                        String("Unclosed '{' in '@match' wildcard arm."),
                    )
                    return
                _ = self._advance()
                arms.append(TemplateOp.match_arm(Int16(-1), False, bs, be))
            elif ch == Byte(ord(".")):
                _ = self._advance()  # '.'
                var c_line = self.line
                var c_col = self.col
                var case_name = self._read_field_ident()
                if case_name.byte_length() == 0:
                    self.depth -= 1
                    self._fail(
                        .expected_ident,
                        c_line,
                        c_col,
                        String("."),
                        String("Expected case name after '.' in '@match'."),
                    )
                    return

                var cq = _query_path[Self.T](
                    self.scope_steps, path, _q_find_enum_case, case_name
                )
                if not cq.flag:
                    self.depth -= 1
                    self._fail(
                        .unknown_match_case,
                        c_line,
                        c_col,
                        String(".", case_name),
                        String(
                            "Type '",
                            cq.text_val,
                            "' has no case '.",
                            case_name,
                            "'.",
                        ),
                    )
                    return
                var c_idx = cq.int_val
                if seen_cases[c_idx]:
                    self.depth -= 1
                    self._fail(
                        .duplicate_match_case,
                        c_line,
                        c_col,
                        String(".", case_name),
                        String(
                            "Duplicate case '.", case_name, "' in '@match'."
                        ),
                    )
                    return
                seen_cases[c_idx] = True

                var arity_q = _query_path[Self.T](
                    self.scope_steps,
                    path,
                    _q_enum_case_arity,
                    StaticString(""),
                    c_idx,
                )
                var arity = arity_q.int_val

                # Optional payload binding `(var_name)` or `(_)`
                var has_binding = False
                var bind_name = StaticString("")
                self._skip_ws_and_comments()
                if not self._eof() and self._peek() == Byte(ord("(")):
                    var bl = self.line
                    var bc = self.col
                    _ = self._advance()  # '('
                    self._skip_ws_and_comments()
                    var bn = self._read_field_ident()
                    self._skip_ws_and_comments()
                    if self._eof() or self._peek() != Byte(ord(")")):
                        self.depth -= 1
                        self._fail(
                            .invalid_match_binding,
                            bl,
                            bc,
                            String(".", case_name),
                            String(
                                (
                                    "Expected single binding identifier and ')'"
                                    " after '."
                                ),
                                case_name,
                                "('.",
                            ),
                        )
                        return
                    _ = self._advance()  # ')'
                    if bn.byte_length() == 0:
                        if arity != 0:
                            self.depth -= 1
                            self._fail(
                                .invalid_match_binding,
                                bl,
                                bc,
                                String(".", case_name),
                                String(
                                    "Case '.",
                                    case_name,
                                    "' carries a payload; bind it as '.",
                                    case_name,
                                    "(x)' or discard with '.",
                                    case_name,
                                    "(_)'.",
                                ),
                            )
                            return
                    elif bn == "_":
                        if arity == 0:
                            self.depth -= 1
                            self._fail(
                                .invalid_match_binding,
                                bl,
                                bc,
                                String(".", case_name),
                                String(
                                    "Unit case '.",
                                    case_name,
                                    "' has no payload to discard.",
                                ),
                            )
                            return
                    else:
                        if arity == 0:
                            self.depth -= 1
                            self._fail(
                                .invalid_match_binding,
                                bl,
                                bc,
                                String(bn),
                                String(
                                    "Unit case '.",
                                    case_name,
                                    "' has no payload to bind to '",
                                    bn,
                                    "'.",
                                ),
                            )
                            return
                        if arity > 1:
                            self.depth -= 1
                            self._fail(
                                .invalid_match_binding,
                                bl,
                                bc,
                                String(bn),
                                String(
                                    "Case '.",
                                    case_name,
                                    (
                                        "' has a multi-element tuple payload;"
                                        " single-element payloads are"
                                        " supported."
                                    ),
                                ),
                            )
                            return
                        has_binding = True
                        bind_name = bn

                self._skip_ws_and_comments()
                if self._eof() or self._peek() != Byte(ord("{")):
                    self.depth -= 1
                    self._fail(
                        .expected_lbrace,
                        self.line,
                        self.col,
                        String(".", case_name),
                        String(
                            "Expected '{' to open '@match' arm for '.",
                            case_name,
                            "'.",
                        ),
                    )
                    return
                _ = self._advance()  # '{'

                var bs: UInt16
                var be: UInt16
                if has_binding:
                    if self.scope_depth >= _max_scope_depth:
                        self.depth -= 1
                        self._fail(
                            .max_scope_depth_exceeded,
                            arm_line,
                            arm_col,
                            String(bind_name),
                            String(
                                "Exceeded maximum nested '@for'/'@match' scope"
                                " depth of 4."
                            ),
                        )
                        return
                    var s = self.scope_depth
                    self.scope_steps[s] = _ScopeStep(2, path, UInt16(c_idx))
                    self.scope_var_names[s] = bind_name
                    self.scope_idx_names[s] = StaticString("")
                    self.scope_depth += 1
                    bs, be = self._parse_block(stop_at_rbrace=True)
                    self.scope_depth -= 1
                    self.scope_var_names[s] = StaticString("")
                    self.scope_steps[s] = _ScopeStep(0, FieldPath.root(), 0)
                else:
                    bs, be = self._parse_block(stop_at_rbrace=True)

                if self.error is not None:
                    self.depth -= 1
                    return
                if self._eof() or self._peek() != Byte(ord("}")):
                    self.depth -= 1
                    self._fail(
                        .unclosed_brace,
                        arm_line,
                        arm_col,
                        String(".", case_name),
                        String("Unclosed '{' in '@match' arm."),
                    )
                    return
                _ = self._advance()  # '}'
                arms.append(
                    TemplateOp.match_arm(Int16(c_idx), has_binding, bs, be)
                )
            else:
                self.depth -= 1
                self._fail(
                    .unexpected_token,
                    arm_line,
                    arm_col,
                    String(self._slice_utf8_char(self.pos)),
                    String(
                        "Expected '.case' or '_' arm inside '@match' block."
                    ),
                )
                return

        self.depth -= 1

        if is_exhaustive and not has_wildcard:
            for ci in range(num_cases):
                if not seen_cases[ci]:
                    var cname_q = _query_path[Self.T](
                        self.scope_steps,
                        path,
                        _q_enum_case_name,
                        StaticString(""),
                        ci,
                    )
                    self._fail(
                        .non_exhaustive_match,
                        start_line,
                        start_col,
                        display^,
                        String(
                            "Non-exhaustive '@match ",
                            display,
                            "': missing case '.",
                            cname_q.text_val,
                            "' (add the arm or a '_' wildcard).",
                        ),
                    )
                    return

        var arms_s, arms_e = self._flush_list_to_final(arms)
        self._emit_op(TemplateOp.match_block(path, slot_idx, arms_s, arms_e))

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
            if _is_quote(self._peek()):
                var lit_opt = self._read_string_lit()
                guard case .some(lit) = lit_opt else:
                    return
                self._emit_static_bytes(lit)
                return
            if self._peek() == Byte(ord("{")):
                var mode = SlotMode.raw_html
                if self.raw_text_mode == 1:
                    mode = SlotMode.raw_script
                elif self.raw_text_mode == 2:
                    mode = SlotMode.raw_style
                self._parse_slot(mode)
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
            var if_opt = self._parse_if_chain(
                start_line, start_col, StaticString("@if")
            )
            guard case .some(if_op) = if_opt else:
                return
            self._emit_op(if_op)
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
            if self.scope_depth >= _max_scope_depth:
                self._fail(
                    .max_scope_depth_exceeded,
                    start_line,
                    start_col,
                    String("@for"),
                    String(
                        "Exceeded maximum nested '@for'/'@match' scope depth"
                        " of 4."
                    ),
                )
                return

            self._skip_ws_and_comments()
            var first_var = self._read_field_ident()
            if first_var.byte_length() == 0:
                self._fail(
                    .expected_ident,
                    self.line,
                    self.col,
                    String("@for"),
                    String("Expected loop variable name after '@for'."),
                )
                return

            var idx_var = StaticString("")
            var item_var = first_var
            self._skip_ws_and_comments()
            if not self._eof() and self._peek() == Byte(ord(",")):
                _ = self._advance()  # ','
                self._skip_ws_and_comments()
                idx_var = first_var
                item_var = self._read_field_ident()
                if item_var.byte_length() == 0:
                    self._fail(
                        .expected_ident,
                        self.line,
                        self.col,
                        String(","),
                        String(
                            "Expected item variable name after ',' in '@for"
                            " i, item in ...'."
                        ),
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
                    String(
                        "Expected 'in' keyword in '@for [i,] item in field'."
                    ),
                )
                return

            self._skip_ws_and_comments()
            var list_line = self.line
            var list_col = self.col
            var res_opt = self._parse_field_path()
            guard case .some((list_path, var list_display)) = res_opt^ else:
                return

            var iq = _query_path[Self.T](
                self.scope_steps, list_path, _q_is_iterable
            )
            if not iq.flag:
                self._fail(
                    .non_iterable_for_field,
                    list_line,
                    list_col,
                    list_display.copy(),
                    String(
                        "Field '",
                        list_display,
                        "' does not conform to _RefVisit or Iterable.",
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

            self.depth += 1
            if self.depth > _max_nesting:
                self._fail(
                    .max_nesting_exceeded,
                    self.line,
                    self.col,
                    String("@for"),
                    String("Template nesting depth exceeded limit of 64."),
                )
                return

            var slot = self.scope_depth
            self.scope_steps[slot] = _ScopeStep(1, list_path, 0)
            self.scope_var_names[slot] = item_var
            self.scope_idx_names[slot] = idx_var
            self.scope_depth += 1

            var body_s, body_e = self._parse_block(stop_at_rbrace=True)

            self.scope_depth -= 1
            self.scope_var_names[slot] = StaticString("")
            self.scope_idx_names[slot] = StaticString("")
            self.scope_steps[slot] = _ScopeStep(0, FieldPath.root(), 0)
            self.depth -= 1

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

            # Optional `@empty { ... }` fallback
            var empty_s = UInt16(0)
            var empty_e = UInt16(0)
            var saved_pos = self.pos
            var saved_line = self.line
            var saved_col = self.col
            self._skip_ws_and_comments()
            if not self._eof() and self._peek() == Byte(ord("@")):
                var e_line = self.line
                var e_col = self.col
                _ = self._advance()
                var maybe_empty = self._read_ident()
                if maybe_empty == "empty":
                    self._skip_ws_and_comments()
                    if self._eof() or self._peek() != Byte(ord("{")):
                        self._fail(
                            .expected_lbrace,
                            self.line,
                            self.col,
                            String("@empty"),
                            String("Expected '{' after '@empty'."),
                        )
                        return
                    _ = self._advance()
                    self.depth += 1
                    if self.depth > _max_nesting:
                        self._fail(
                            .max_nesting_exceeded,
                            self.line,
                            self.col,
                            String("@empty"),
                            String(
                                "Template nesting depth exceeded limit of 64."
                            ),
                        )
                        return
                    empty_s, empty_e = self._parse_block(stop_at_rbrace=True)
                    self.depth -= 1
                    if self.error is not None:
                        return
                    if self._eof() or self._peek() != Byte(ord("}")):
                        self._fail(
                            .unclosed_brace,
                            e_line,
                            e_col,
                            String("@empty"),
                            String("Unclosed '{' in '@empty' body."),
                        )
                        return
                    _ = self._advance()
                else:
                    self.pos = saved_pos
                    self.line = saved_line
                    self.col = saved_col
            else:
                self.pos = saved_pos
                self.line = saved_line
                self.col = saved_col

            self._emit_op(
                TemplateOp.for_block(
                    list_path, UInt8(slot), body_s, body_e, empty_s, empty_e
                )
            )
            return

        if kw == "match":
            self._parse_match_directive(start_line, start_col)
            return

        if kw == "elif" or kw == "else" or kw == "empty":
            self._fail(
                .unmatched_directive,
                start_line,
                start_col,
                String("@", kw),
                String(
                    "Unexpected '@",
                    kw,
                    "' without a matching preceding '@if' or '@for'.",
                ),
            )
            return

        self._fail(
            .unexpected_token,
            start_line,
            start_col,
            String("@", kw),
            String(
                "Unknown directive '@",
                kw,
                (
                    "'. Supported: @doctype, @raw, @if, @elif, @else, @for,"
                    " @empty, @match."
                ),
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

            if _is_quote(b):
                if self.raw_text_mode != 0:
                    # Coalesce adjacent static string literals inside `<script>`/`<style>`
                    # BEFORE raw-text escaping so `"<" "/script>"` cannot split-bypass!
                    var combined = String()
                    while not self._eof() and _is_quote(self._peek()):
                        var lit_opt = self._read_string_lit()
                        guard case .some(lit) = lit_opt else:
                            return
                        combined += lit
                        var sp = self.pos
                        var sl = self.line
                        var sc = self.col
                        self._skip_ws_and_comments()
                        if self._eof() or not _is_quote(self._peek()):
                            self.pos = sp
                            self.line = sl
                            self.col = sc
                            break
                    self._emit_static_bytes(combined)
                else:
                    var lit_opt = self._read_string_lit()
                    guard case .some(lit) = lit_opt else:
                        return
                    self._emit_static_bytes(comptime_escape_html(lit))
            elif b == Byte(ord("{")):
                var mode = SlotMode.html_text
                if self.raw_text_mode == 1:
                    mode = SlotMode.raw_script
                elif self.raw_text_mode == 2:
                    mode = SlotMode.raw_style
                self._parse_slot(mode)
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
                    String(self._slice_utf8_char(self.pos)),
                    String(
                        "Unexpected character in template; expected tag, string"
                        " literal, '{slot}', or '@directive'."
                    ),
                )
                return

    def run(mut self):
        var rs, re = self._parse_block(stop_at_rbrace=False)
        self.root_start = Int(rs)
        self.root_end = Int(re)


# ===-----------------------------------------------------------------------===#
# Two-pass comptime compiler entry points (Pass 1 measure, Pass 2 unified emit)
# ===-----------------------------------------------------------------------===#


def compile_measure[
    T: AnyType, dsl: StaticString, is_positional: Bool, strict_attrs: Bool
]() -> CompileOutcome:
    """Pass 1: strictly validate `dsl` and return exact `.rodata` & op sizes or `CompileError`.
    """
    var compiler = _DslCompiler[T, is_positional, strict_attrs](dsl)
    compiler.run()
    if case .some(err) = compiler.error:
        return CompileOutcome.err(err.copy())
    return CompileOutcome.ok(
        CompiledHeader(
            byte_len=compiler.bytes.byte_length(),
            op_count=len(compiler.final_ops),
            root_start=compiler.root_start,
            root_end=compiler.root_end,
            slot_count=compiler.slot_count,
        )
    )


def compile_emit[
    T: AnyType,
    dsl: StaticString,
    is_positional: Bool,
    strict_attrs: Bool,
    buf_len: Int,
    arr_len: Int,
]() -> CompiledPlan[buf_len, arr_len]:
    """Pass 2: single-pass emission of both `.rodata` bytes and flat-block `TemplateOp`s.
    """
    var compiler = _DslCompiler[T, is_positional, strict_attrs](dsl)
    compiler.run()
    var b_out = Array[Byte, buf_len](fill=0)
    var b_span = compiler.bytes.as_bytes()
    for i in range(len(b_span)):
        b_out[i] = b_span[i]
    var o_out = StaticTuple[TemplateOp, arr_len](
        fill=TemplateOp.static_slice(0, 0)
    )
    for i in range(len(compiler.final_ops)):
        o_out[i] = compiler.final_ops[i]
    return CompiledPlan[buf_len, arr_len](b_out^, o_out)
