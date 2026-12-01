"""Zero-cost runtime unrollers for struct-bound `Template` and positional `html`."""

from std.builtin.enum_like import EnumLike
from std.builtin.globals import global_constant
from std.builtin.rebind import downcast
from std.builtin.tuple import __TupleLike
from std.builtin.variadics import TypeList
from std.reflection import reflect
from std.utils import StaticTuple

from ..core.escape import EscapingWriter
from ..core.render import (
    Markup,
    Render,
    is_html_value_renderable,
    write_html_value,
)
from .ir import CompileOutcome, TemplateOp
from .parser import compile_emit_bytes, compile_emit_ops, compile_measure


# ===-----------------------------------------------------------------------===#
# Zero-overhead compile-time field & attribute emitters
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _write_slot_val[
    T: AnyType, is_raw: Bool
](value: T, mut writer: Some[Writer]):
    comptime if is_raw:
        comptime if conforms_to(T, Render):
            value.render_to(writer)
        elif conforms_to(T, Writable):
            value.write_to(writer)
        else:
            comptime assert False, String(
                t"@raw slot type '{reflect[T].name()}' must conform to Render"
                t" or Writable."
            )
    else:
        write_html_value(value, writer)


@inline(.always)
def _write_opt_attr_val[
    T: AnyType
](prefix: StaticString, value: T, mut writer: Some[Writer]):
    comptime assert conforms_to(T, EnumLike)
    comptime SomeTuple = TypeList[
        Trait=AnyType, downcast[T, EnumLike]._enum_case_types
    ]()[1]
    comptime assert conforms_to(SomeTuple, __TupleLike)
    comptime InnerTypes = TypeList[
        Trait=AnyType, downcast[SomeTuple, __TupleLike].__element_types
    ]()
    comptime assert SomeTuple == Tuple[*InnerTypes] and InnerTypes.length == 1
    comptime assert conforms_to(InnerTypes[0], Writable), String(
        t"Optional attribute inner type '{reflect[InnerTypes[0]].name()}' must"
        t" conform to Writable."
    )

    if value._get_enum_discriminant() == 1:
        ref payload = value._unsafe_get_enum_payload[1]()
        writer.write_string(prefix)
        var esc = EscapingWriter(Pointer(to=writer))
        payload[0].write_to(esc)
        writer.write_string(StaticString('"'))


@inline(.always)
def _field_truthy[T: AnyType, idx: Int](value: T) -> Bool:
    comptime FieldType = reflect[T].field_types()[idx]
    comptime assert conforms_to(FieldType, Boolable)
    return Bool(reflect[T].field_ref[idx](value))


@inline(.always)
def _rodata_slice(
    rodata: ImmPointer[Byte, ImmStaticOrigin], off: UInt32, length: UInt32
) -> StaticString:
    return StaticString(
        unsafe_from_utf8=Span(
            unsafe_ptr=rodata.unsafe_offset(Int(off)), length=Int(length)
        )
    )


# ===-----------------------------------------------------------------------===#
# Recursive compile-time unroller (zero bytecode interpreter at runtime!)
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _emit_struct_seq[
    RootT: AnyType,
    LoopT: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    idx: Int,
    end: Int,
](
    root: RootT,
    loop_item: LoopT,
    rodata: ImmPointer[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime if idx >= end:
        return

    comptime op = ops[idx]
    comptime match op:
        case .static_slice(off, length):
            writer.write_string(_rodata_slice(rodata, off, length))
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .field_slot(fidx, is_raw):
            _write_slot_val[is_raw=is_raw](
                reflect[RootT].field_ref[Int(fidx)](root), writer
            )
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .nested_field_slot(pidx, cidx, is_raw):
            comptime ParentT = reflect[RootT].field_types()[Int(pidx)]
            ref parent_ref = reflect[RootT].field_ref[Int(pidx)](root)
            _write_slot_val[is_raw=is_raw](
                reflect[ParentT].field_ref[Int(cidx)](parent_ref), writer
            )
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .loop_var_slot(is_raw):
            _write_slot_val[is_raw=is_raw](loop_item, writer)
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .loop_var_field_slot(sidx, is_raw):
            _write_slot_val[is_raw=is_raw](
                reflect[LoopT].field_ref[Int(sidx)](loop_item), writer
            )
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .bool_attr_slot(off, length, fidx):
            if _field_truthy[RootT, Int(fidx)](root):
                writer.write_string(_rodata_slice(rodata, off, length))
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .opt_attr_slot(off, length, fidx):
            _write_opt_attr_val(
                _rodata_slice(rodata, off, length),
                reflect[RootT].field_ref[Int(fidx)](root),
                writer,
            )
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .loop_bool_attr_slot(off, length, sidx):
            if _field_truthy[LoopT, Int(sidx)](loop_item):
                writer.write_string(_rodata_slice(rodata, off, length))
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .loop_opt_attr_slot(off, length, sidx):
            _write_opt_attr_val(
                _rodata_slice(rodata, off, length),
                reflect[LoopT].field_ref[Int(sidx)](loop_item),
                writer,
            )
            _emit_struct_seq[RootT, LoopT, ops_len, ops, idx + 1, end](
                root, loop_item, rodata, writer
            )

        case .if_block(fidx, then_s, then_e, else_s, else_e):
            if _field_truthy[RootT, Int(fidx)](root):
                _emit_struct_seq[
                    RootT, LoopT, ops_len, ops, Int(then_s), Int(then_e)
                ](root, loop_item, rodata, writer)
            else:
                _emit_struct_seq[
                    RootT, LoopT, ops_len, ops, Int(else_s), Int(else_e)
                ](root, loop_item, rodata, writer)
            _emit_struct_seq[RootT, LoopT, ops_len, ops, Int(else_e), end](
                root, loop_item, rodata, writer
            )

        case .loop_if_block(sidx, then_s, then_e, else_s, else_e):
            if _field_truthy[LoopT, Int(sidx)](loop_item):
                _emit_struct_seq[
                    RootT, LoopT, ops_len, ops, Int(then_s), Int(then_e)
                ](root, loop_item, rodata, writer)
            else:
                _emit_struct_seq[
                    RootT, LoopT, ops_len, ops, Int(else_s), Int(else_e)
                ](root, loop_item, rodata, writer)
            _emit_struct_seq[RootT, LoopT, ops_len, ops, Int(else_e), end](
                root, loop_item, rodata, writer
            )

        case .for_block(fidx, body_s, body_e):
            comptime CollT = reflect[RootT].field_types()[Int(fidx)]
            comptime assert conforms_to(CollT, Iterable)
            ref coll = reflect[RootT].field_ref[Int(fidx)](root)
            comptime assert conforms_to(
                downcast[CollT, Iterable].IteratorType[origin_of(coll)].Element,
                Deinitable,
            ), "Iterable element type in '@for' must conform to Deinitable."
            for item in coll:
                _emit_struct_seq[
                    RootT, type_of(item), ops_len, ops, Int(body_s), Int(body_e)
                ](root, item, rodata, writer)
            _emit_struct_seq[RootT, LoopT, ops_len, ops, Int(body_e), end](
                root, loop_item, rodata, writer
            )

        case .arg_slot(_, _):
            comptime assert (
                False
            ), "Unexpected positional arg_slot in struct Template"


# ===-----------------------------------------------------------------------===#
# Public struct-bound `Template[T, dsl]`
# ===-----------------------------------------------------------------------===#


struct Template[T: AnyType, dsl: StaticString, *, strict_attrs: Bool = True]:
    """Compile-time compiled, strictly validated Maud-style HTML template for struct `T`.

    Compilation FAILS (`comptime assert`) if the template has any syntax error,
    unknown tag/attribute, void tag with children, missing field, or wrong
    field trait conformance. At runtime, executes as straight-line `.rodata`
    writes and direct `reflect[T].field_ref` reads with zero parsing overhead.
    """

    @staticmethod
    def validate():
        """Force compile-time validation of `dsl` against `T`."""
        comptime outcome = compile_measure[
            Self.T, Self.dsl, False, Self.strict_attrs
        ]()
        comptime assert outcome.is_ok(), outcome.error_message()

    @staticmethod
    def render_to(value: Self.T, mut writer: Some[Writer]):
        """Stream rendered HTML for `value` directly into `writer`."""
        comptime outcome = compile_measure[
            Self.T, Self.dsl, False, Self.strict_attrs
        ]()
        comptime assert outcome.is_ok(), outcome.error_message()
        comptime guard case .ok(header) = outcome else:
            return

        comptime buf_len = max(header.byte_len, 1)
        comptime arr_len = max(header.op_count, 1)
        comptime bytes = compile_emit_bytes[
            Self.T, Self.dsl, False, Self.strict_attrs, buf_len
        ]()
        comptime ops = compile_emit_ops[
            Self.T, Self.dsl, False, Self.strict_attrs, arr_len
        ]()
        ref rodata = global_constant[bytes]()
        var rodata_ptr = Pointer(to=rodata).unsafe_bitcast[Byte]()

        _emit_struct_seq[Self.T, NoneType, arr_len, ops, 0, header.op_count](
            value, None, rodata_ptr, writer
        )

    @staticmethod
    def render(value: Self.T) -> Markup:
        """Render `value` into an owned `Markup` string pre-sized from `.rodata` length.
        """
        comptime outcome = compile_measure[
            Self.T, Self.dsl, False, Self.strict_attrs
        ]()
        comptime assert outcome.is_ok(), outcome.error_message()
        comptime guard case .ok(header) = outcome else:
            return Markup()

        var out = String(capacity_bytes=header.byte_len)
        Self.render_to(value, out)
        return Markup(out^)


struct BoundTemplate[
    T: Movable & Deinitable, dsl: StaticString, *, strict_attrs: Bool = True
](Copyable where conforms_to(T, Copyable), Deinitable, Movable, Render):
    """Composable `Render` node pairing a struct instance with a `Template`."""

    var value: Self.T

    def __init__(out self, var value: Self.T):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].validate()
        self.value = value^

    def render_to(self, mut writer: Some[Writer]):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].render_to(
            self.value, writer
        )


# ===-----------------------------------------------------------------------===#
# Public positional `html[dsl](arg0, arg1, ...)`
# ===-----------------------------------------------------------------------===#


struct PositionalTemplate[dsl: StaticString, strict_attrs: Bool, *Ts: AnyType](
    Copyable where Ts.all_conforms_to[Copyable](),
    Deinitable where Ts.all_conforms_to[Deinitable](),
    Movable where Ts.all_conforms_to[Movable](),
    Render,
):
    """Compile-time validated positional Maud-style template `html[dsl](a, b, ...)`.
    """

    var args: Tuple[*Self.Ts]

    def __init__(
        out self, var *args: *Self.Ts
    ) where Self.Ts.all_conforms_to[Movable]():
        comptime outcome = compile_measure[
            NoneType, Self.dsl, True, Self.strict_attrs
        ]()
        comptime assert outcome.is_ok(), outcome.error_message()
        comptime guard case .ok(header) = outcome else:
            self.args = Tuple[*Self.Ts](*args^)
            return
        comptime assert header.slot_count == Self.Ts.length, String(
            "moud html[...] slot count mismatch: template has ",
            header.slot_count,
            " '{}' slot(s), but ",
            Self.Ts.length,
            " argument(s) were passed.",
        )
        comptime for i in range(Self.Ts.length):
            comptime assert is_html_value_renderable[Self.Ts[i]](), String(
                t"Argument {i} of html[...] has unrenderable type"
                t" '{reflect[Self.Ts[i]].name()}'."
            )
        self.args = Tuple[*Self.Ts](*args^)

    def render_to(self, mut writer: Some[Writer]):
        comptime outcome = compile_measure[
            NoneType, Self.dsl, True, Self.strict_attrs
        ]()
        comptime assert outcome.is_ok(), outcome.error_message()
        comptime guard case .ok(header) = outcome else:
            return

        comptime buf_len = max(header.byte_len, 1)
        comptime arr_len = max(header.op_count, 1)
        comptime bytes = compile_emit_bytes[
            NoneType, Self.dsl, True, Self.strict_attrs, buf_len
        ]()
        comptime ops = compile_emit_ops[
            NoneType, Self.dsl, True, Self.strict_attrs, arr_len
        ]()
        ref rodata = global_constant[bytes]()
        var rodata_ptr = Pointer(to=rodata).unsafe_bitcast[Byte]()

        comptime for i in range(header.op_count):
            comptime op = ops[i]
            comptime match op:
                case .static_slice(off, length):
                    writer.write_string(_rodata_slice(rodata_ptr, off, length))
                case .arg_slot(slot_idx, is_raw):
                    _write_slot_val[is_raw=is_raw](
                        self.args[Int(slot_idx)], writer
                    )
                case _:
                    comptime assert False, "Unexpected op in PositionalTemplate"


def html[
    dsl: StaticString, *Ts: AnyType, strict_attrs: Bool = True
](var *args: *Ts) -> PositionalTemplate[
    dsl, strict_attrs, *Ts
] where Ts.all_conforms_to[Movable]():
    """Compile and bind a positional Maud-style HTML template at compile time.
    """
    return PositionalTemplate[dsl, strict_attrs, *Ts](*args^)
