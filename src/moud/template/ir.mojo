"""Closed compile-time IR (`ErrorKind`, `CompileError`, `SlotMode`, `FieldPath`, `TemplateOp`, `CompiledPlan`, `CompileOutcome`)."""

from std.utils import StaticTuple


enum ErrorKind(Writable):
    """Exhaustive set of compile-time Maud DSL validation errors."""

    case unexpected_token
    case unterminated_string
    case unclosed_brace
    case unexpected_rbrace
    case expected_lbrace
    case expected_semicolon
    case expected_ident
    case expected_in_keyword
    case expected_attr_value
    case unknown_tag
    case void_tag_with_children
    case container_tag_missing_body
    case unknown_attr
    case invalid_attr_name
    case duplicate_attr
    case duplicate_id_selector
    case unknown_field
    case nested_field_not_struct
    case non_boolable_if_field
    case non_iterable_for_field
    case non_optional_attr_field
    case non_boolable_attr_field
    case unrenderable_field
    case positional_slot_in_struct_template
    case named_slot_in_positional_template
    case slot_count_mismatch
    case nested_for_not_supported
    case invalid_slot_syntax
    case max_nesting_exceeded
    case bool_attr_value_slot
    case unrenderable_attr_field
    case field_path_too_deep
    case non_enum_match_field
    case unknown_match_case
    case duplicate_match_case
    case non_exhaustive_match
    case invalid_match_binding
    case unmatched_directive
    case invalid_positional_index
    case max_scope_depth_exceeded


@fieldwise_init
struct CompileError(Copyable, Writable):
    """Structured compile-time diagnostic with exact template `line:col` and source excerpt.
    """

    var kind: ErrorKind
    var line: Int
    var col: Int
    var token: String
    var hint: String
    var source_line: String

    def format_diagnostic(self) -> String:
        var out = String(
            t"moud template compile error at line {self.line}, col {self.col}"
            t" [{self.kind}]: '{self.token}' — {self.hint}"
        )
        if self.source_line.byte_length() > 0:
            var line_str = String(self.line)
            var line_w = line_str.byte_length()
            out += "\n  "
            out += line_str
            out += " | "
            out += self.source_line
            out += "\n  "
            for _ in range(line_w):
                out += " "
            out += " | "
            var caret_pad = max(self.col - 1, 0)
            for _ in range(caret_pad):
                out += " "
            out += "^"
        return out^


enum SlotMode(Writable):
    """Escaping and rendering context for an interpolated template slot."""

    case html_text
    case html_attr
    case raw_html
    case raw_script
    case raw_style


@fieldwise_init
struct FieldPath(Equatable, TrivialRegisterPassable, Writable):
    """Compact compile-time value path across root struct or active `@for`/`@match` scopes.

    `scope` encoding:
    - `0`: root struct `T`
    - `1..4`: active scope binding slot `0..3` (`@for` item or `@match` payload)
    - `11..14`: loop index `Int` for active `@for` slot `0..3`

    `depth` (`0..4`) gives the number of `.field` hops in `(f0, f1, f2, f3)`.
    """

    var scope: UInt8
    var depth: UInt8
    var f0: UInt16
    var f1: UInt16
    var f2: UInt16
    var f3: UInt16

    @staticmethod
    def root() -> Self:
        return Self(0, 0, 0, 0, 0, 0)

    @staticmethod
    def scoped(scope: UInt8) -> Self:
        return Self(scope, 0, 0, 0, 0, 0)

    def with_field(self, idx: UInt16) -> Self:
        var res = self
        match res.depth:
            case 0:
                res.f0 = idx
            case 1:
                res.f1 = idx
            case 2:
                res.f2 = idx
            case 3:
                res.f3 = idx
            case _:
                pass
        res.depth += 1
        return res

    @inline(.always)
    def field_at(self, step: Int) -> Int:
        match step:
            case 0:
                return Int(self.f0)
            case 1:
                return Int(self.f1)
            case 2:
                return Int(self.f2)
            case _:
                return Int(self.f3)


union TemplateOp(Equatable, TrivialRegisterPassable, Writable):
    """Trivial compile-time template IR unrolled via flat `comptime for` (zero runtime VM).
    """

    # Static HTML bytes: (byte_offset, byte_len) inside global_constant `.rodata`
    case static_slice(UInt32, UInt32)
    # Positional argument slot: (arg_idx, mode)
    case arg_slot(UInt16, SlotMode)
    # Positional conditional boolean attr `disabled?={}`: (rodata_off, rodata_len, arg_idx)
    case pos_bool_attr(UInt32, UInt32, UInt16)
    # Positional optional value attr `title?={}`: (prefix_off, prefix_len, arg_idx)
    case pos_opt_attr(UInt32, UInt32, UInt16)
    # Positional dual bool/optional attr `hidden?={}` / `download?={}`: (attr_off, attr_len, arg_idx)
    case pos_dual_attr(UInt32, UInt32, UInt16)
    # Positional conditional class `.active?={}` inside `class_attr`: (cls_off, cls_len, arg_idx)
    case pos_cond_class(UInt32, UInt32, UInt16)
    # Positional dynamic class `class={}` inside `class_attr`: (arg_idx)
    case pos_dyn_class(UInt16)
    # Positional optional class `class?={}` inside `class_attr`: (arg_idx)
    case pos_opt_class(UInt16)
    # Unified struct/loop/match value slot: (path, mode)
    case path_slot(FieldPath, SlotMode)
    # Conditional boolean attribute `disabled?={path}`: (attr_off, attr_len, path)
    case bool_attr(UInt32, UInt32, FieldPath)
    # Optional value attribute `title?={path}`: (prefix_off, prefix_len, path)
    case opt_attr(UInt32, UInt32, FieldPath)
    # Dynamic merged class attribute: (static_cls_off, static_cls_len, parts_s, parts_e)
    case class_attr(UInt32, UInt32, UInt16, UInt16)
    # Conditional class `.active?={path}` inside `class_attr`: (cls_off, cls_len, path)
    case cond_class(UInt32, UInt32, FieldPath)
    # Dynamic class `class={path}` inside `class_attr`: (path)
    case dyn_class(FieldPath)
    # Optional class `class?={path}` inside `class_attr`: (path)
    case opt_class(FieldPath)
    # Compound class `class=("a " {slot})` inside `class_attr`: (body_s, body_e)
    case compound_class(UInt16, UInt16)
    # Raw-text `<script>` / `<style>` body guarded by one continuous RawTextWriter: (is_style, body_s, body_e)
    case raw_text_block(Bool, UInt16, UInt16)
    # `@if [not] path { then } @else { else }`: (path, negate, then_s, then_e, else_s, else_e)
    case if_block(FieldPath, Bool, UInt16, UInt16, UInt16, UInt16)
    # `@for [i,] item in path { body } [@empty { empty }]`: (path, slot, body_s, body_e, empty_s, empty_e)
    case for_block(FieldPath, UInt8, UInt16, UInt16, UInt16, UInt16)
    # `@match path { arms... }`: (path, slot, arms_s, arms_e)
    case match_block(FieldPath, UInt8, UInt16, UInt16)
    # Match arm entry in `[arms_s..arms_e)`: (case_idx [-1 = wildcard `_`], has_binding, body_s, body_e)
    case match_arm(Int16, Bool, UInt16, UInt16)


@fieldwise_init
struct CompiledHeader(TrivialRegisterPassable):
    """Fixed sizes returned by Pass 1 so Pass 2 allocates exact `.rodata` & IR storage.
    """

    var byte_len: Int
    var op_count: Int
    var root_start: Int
    var root_end: Int
    var slot_count: Int


@fieldwise_init
struct CompiledPlan[buf_len: Int, arr_len: Int](Copyable):
    """Combined Pass 2 output holding both `.rodata` bytes and flat-block IR ops.
    """

    var bytes: Array[Byte, Self.buf_len]
    var ops: StaticTuple[TemplateOp, Self.arr_len]


union CompileOutcome(Copyable):
    """Total, non-raising result of compiling a Maud DSL template at `comptime`.
    """

    case ok(CompiledHeader)
    case err(CompileError)

    def is_ok(self) -> Bool:
        match self:
            case .ok(_):
                return True
            case .err(_):
                return False

    def byte_len_or_zero(self) -> Int:
        match self:
            case .ok(h):
                return h.byte_len
            case .err(_):
                return 0

    def error_message(self) -> String:
        match self:
            case .ok(_):
                return String("")
            case .err(e):
                return e.format_diagnostic()
