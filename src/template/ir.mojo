"""Closed compile-time IR (`ErrorKind`, `CompileError`, `TemplateOp`, `CompileOutcome`)."""


__enum ErrorKind(Writable):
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


@fieldwise_init
struct CompileError(Copyable, Deinitable, Movable, Writable):
    """Structured compile-time diagnostic with exact template `line:col` location.
    """

    var kind: ErrorKind
    var line: Int
    var col: Int
    var token: String
    var hint: String

    def format_diagnostic(self) -> String:
        return String(
            "moud template compile error at line ",
            self.line,
            ", col ",
            self.col,
            " [",
            self.kind,
            "]: '",
            self.token,
            "' — ",
            self.hint,
        )


__union TemplateOp(
    Equatable, ImplicitlyCopyable, TrivialRegisterPassable, Writable
):
    """Trivial compile-time template IR unrolled via `comptime match` (zero runtime VM).
    """

    # (byte_offset, byte_len) inside global_constant `.rodata` byte array
    case static_slice(UInt32, UInt32)
    # Positional argument slot: (arg_idx, is_raw)
    case arg_slot(UInt16, Bool)
    # Root struct field slot: (field_idx, is_raw)
    case field_slot(UInt16, Bool)
    # 2-level nested root struct field slot `a.b`: (parent_idx, child_idx, is_raw)
    case nested_field_slot(UInt16, UInt16, Bool)
    # Active `@for` loop variable `{item}`: (is_raw)
    case loop_var_slot(Bool)
    # Active `@for` loop variable field `{item.sub}`: (sub_field_idx, is_raw)
    case loop_var_field_slot(UInt16, Bool)
    # Conditional boolean attribute `disabled?={flag}` on root: (attr_off, attr_len, field_idx)
    case bool_attr_slot(UInt32, UInt32, UInt16)
    # Optional value attribute `title?={maybe}` on root: (prefix_off, prefix_len, field_idx)
    case opt_attr_slot(UInt32, UInt32, UInt16)
    # Conditional boolean attribute `disabled?={item.flag}` in loop: (attr_off, attr_len, sub_idx)
    case loop_bool_attr_slot(UInt32, UInt32, UInt16)
    # Optional value attribute `title?={item.maybe}` in loop: (prefix_off, prefix_len, sub_idx)
    case loop_opt_attr_slot(UInt32, UInt32, UInt16)
    # `@if field { then } @else { else }`: (field_idx, then_s, then_e, else_s, else_e)
    case if_block(UInt16, UInt16, UInt16, UInt16, UInt16)
    # `@if item.field { then } @else { else }`: (sub_idx, then_s, then_e, else_s, else_e)
    case loop_if_block(UInt16, UInt16, UInt16, UInt16, UInt16)
    # `@for item in list_field { body }`: (list_field_idx, body_s, body_e)
    case for_block(UInt16, UInt16, UInt16)


@fieldwise_init
struct CompiledHeader(ImplicitlyCopyable, TrivialRegisterPassable):
    """Fixed sizes returned by Pass 1 so Pass 2 allocates exact `StaticTuple`s.
    """

    var byte_len: Int
    var op_count: Int
    var slot_count: Int


__union CompileOutcome(Copyable, Deinitable, Movable):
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

    def error_message(self) -> String:
        match self:
            case .ok(_):
                return String("")
            case .err(e):
                return e.format_diagnostic()
