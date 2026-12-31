"""Zero-cost flat-block runtime unrollers for struct-bound `Template`, `BorrowedTemplate`, `BoundTemplate`, and positional `html`."""

from std.collections import ImmSpan
from std.reflection import reflect
from std.utils import StaticTuple

from .._compat import (
    EnumLike,
    OptionalInner,
    TypeList,
    __TupleLike,
    downcast,
    global_constant,
    is_optional_type,
    optional_is_some,
    optional_some_ref,
)
from ..core import (
    EscapingWriter,
    Markup,
    RawTextWriter,
    Render,
    _RefVisit,
    write_html_value,
    write_raw_text_value,
)
from ..vocab import (
    _WireWritable,
    enum_wire_name_by_idx,
    enum_wire_name_runtime,
)
from .ir import (
    CompileOutcome,
    ErrorKind,
    FieldPath,
    SlotMode,
    TemplateOp,
)
from .parser import (
    _type_is_attr_renderable,
    _type_is_text_renderable,
    compile_emit,
    compile_measure,
)


# ===-----------------------------------------------------------------------===#
# Zero-overhead compile-time value, enum, attribute & class emitters
# ===-----------------------------------------------------------------------===#


@fieldwise_init
struct _EmptyScope(TrivialRegisterPassable):
    """Sentinel type for unused `@for`/`@match` scope binding slots."""

    pass


@inline(.always)
def _write_enum_like_val[
    T: EnumLike, mode: SlotMode, in_raw_text: Bool = False
](value: T, mut writer: Some[Writer]):
    """Render any non-Optional `enum` or `union` cleanly without leaking debug prefixes.
    """
    comptime if T._enum_has_no_payloads:
        comptime if conforms_to(T, _WireWritable):
            comptime if in_raw_text:
                value.write_to(writer)
            else:
                comptime match mode:
                    case .html_attr | .html_text:
                        var esc = EscapingWriter(writer)
                        value.write_to(esc)
                    case .raw_script:
                        var raw_w = RawTextWriter[.script](writer)
                        value.write_to(raw_w)
                        raw_w.flush()
                    case .raw_style:
                        var raw_w = RawTextWriter[.style](writer)
                        value.write_to(raw_w)
                        raw_w.flush()
                    case .raw_html:
                        value.write_to(writer)
        else:
            var wire = enum_wire_name_runtime[T](value._get_enum_discriminant())
            comptime if in_raw_text:
                writer.write_string(wire)
            else:
                comptime match mode:
                    case .html_attr | .html_text:
                        var esc = EscapingWriter(writer)
                        esc.write_string(wire)
                    case .raw_script:
                        var raw_w = RawTextWriter[.script](writer)
                        raw_w.write_string(wire)
                        raw_w.flush()
                    case .raw_style:
                        var raw_w = RawTextWriter[.style](writer)
                        raw_w.write_string(wire)
                        raw_w.flush()
                    case .raw_html:
                        writer.write_string(wire)
    else:
        comptime CaseTypes = TypeList[Trait=AnyType, T._enum_case_types]()
        var disc = value._get_enum_discriminant()
        comptime for ci in range(CaseTypes.length):
            if disc == ci:
                comptime CT = CaseTypes[ci]
                comptime if conforms_to(CT, __TupleLike):
                    comptime Elts = TypeList[
                        Trait=AnyType,
                        downcast[CT, __TupleLike].__element_types,
                    ]()
                    comptime if Elts.length == 0:
                        comptime wire = enum_wire_name_by_idx[T, ci]()
                        comptime if in_raw_text:
                            writer.write_string(wire)
                        else:
                            comptime match mode:
                                case .html_attr | .html_text:
                                    var esc = EscapingWriter(writer)
                                    esc.write_string(wire)
                                case .raw_script:
                                    var raw_w = RawTextWriter[.script](writer)
                                    raw_w.write_string(wire)
                                    raw_w.flush()
                                case .raw_style:
                                    var raw_w = RawTextWriter[.style](writer)
                                    raw_w.write_string(wire)
                                    raw_w.flush()
                                case .raw_html:
                                    writer.write_string(wire)
                    else:
                        comptime assert CT == Tuple[*Elts]
                        # SAFETY: `disc == ci`, so case `ci`'s payload is active.
                        ref payload = value._unsafe_get_enum_payload[ci]()
                        comptime for j in range(Elts.length):
                            comptime if j > 0:
                                writer.write_string(StaticString(" "))
                            _write_slot_val[mode=mode, in_raw_text=in_raw_text](
                                payload[j], writer
                            )
                return


@inline(.always)
def _write_optional_slot[
    T: EnumLike, mode: SlotMode, in_raw_text: Bool = False
](value: T, mut writer: Some[Writer]):
    if optional_is_some(value):
        ref inner = optional_some_ref(value)[]
        _write_slot_val[mode=mode, in_raw_text=in_raw_text](inner, writer)


@inline(.always)
def _write_slot_val[
    T: AnyType, mode: SlotMode, in_raw_text: Bool = False
](value: T, mut writer: Some[Writer]):
    comptime match mode:
        case .raw_script:
            comptime if conforms_to(T, EnumLike) and is_optional_type[T]():
                _write_optional_slot[mode=.raw_script, in_raw_text=in_raw_text](
                    value, writer
                )
            elif conforms_to(T, EnumLike) and not conforms_to(T, Render):
                _write_enum_like_val[mode=.raw_script, in_raw_text=in_raw_text](
                    value, writer
                )
            elif in_raw_text:
                comptime if conforms_to(T, Writable):
                    value.write_to(writer)
                elif conforms_to(T, Render):
                    value.render_to(writer)
                else:
                    comptime assert False, String(
                        t"Raw-text <script> slot type '{reflect[T].name()}'"
                        t" must conform to `Writable`, `Render`, or `Optional`."
                    )
            else:
                write_raw_text_value[.script](value, writer)

        case .raw_style:
            comptime if conforms_to(T, EnumLike) and is_optional_type[T]():
                _write_optional_slot[mode=.raw_style, in_raw_text=in_raw_text](
                    value, writer
                )
            elif conforms_to(T, EnumLike) and not conforms_to(T, Render):
                _write_enum_like_val[mode=.raw_style, in_raw_text=in_raw_text](
                    value, writer
                )
            elif in_raw_text:
                comptime if conforms_to(T, Writable):
                    value.write_to(writer)
                elif conforms_to(T, Render):
                    value.render_to(writer)
                else:
                    comptime assert False, String(
                        t"Raw-text <style> slot type '{reflect[T].name()}'"
                        t" must conform to `Writable`, `Render`, or `Optional`."
                    )
            else:
                write_raw_text_value[.style](value, writer)

        case .html_attr:
            comptime assert not conforms_to(T, Render), (
                t"HTML Render type '{reflect[T].name()}' cannot be used in an"
                t" attribute slot."
            )
            comptime if conforms_to(T, EnumLike) and is_optional_type[T]():
                _write_optional_slot[mode=.html_attr](value, writer)
            elif conforms_to(T, EnumLike):
                _write_enum_like_val[mode=.html_attr](value, writer)
            elif conforms_to(T, Writable):
                var esc = EscapingWriter(writer)
                value.write_to(esc)
            else:
                comptime assert False, (
                    t"Attribute slot type '{reflect[T].name()}' must be"
                    t" Writable."
                )

        case .raw_html:
            comptime if conforms_to(T, Render):
                value.render_to(writer)
            elif conforms_to(T, EnumLike) and is_optional_type[T]():
                _write_optional_slot[mode=.raw_html, in_raw_text=in_raw_text](
                    value, writer
                )
            elif conforms_to(T, EnumLike):
                _write_enum_like_val[mode=.raw_html, in_raw_text=in_raw_text](
                    value, writer
                )
            elif conforms_to(T, Writable):
                value.write_to(writer)
            else:
                comptime assert False, (
                    t"@raw slot type '{reflect[T].name()}' must conform to"
                    t" Render or Writable."
                )

        case .html_text:
            comptime if conforms_to(T, Render):
                value.render_to(writer)
            elif conforms_to(T, EnumLike) and is_optional_type[T]():
                _write_optional_slot[mode=.html_text, in_raw_text=in_raw_text](
                    value, writer
                )
            elif conforms_to(T, EnumLike):
                _write_enum_like_val[mode=.html_text, in_raw_text=in_raw_text](
                    value, writer
                )
            else:
                write_html_value(value, writer)


@inline(.always)
def _write_opt_attr_val[
    T: AnyType
](prefix: StaticString, value: T, mut writer: Some[Writer]):
    comptime assert conforms_to(T, EnumLike)
    comptime InnerT = OptionalInner[downcast[T, EnumLike]]
    comptime assert _type_is_attr_renderable[InnerT](), (
        t"Optional attribute inner type '{reflect[InnerT].name()}' must"
        t" be attribute-safe Writable."
    )

    if optional_is_some(value):
        ref inner = optional_some_ref(value)[]
        writer.write_string(prefix)
        _write_slot_val[mode=.html_attr](inner, writer)
        writer.write_string(StaticString('"'))


@inline(.always)
def _rodata_slice(
    rodata: ImmSpan[Byte, ImmStaticOrigin], off: UInt32, length: UInt32
) -> StaticString:
    # SAFETY: `rodata` is the comptime-emitted UTF-8 `.rodata` buffer and
    # `(off, length)` was recorded on valid UTF-8 boundaries by the parser.
    return StaticString(unsafe_from_utf8=rodata[Int(off) : Int(off + length)])


struct _ClassAttrWriter[W: Writer, origin: MutOrigin](Writer):
    """Zero-allocation writer that lazily opens ` class="..."` and space-separates non-empty parts.
    """

    var _inner: MutPointer[Self.W, Self.origin]
    var _has_any: Bool
    var _need_sep: Bool

    @inline(.always)
    def __init__(out self, ref[Self.origin] inner: Self.W):
        self._inner = Pointer(to=inner)
        self._has_any = False
        self._need_sep = False

    @inline(.always)
    def write_static_preescaped(mut self, tok: StaticString):
        if tok.byte_length() == 0:
            return
        if not self._has_any:
            self._inner[].write_string(StaticString(' class="'))
            self._has_any = True
        else:
            self._inner[].write_string(StaticString(" "))
        self._inner[].write_string(tok)
        self._need_sep = False

    @inline(.always)
    def write_preescaped_chunk(mut self, tok: StaticString):
        """Write an already HTML-escaped chunk inside a compound class without double-escaping.
        """
        if tok.byte_length() == 0:
            return
        if not self._has_any:
            self._inner[].write_string(StaticString(' class="'))
            self._has_any = True
            self._need_sep = False
        elif self._need_sep:
            self._inner[].write_string(StaticString(" "))
            self._need_sep = False
        self._inner[].write_string(tok)

    @inline(.always)
    def begin_part(mut self):
        self._need_sep = self._has_any

    def write_string(mut self, string: StringSpan):
        if string.byte_length() == 0:
            return
        if not self._has_any:
            self._inner[].write_string(StaticString(' class="'))
            self._has_any = True
            self._need_sep = False
        elif self._need_sep:
            self._inner[].write_string(StaticString(" "))
            self._need_sep = False
        var esc = EscapingWriter(self._inner[])
        esc.write_string(string)

    @inline(.always)
    def finish(mut self):
        if self._has_any:
            self._inner[].write_string(StaticString('"'))


@inline(.always)
def _write_optional_dyn_class[
    T: EnumLike, W: Writer, origin: MutOrigin
](value: T, mut cw: _ClassAttrWriter[W, origin]):
    if optional_is_some(value):
        ref inner = optional_some_ref(value)[]
        _write_dyn_class_val(inner, cw)


@inline(.always)
def _write_dyn_class_val[
    T: AnyType, W: Writer, origin: MutOrigin
](value: T, mut cw: _ClassAttrWriter[W, origin]):
    comptime assert not conforms_to(T, Render), String(
        t"HTML Render type '{reflect[T].name()}' cannot be used in a class"
        t" slot."
    )
    cw.begin_part()
    comptime if conforms_to(T, EnumLike) and is_optional_type[T]():
        _write_optional_dyn_class(value, cw)
    elif conforms_to(T, EnumLike):
        _write_enum_like_val[mode=.raw_html](value, cw)
    elif conforms_to(T, Writable):
        value.write_to(cw)
    else:
        comptime assert False, String(
            t"Class slot type '{reflect[T].name()}' must be Writable."
        )


# ===-----------------------------------------------------------------------===#
# Compile-time FieldPath resolution helpers (0-overhead direct field_ref)
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _walk_truthy[CurT: AnyType, path: FieldPath, step: Int](cur: CurT) -> Bool:
    comptime if step >= Int(path.depth):
        comptime assert conforms_to(CurT, Boolable)
        return Bool(cur)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        return _walk_truthy[NextT, path, step + 1](
            reflect[CurT].field_ref[fidx](cur)
        )


@inline(.always)
def _path_truthy[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    path: FieldPath,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
) -> Bool:
    comptime if path.scope >= 11:
        return Bool(idxs[Int(path.scope) - 11])
    elif path.scope == 0:
        return _walk_truthy[RootT, path, 0](root)
    elif path.scope == 1:
        return _walk_truthy[B0, path, 0](b0)
    elif path.scope == 2:
        return _walk_truthy[B1, path, 0](b1)
    elif path.scope == 3:
        return _walk_truthy[B2, path, 0](b2)
    else:
        return _walk_truthy[B3, path, 0](b3)


@inline(.always)
def _walk_slot[
    CurT: AnyType,
    path: FieldPath,
    step: Int,
    mode: SlotMode,
    in_raw_text: Bool = False,
](cur: CurT, mut writer: Some[Writer]):
    comptime if step >= Int(path.depth):
        _write_slot_val[CurT, mode, in_raw_text](cur, writer)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        _walk_slot[NextT, path, step + 1, mode, in_raw_text](
            reflect[CurT].field_ref[fidx](cur), writer
        )


@inline(.always)
def _emit_path_slot[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    path: FieldPath,
    mode: SlotMode,
    in_raw_text: Bool = False,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    mut writer: Some[Writer],
):
    comptime if path.scope >= 11:
        _write_slot_val[Int, mode, in_raw_text](
            idxs[Int(path.scope) - 11], writer
        )
    elif path.scope == 0:
        _walk_slot[RootT, path, 0, mode, in_raw_text](root, writer)
    elif path.scope == 1:
        _walk_slot[B0, path, 0, mode, in_raw_text](b0, writer)
    elif path.scope == 2:
        _walk_slot[B1, path, 0, mode, in_raw_text](b1, writer)
    elif path.scope == 3:
        _walk_slot[B2, path, 0, mode, in_raw_text](b2, writer)
    else:
        _walk_slot[B3, path, 0, mode, in_raw_text](b3, writer)


@inline(.always)
def _walk_opt_attr[
    CurT: AnyType, path: FieldPath, step: Int
](cur: CurT, prefix: StaticString, mut writer: Some[Writer]):
    comptime if step >= Int(path.depth):
        _write_opt_attr_val(prefix, cur, writer)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        _walk_opt_attr[NextT, path, step + 1](
            reflect[CurT].field_ref[fidx](cur), prefix, writer
        )


@inline(.always)
def _emit_path_opt_attr[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    path: FieldPath,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    prefix: StaticString,
    mut writer: Some[Writer],
):
    comptime if path.scope == 0:
        _walk_opt_attr[RootT, path, 0](root, prefix, writer)
    elif path.scope == 1:
        _walk_opt_attr[B0, path, 0](b0, prefix, writer)
    elif path.scope == 2:
        _walk_opt_attr[B1, path, 0](b1, prefix, writer)
    elif path.scope == 3:
        _walk_opt_attr[B2, path, 0](b2, prefix, writer)
    else:
        _walk_opt_attr[B3, path, 0](b3, prefix, writer)


@inline(.always)
def _walk_dyn_class[
    CurT: AnyType, path: FieldPath, step: Int, W: Writer, origin: MutOrigin
](cur: CurT, mut cw: _ClassAttrWriter[W, origin]):
    comptime if step >= Int(path.depth):
        _write_dyn_class_val(cur, cw)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        _walk_dyn_class[NextT, path, step + 1](
            reflect[CurT].field_ref[fidx](cur), cw
        )


@inline(.always)
def _emit_path_dyn_class[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    path: FieldPath,
    W: Writer,
    origin: MutOrigin,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    mut cw: _ClassAttrWriter[W, origin],
):
    comptime if path.scope >= 11:
        _write_dyn_class_val(idxs[Int(path.scope) - 11], cw)
    elif path.scope == 0:
        _walk_dyn_class[RootT, path, 0](root, cw)
    elif path.scope == 1:
        _walk_dyn_class[B0, path, 0](b0, cw)
    elif path.scope == 2:
        _walk_dyn_class[B1, path, 0](b1, cw)
    elif path.scope == 3:
        _walk_dyn_class[B2, path, 0](b2, cw)
    else:
        _walk_dyn_class[B3, path, 0](b3, cw)


# ===-----------------------------------------------------------------------===#
# Zero-copy `_RefVisit` closure loop & flat `comptime for` block unroller
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _emit_for_body_step[
    ItemT: AnyType,
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    slot: Int,
    body_s: Int,
    body_e: Int,
    in_raw_text: Bool = False,
](
    item: ItemT,
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime match slot:
        case 0:
            _emit_block[
                RootT,
                ItemT,
                B1,
                B2,
                B3,
                ops_len,
                ops,
                body_s,
                body_e,
                in_raw_text,
            ](root, item, b1, b2, b3, idxs, rodata, writer)
        case 1:
            _emit_block[
                RootT,
                B0,
                ItemT,
                B2,
                B3,
                ops_len,
                ops,
                body_s,
                body_e,
                in_raw_text,
            ](root, b0, item, b2, b3, idxs, rodata, writer)
        case 2:
            _emit_block[
                RootT,
                B0,
                B1,
                ItemT,
                B3,
                ops_len,
                ops,
                body_s,
                body_e,
                in_raw_text,
            ](root, b0, b1, item, b3, idxs, rodata, writer)
        case _:
            _emit_block[
                RootT,
                B0,
                B1,
                B2,
                ItemT,
                ops_len,
                ops,
                body_s,
                body_e,
                in_raw_text,
            ](root, b0, b1, b2, item, idxs, rodata, writer)


@inline(.always)
def _run_for_coll[
    CollT: AnyType,
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    slot: Int,
    body_s: Int,
    body_e: Int,
    empty_s: Int,
    empty_e: Int,
    in_raw_text: Bool = False,
](
    coll: CollT,
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    var count = 0
    var local_idxs = idxs
    comptime if conforms_to(CollT, _RefVisit) and conforms_to(CollT, Iterable):
        comptime ElemT = downcast[CollT, Iterable].IteratorType[
            ImmStaticOrigin
        ].Element

        def _on_item(
            item: ElemT,
        ) {
            imm root,
            imm b0,
            imm b1,
            imm b2,
            imm b3,
            mut local_idxs,
            imm rodata,
            mut writer,
            mut count,
        }:
            local_idxs[slot] = count
            _emit_for_body_step[
                ElemT,
                RootT,
                B0,
                B1,
                B2,
                B3,
                ops_len,
                ops,
                slot,
                body_s,
                body_e,
                in_raw_text,
            ](item, root, b0, b1, b2, b3, local_idxs, rodata, writer)
            count += 1

        coll._visit_items[ElemT](_on_item)
    elif conforms_to(CollT, Iterable):
        comptime assert conforms_to(
            downcast[CollT, Iterable].IteratorType[origin_of(coll)].Element,
            Deinitable,
        ), "Iterable element type in '@for' must conform to Deinitable."
        for item in coll:
            local_idxs[slot] = count
            _emit_for_body_step[
                type_of(item),
                RootT,
                B0,
                B1,
                B2,
                B3,
                ops_len,
                ops,
                slot,
                body_s,
                body_e,
                in_raw_text,
            ](item, root, b0, b1, b2, b3, local_idxs, rodata, writer)
            count += 1
    else:
        comptime assert (
            False
        ), "Field in '@for' must conform to _RefVisit or Iterable."

    comptime if empty_e > empty_s:
        if count == 0:
            _emit_block[
                RootT,
                B0,
                B1,
                B2,
                B3,
                ops_len,
                ops,
                empty_s,
                empty_e,
                in_raw_text,
            ](root, b0, b1, b2, b3, idxs, rodata, writer)


@inline(.always)
def _walk_for[
    CurT: AnyType,
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    path: FieldPath,
    step: Int,
    slot: Int,
    body_s: Int,
    body_e: Int,
    empty_s: Int,
    empty_e: Int,
    in_raw_text: Bool = False,
](
    cur: CurT,
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime if step >= Int(path.depth):
        _run_for_coll[
            CurT,
            RootT,
            B0,
            B1,
            B2,
            B3,
            ops_len,
            ops,
            slot,
            body_s,
            body_e,
            empty_s,
            empty_e,
            in_raw_text,
        ](cur, root, b0, b1, b2, b3, idxs, rodata, writer)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        _walk_for[
            NextT,
            RootT,
            B0,
            B1,
            B2,
            B3,
            ops_len,
            ops,
            path,
            step + 1,
            slot,
            body_s,
            body_e,
            empty_s,
            empty_e,
            in_raw_text,
        ](
            reflect[CurT].field_ref[fidx](cur),
            root,
            b0,
            b1,
            b2,
            b3,
            idxs,
            rodata,
            writer,
        )


@inline(.always)
def _run_match_val[
    ValT: AnyType,
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    slot: Int,
    arms_s: Int,
    arms_e: Int,
    in_raw_text: Bool = False,
](
    val: ValT,
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime assert conforms_to(ValT, EnumLike)
    var disc = val._get_enum_discriminant()
    var matched = False

    comptime for ai in range(arms_s, arms_e):
        comptime arm = ops[ai]
        comptime match arm:
            case .match_arm(case_idx, has_binding, body_s, body_e):
                comptime if case_idx < 0:
                    if not matched:
                        matched = True
                        _emit_block[
                            RootT,
                            B0,
                            B1,
                            B2,
                            B3,
                            ops_len,
                            ops,
                            Int(body_s),
                            Int(body_e),
                            in_raw_text,
                        ](root, b0, b1, b2, b3, idxs, rodata, writer)
                else:
                    if not matched and disc == Int(case_idx):
                        matched = True
                        comptime if has_binding:
                            comptime CaseTuple = TypeList[
                                Trait=AnyType,
                                downcast[ValT, EnumLike]._enum_case_types,
                            ]()[Int(case_idx)]
                            comptime assert conforms_to(CaseTuple, __TupleLike)
                            comptime Elts = TypeList[
                                Trait=AnyType,
                                downcast[
                                    CaseTuple, __TupleLike
                                ].__element_types,
                            ]()
                            comptime assert (
                                CaseTuple == Tuple[*Elts] and Elts.length == 1
                            )
                            # SAFETY: `disc == Int(case_idx)`, so this case's payload is active.
                            ref payload = val._unsafe_get_enum_payload[
                                Int(case_idx)
                            ]()
                            ref bound = payload[0]
                            _emit_for_body_step[
                                type_of(bound),
                                RootT,
                                B0,
                                B1,
                                B2,
                                B3,
                                ops_len,
                                ops,
                                slot,
                                Int(body_s),
                                Int(body_e),
                                in_raw_text,
                            ](bound, root, b0, b1, b2, b3, idxs, rodata, writer)
                        else:
                            _emit_block[
                                RootT,
                                B0,
                                B1,
                                B2,
                                B3,
                                ops_len,
                                ops,
                                Int(body_s),
                                Int(body_e),
                                in_raw_text,
                            ](root, b0, b1, b2, b3, idxs, rodata, writer)
            case _:
                comptime assert False, "Expected match_arm inside match_block"


@inline(.always)
def _walk_match[
    CurT: AnyType,
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    path: FieldPath,
    step: Int,
    slot: Int,
    arms_s: Int,
    arms_e: Int,
    in_raw_text: Bool = False,
](
    cur: CurT,
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime if step >= Int(path.depth):
        _run_match_val[
            CurT,
            RootT,
            B0,
            B1,
            B2,
            B3,
            ops_len,
            ops,
            slot,
            arms_s,
            arms_e,
            in_raw_text,
        ](cur, root, b0, b1, b2, b3, idxs, rodata, writer)
    else:
        comptime fidx = path.field_at(step)
        comptime NextT = reflect[CurT].field_types()[fidx]
        _walk_match[
            NextT,
            RootT,
            B0,
            B1,
            B2,
            B3,
            ops_len,
            ops,
            path,
            step + 1,
            slot,
            arms_s,
            arms_e,
            in_raw_text,
        ](
            reflect[CurT].field_ref[fidx](cur),
            root,
            b0,
            b1,
            b2,
            b3,
            idxs,
            rodata,
            writer,
        )


@inline(.always)
def _emit_struct_class_attr[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    static_off: UInt32,
    static_len: UInt32,
    parts_s: Int,
    parts_e: Int,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    var cw = _ClassAttrWriter(writer)
    comptime if static_len > 0:
        cw.write_static_preescaped(
            _rodata_slice(rodata, static_off, static_len)
        )

    comptime for pi in range(parts_s, parts_e):
        comptime part = ops[pi]
        comptime match part:
            case .cond_class(off, ln, path):
                if _path_truthy[RootT, B0, B1, B2, B3, path](
                    root, b0, b1, b2, b3, idxs
                ):
                    cw.write_static_preescaped(_rodata_slice(rodata, off, ln))
            case .dyn_class(path):
                _emit_path_dyn_class[RootT, B0, B1, B2, B3, path](
                    root, b0, b1, b2, b3, idxs, cw
                )
            case .opt_class(path):
                _emit_path_dyn_class[RootT, B0, B1, B2, B3, path](
                    root, b0, b1, b2, b3, idxs, cw
                )
            case .compound_class(cs, ce):
                cw.begin_part()
                comptime for ci in range(Int(cs), Int(ce)):
                    comptime cop = ops[ci]
                    comptime match cop:
                        case .static_slice(off, ln):
                            cw.write_preescaped_chunk(
                                _rodata_slice(rodata, off, ln)
                            )
                        case .path_slot(path, _):
                            _emit_path_slot[
                                RootT, B0, B1, B2, B3, path, SlotMode.raw_html
                            ](root, b0, b1, b2, b3, idxs, cw)
                        case _:
                            comptime assert (
                                False
                            ), "Unexpected op inside compound_class"
            case _:
                comptime assert False, "Unexpected op inside class_attr"

    cw.finish()


@inline(.always)
def _emit_block[
    RootT: AnyType,
    B0: AnyType,
    B1: AnyType,
    B2: AnyType,
    B3: AnyType,
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    start: Int,
    end: Int,
    in_raw_text: Bool = False,
](
    root: RootT,
    b0: B0,
    b1: B1,
    b2: B2,
    b3: B3,
    idxs: StaticTuple[Int, 4],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    """Flat `comptime for` block unroller (recursion depth = control-flow nesting only).
    """
    comptime for idx in range(start, end):
        comptime op = ops[idx]
        comptime match op:
            case .static_slice(off, length):
                writer.write_string(_rodata_slice(rodata, off, length))

            case .path_slot(path, mode):
                _emit_path_slot[RootT, B0, B1, B2, B3, path, mode, in_raw_text](
                    root, b0, b1, b2, b3, idxs, writer
                )

            case .bool_attr(off, length, path):
                if _path_truthy[RootT, B0, B1, B2, B3, path](
                    root, b0, b1, b2, b3, idxs
                ):
                    writer.write_string(_rodata_slice(rodata, off, length))

            case .opt_attr(off, length, path):
                _emit_path_opt_attr[RootT, B0, B1, B2, B3, path](
                    root,
                    b0,
                    b1,
                    b2,
                    b3,
                    _rodata_slice(rodata, off, length),
                    writer,
                )

            case .class_attr(soff, slen, ps, pe):
                _emit_struct_class_attr[
                    RootT,
                    B0,
                    B1,
                    B2,
                    B3,
                    ops_len,
                    ops,
                    soff,
                    slen,
                    Int(ps),
                    Int(pe),
                ](root, b0, b1, b2, b3, idxs, rodata, writer)

            case .raw_text_block(is_style, body_s, body_e):
                comptime if not in_raw_text:
                    comptime if is_style:
                        var raw_w = RawTextWriter[.style](writer)
                        _emit_block[
                            RootT,
                            B0,
                            B1,
                            B2,
                            B3,
                            ops_len,
                            ops,
                            Int(body_s),
                            Int(body_e),
                            True,
                        ](root, b0, b1, b2, b3, idxs, rodata, raw_w)
                        raw_w.flush()
                    else:
                        var raw_w = RawTextWriter[.script](writer)
                        _emit_block[
                            RootT,
                            B0,
                            B1,
                            B2,
                            B3,
                            ops_len,
                            ops,
                            Int(body_s),
                            Int(body_e),
                            True,
                        ](root, b0, b1, b2, b3, idxs, rodata, raw_w)
                        raw_w.flush()
                else:
                    _emit_block[
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        Int(body_s),
                        Int(body_e),
                        True,
                    ](root, b0, b1, b2, b3, idxs, rodata, writer)

            case .if_block(path, negate, then_s, then_e, else_s, else_e):
                var cond = _path_truthy[RootT, B0, B1, B2, B3, path](
                    root, b0, b1, b2, b3, idxs
                )
                comptime if negate:
                    cond = not cond
                if cond:
                    comptime if then_e > then_s:
                        _emit_block[
                            RootT,
                            B0,
                            B1,
                            B2,
                            B3,
                            ops_len,
                            ops,
                            Int(then_s),
                            Int(then_e),
                            in_raw_text,
                        ](root, b0, b1, b2, b3, idxs, rodata, writer)
                else:
                    comptime if else_e > else_s:
                        _emit_block[
                            RootT,
                            B0,
                            B1,
                            B2,
                            B3,
                            ops_len,
                            ops,
                            Int(else_s),
                            Int(else_e),
                            in_raw_text,
                        ](root, b0, b1, b2, b3, idxs, rodata, writer)

            case .for_block(path, slot, body_s, body_e, empty_s, empty_e):
                comptime if path.scope == 0:
                    _walk_for[
                        RootT,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(body_s),
                        Int(body_e),
                        Int(empty_s),
                        Int(empty_e),
                        in_raw_text,
                    ](root, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 1:
                    _walk_for[
                        B0,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(body_s),
                        Int(body_e),
                        Int(empty_s),
                        Int(empty_e),
                        in_raw_text,
                    ](b0, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 2:
                    _walk_for[
                        B1,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(body_s),
                        Int(body_e),
                        Int(empty_s),
                        Int(empty_e),
                        in_raw_text,
                    ](b1, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 3:
                    _walk_for[
                        B2,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(body_s),
                        Int(body_e),
                        Int(empty_s),
                        Int(empty_e),
                        in_raw_text,
                    ](b2, root, b0, b1, b2, b3, idxs, rodata, writer)
                else:
                    _walk_for[
                        B3,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(body_s),
                        Int(body_e),
                        Int(empty_s),
                        Int(empty_e),
                        in_raw_text,
                    ](b3, root, b0, b1, b2, b3, idxs, rodata, writer)

            case .match_block(path, slot, arms_s, arms_e):
                comptime if path.scope == 0:
                    _walk_match[
                        RootT,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(arms_s),
                        Int(arms_e),
                        in_raw_text,
                    ](root, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 1:
                    _walk_match[
                        B0,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(arms_s),
                        Int(arms_e),
                        in_raw_text,
                    ](b0, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 2:
                    _walk_match[
                        B1,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(arms_s),
                        Int(arms_e),
                        in_raw_text,
                    ](b1, root, b0, b1, b2, b3, idxs, rodata, writer)
                elif path.scope == 3:
                    _walk_match[
                        B2,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(arms_s),
                        Int(arms_e),
                        in_raw_text,
                    ](b2, root, b0, b1, b2, b3, idxs, rodata, writer)
                else:
                    _walk_match[
                        B3,
                        RootT,
                        B0,
                        B1,
                        B2,
                        B3,
                        ops_len,
                        ops,
                        path,
                        0,
                        Int(slot),
                        Int(arms_s),
                        Int(arms_e),
                        in_raw_text,
                    ](b3, root, b0, b1, b2, b3, idxs, rodata, writer)

            case _:
                comptime assert False, "Unexpected op in struct Template block"


# ===-----------------------------------------------------------------------===#
# Public struct-bound `Template`, `BorrowedTemplate`, and `BoundTemplate`
# ===-----------------------------------------------------------------------===#


struct Template[T: AnyType, dsl: StaticString, *, strict_attrs: Bool = True]:
    """Compile-time compiled, strictly validated Maud-style HTML template for struct `T`.

    Compilation FAILS (`comptime assert`) if the template has any syntax error,
    unknown tag/attribute, void tag with children, missing field, or wrong
    field trait conformance. At runtime, executes as straight-line `.rodata`
    writes and direct `reflect[T].field_ref` reads with zero parsing overhead
    and zero element copies.
    """

    comptime _outcome = compile_measure[
        Self.T, Self.dsl, False, Self.strict_attrs
    ]()
    comptime static_size_hint: Int = Self._outcome.byte_len_or_zero()

    @staticmethod
    def validate():
        """Force compile-time validation of `dsl` against `T`."""
        comptime assert Self._outcome.is_ok(), Self._outcome.error_message()

    @staticmethod
    def render_to(value: Self.T, mut writer: Some[Writer]):
        """Stream rendered HTML for `value` directly into `writer`."""
        comptime assert Self._outcome.is_ok(), Self._outcome.error_message()
        comptime guard case .ok(header) = Self._outcome else:
            return

        comptime buf_len = max(header.byte_len, 1)
        comptime arr_len = max(header.op_count, 1)
        comptime plan = compile_emit[
            Self.T, Self.dsl, False, Self.strict_attrs, buf_len, arr_len
        ]()
        ref rodata = global_constant[plan.bytes]()
        var rodata_span: ImmSpan[Byte, ImmStaticOrigin] = Span(rodata)
        var empty = _EmptyScope()
        var idxs = StaticTuple[Int, 4](fill=0)

        _emit_block[
            Self.T,
            _EmptyScope,
            _EmptyScope,
            _EmptyScope,
            _EmptyScope,
            arr_len,
            plan.ops,
            header.root_start,
            header.root_end,
        ](value, empty, empty, empty, empty, idxs, rodata_span, writer)

    @staticmethod
    def render(value: Self.T) -> Markup:
        """Render `value` into an owned `Markup` string pre-sized from `.rodata` length.
        """
        comptime assert Self._outcome.is_ok(), Self._outcome.error_message()
        var out = String(capacity_bytes=Self.static_size_hint)
        Self.render_to(value, out)
        return Markup(out^)

    @staticmethod
    def view[
        origin: ImmOrigin
    ](ref[origin] value: Self.T) -> BorrowedTemplate[
        Self.T, Self.dsl, origin, strict_attrs=Self.strict_attrs
    ]:
        """Borrow `value` as a zero-copy `Render` node without repeating `dsl` or copying `value`.
        """
        return BorrowedTemplate[
            Self.T, Self.dsl, origin, strict_attrs=Self.strict_attrs
        ](value)

    @staticmethod
    def bind(
        var value: Self.T,
    ) -> BoundTemplate[
        Self.T, Self.dsl, strict_attrs=Self.strict_attrs
    ] where conforms_to(Self.T, Movable):
        """Take ownership of `value` as a composable `Render` node without repeating `dsl`.
        """
        return BoundTemplate[Self.T, Self.dsl, strict_attrs=Self.strict_attrs](
            value^
        )


struct BorrowedTemplate[
    T: AnyType,
    dsl: StaticString,
    origin: ImmOrigin,
    *,
    strict_attrs: Bool = True,
](Render, TrivialRegisterPassable):
    """Zero-copy, non-owning composable `Render` view pairing `&T` with a `Template`.
    """

    comptime static_size_hint: Int = Template[
        Self.T, Self.dsl, strict_attrs=Self.strict_attrs
    ].static_size_hint

    var _ptr: ImmPointer[Self.T, Self.origin]

    @inline(.always)
    def __init__(out self, ref[Self.origin] value: Self.T):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].validate()
        self._ptr = Pointer(to=value)

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].render_to(
            self._ptr[], writer
        )


struct BoundTemplate[
    T: AnyType, dsl: StaticString, *, strict_attrs: Bool = True
](
    Copyable where conforms_to(T, Copyable),
    Deinitable where conforms_to(T, Deinitable),
    Movable where conforms_to(T, Movable),
    Render,
):
    """Owning composable `Render` node pairing a struct instance with a `Template`.
    """

    comptime static_size_hint: Int = Template[
        Self.T, Self.dsl, strict_attrs=Self.strict_attrs
    ].static_size_hint

    var value: Self.T

    def __init__(
        out self, var value: Self.T
    ) where conforms_to(Self.T, Movable):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].validate()
        self.value = value^

    def render_to(self, mut writer: Some[Writer]):
        Template[Self.T, Self.dsl, strict_attrs=Self.strict_attrs].render_to(
            self.value, writer
        )


# ===-----------------------------------------------------------------------===#
# Public positional `html[dsl](arg0, arg1, ...)`
# ===-----------------------------------------------------------------------===#


@inline(.always)
def _write_dual_attr_val[
    T: AnyType
](prefix: StaticString, value: T, mut writer: Some[Writer]):
    comptime if conforms_to(T, EnumLike) and is_optional_type[T]():
        comptime InnerT = OptionalInner[downcast[T, EnumLike]]
        comptime assert _type_is_attr_renderable[InnerT](), (
            t"Optional dual attribute inner type '{reflect[InnerT].name()}'"
            t" must be attribute-safe Writable."
        )
        if optional_is_some(value):
            ref inner = optional_some_ref(value)[]
            writer.write_string(prefix)
            writer.write_string(StaticString('="'))
            _write_slot_val[mode=.html_attr](inner, writer)
            writer.write_string(StaticString('"'))
    elif conforms_to(T, Boolable):
        if Bool(value):
            writer.write_string(prefix)
    else:
        comptime assert False, (
            t"Dual attribute slot type '{reflect[T].name()}' must be"
            t" Optional or Boolable."
        )


def _validate_positional_ops[
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    start: Int,
    end: Int,
    *Ts: AnyType,
]():
    comptime for i in range(start, end):
        comptime op = ops[i]
        comptime match op:
            case .arg_slot(slot_idx, mode):
                comptime idx = Int(slot_idx)
                comptime if mode == .html_attr:
                    comptime assert _type_is_attr_renderable[Ts[idx]](), String(
                        t"Argument {idx} of html[...] cannot be used in an"
                        t" attribute slot (type '{reflect[Ts[idx]].name()}';"
                        t" Render types and collections are disallowed in"
                        t" attributes)."
                    )
                else:
                    comptime assert _type_is_text_renderable[Ts[idx]](), String(
                        t"Argument {idx} of html[...] has unrenderable type"
                        t" '{reflect[Ts[idx]].name()}'."
                    )
            case .pos_bool_attr(_, _, slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert conforms_to(Ts[idx], Boolable), String(
                    t"Argument {idx} of html[...] for boolean '?=' attribute"
                    t" must conform to Boolable, got"
                    t" '{reflect[Ts[idx]].name()}'."
                )
            case .pos_opt_attr(_, _, slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert is_optional_type[Ts[idx]](), String(
                    t"Argument {idx} of html[...] for optional '?=' attribute"
                    t" must be Optional, got '{reflect[Ts[idx]].name()}'."
                )
                comptime if is_optional_type[Ts[idx]]():
                    comptime InnerT = OptionalInner[downcast[Ts[idx], EnumLike]]
                    comptime assert _type_is_attr_renderable[InnerT](), String(
                        t"Argument {idx} of html[...] optional '?=' attribute"
                        t" inner type '{reflect[InnerT].name()}' must be"
                        t" attribute-safe Writable."
                    )
            case .pos_dual_attr(_, _, slot_idx):
                comptime idx = Int(slot_idx)
                comptime if is_optional_type[Ts[idx]]():
                    comptime InnerT = OptionalInner[downcast[Ts[idx], EnumLike]]
                    comptime assert _type_is_attr_renderable[InnerT](), String(
                        t"Argument {idx} of html[...] optional dual '?='"
                        t" attribute inner type '{reflect[InnerT].name()}'"
                        t" must be attribute-safe Writable."
                    )
                else:
                    comptime assert conforms_to(Ts[idx], Boolable), String(
                        t"Argument {idx} of html[...] for dual '?=' attribute"
                        t" must be Boolable or Optional, got"
                        t" '{reflect[Ts[idx]].name()}'."
                    )
            case .pos_cond_class(_, _, slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert conforms_to(Ts[idx], Boolable), String(
                    t"Argument {idx} of html[...] for conditional class '?='"
                    t" must conform to Boolable, got"
                    t" '{reflect[Ts[idx]].name()}'."
                )
            case .pos_dyn_class(slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert _type_is_attr_renderable[Ts[idx]](), String(
                    t"Argument {idx} of html[...] for dynamic class must be"
                    t" attribute-safe Writable, got"
                    t" '{reflect[Ts[idx]].name()}'."
                )
            case .pos_opt_class(slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert is_optional_type[Ts[idx]](), String(
                    t"Argument {idx} of html[...] for optional 'class?=' must"
                    t" be Optional, got '{reflect[Ts[idx]].name()}'."
                )
                comptime if is_optional_type[Ts[idx]]():
                    comptime InnerT = OptionalInner[downcast[Ts[idx], EnumLike]]
                    comptime assert _type_is_attr_renderable[InnerT](), String(
                        t"Argument {idx} of html[...] optional 'class?='"
                        t" inner type '{reflect[InnerT].name()}' must be"
                        t" attribute-safe Writable."
                    )
            case .class_attr(_, _, ps, pe):
                _validate_positional_ops[ops_len, ops, Int(ps), Int(pe), *Ts]()
            case .compound_class(cs, ce):
                _validate_positional_ops[ops_len, ops, Int(cs), Int(ce), *Ts]()
            case .raw_text_block(_, bs, be):
                _validate_positional_ops[ops_len, ops, Int(bs), Int(be), *Ts]()
            case _:
                pass


@inline(.always)
def _emit_positional_class_attr[
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    static_off: UInt32,
    static_len: UInt32,
    parts_s: Int,
    parts_e: Int,
    *Ts: AnyType,
](
    args: Tuple[*Ts],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    var cw = _ClassAttrWriter(writer)
    comptime if static_len > 0:
        cw.write_static_preescaped(
            _rodata_slice(rodata, static_off, static_len)
        )

    comptime for pi in range(parts_s, parts_e):
        comptime part = ops[pi]
        comptime match part:
            case .pos_cond_class(off, ln, slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert conforms_to(Ts[idx], Boolable)
                if Bool(args[idx]):
                    cw.write_static_preescaped(_rodata_slice(rodata, off, ln))
            case .pos_dyn_class(slot_idx):
                _write_dyn_class_val(args[Int(slot_idx)], cw)
            case .pos_opt_class(slot_idx):
                _write_dyn_class_val(args[Int(slot_idx)], cw)
            case .compound_class(cs, ce):
                cw.begin_part()
                comptime for ci in range(Int(cs), Int(ce)):
                    comptime cop = ops[ci]
                    comptime match cop:
                        case .static_slice(off, ln):
                            cw.write_preescaped_chunk(
                                _rodata_slice(rodata, off, ln)
                            )
                        case .arg_slot(slot_idx, _):
                            _write_slot_val[mode=.raw_html](
                                args[Int(slot_idx)], cw
                            )
                        case _:
                            comptime assert (
                                False
                            ), "Unexpected op inside positional compound_class"
            case _:
                comptime assert (
                    False
                ), "Unexpected op inside positional class_attr"

    cw.finish()


@inline(.always)
def _emit_pos_ops[
    ops_len: Int,
    ops: StaticTuple[TemplateOp, ops_len],
    start: Int,
    end: Int,
    in_raw_text: Bool = False,
    *Ts: AnyType,
](
    args: Tuple[*Ts],
    rodata: ImmSpan[Byte, ImmStaticOrigin],
    mut writer: Some[Writer],
):
    comptime for i in range(start, end):
        comptime op = ops[i]
        comptime match op:
            case .static_slice(off, length):
                writer.write_string(_rodata_slice(rodata, off, length))
            case .arg_slot(slot_idx, mode):
                _write_slot_val[mode=mode, in_raw_text=in_raw_text](
                    args[Int(slot_idx)], writer
                )
            case .pos_bool_attr(off, length, slot_idx):
                comptime idx = Int(slot_idx)
                comptime assert conforms_to(Ts[idx], Boolable)
                if Bool(args[idx]):
                    writer.write_string(_rodata_slice(rodata, off, length))
            case .pos_opt_attr(off, length, slot_idx):
                _write_opt_attr_val(
                    _rodata_slice(rodata, off, length),
                    args[Int(slot_idx)],
                    writer,
                )
            case .pos_dual_attr(off, length, slot_idx):
                _write_dual_attr_val(
                    _rodata_slice(rodata, off, length),
                    args[Int(slot_idx)],
                    writer,
                )
            case .class_attr(soff, slen, ps, pe):
                _emit_positional_class_attr[
                    ops_len, ops, soff, slen, Int(ps), Int(pe), *Ts
                ](args, rodata, writer)
            case .raw_text_block(is_style, body_s, body_e):
                comptime if not in_raw_text:
                    comptime if is_style:
                        var raw_w = RawTextWriter[.style](writer)
                        _emit_pos_ops[
                            ops_len, ops, Int(body_s), Int(body_e), True, *Ts
                        ](args, rodata, raw_w)
                        raw_w.flush()
                    else:
                        var raw_w = RawTextWriter[.script](writer)
                        _emit_pos_ops[
                            ops_len, ops, Int(body_s), Int(body_e), True, *Ts
                        ](args, rodata, raw_w)
                        raw_w.flush()
                else:
                    _emit_pos_ops[
                        ops_len, ops, Int(body_s), Int(body_e), True, *Ts
                    ](args, rodata, writer)
            case _:
                comptime assert False, "Unexpected op in PositionalTemplate"


struct PositionalTemplate[dsl: StaticString, strict_attrs: Bool, *Ts: AnyType](
    Copyable where Ts.all_conforms_to[Copyable](),
    Deinitable where Ts.all_conforms_to[Deinitable](),
    Movable where Ts.all_conforms_to[Movable](),
    Render,
):
    """Compile-time validated positional Maud-style template `html[dsl](a, b, ...)`.
    """

    comptime _outcome = compile_measure[
        NoneType, Self.dsl, True, Self.strict_attrs
    ]()
    comptime static_size_hint: Int = Self._outcome.byte_len_or_zero()

    var args: Tuple[*Self.Ts]

    def __init__(
        out self, var *args: *Self.Ts
    ) where Self.Ts.all_conforms_to[Movable]():
        comptime assert Self._outcome.is_ok(), Self._outcome.error_message()
        comptime guard case .ok(header) = Self._outcome else:
            self.args = Tuple[*Self.Ts](*args^)
            return
        comptime assert header.slot_count == Self.Ts.length, String(
            "moud html[...] [",
            ErrorKind.slot_count_mismatch,
            "]: slot count mismatch: template expects ",
            header.slot_count,
            " argument(s), but ",
            Self.Ts.length,
            " argument(s) were passed.",
        )
        comptime buf_len = max(header.byte_len, 1)
        comptime arr_len = max(header.op_count, 1)
        comptime plan = compile_emit[
            NoneType, Self.dsl, True, Self.strict_attrs, buf_len, arr_len
        ]()
        _validate_positional_ops[
            arr_len, plan.ops, header.root_start, header.root_end, *Self.Ts
        ]()
        self.args = Tuple[*Self.Ts](*args^)

    def render_to(self, mut writer: Some[Writer]):
        comptime assert Self._outcome.is_ok(), Self._outcome.error_message()
        comptime guard case .ok(header) = Self._outcome else:
            return

        comptime buf_len = max(header.byte_len, 1)
        comptime arr_len = max(header.op_count, 1)
        comptime plan = compile_emit[
            NoneType, Self.dsl, True, Self.strict_attrs, buf_len, arr_len
        ]()
        ref rodata = global_constant[plan.bytes]()
        var rodata_span: ImmSpan[Byte, ImmStaticOrigin] = Span(rodata)

        _emit_pos_ops[
            arr_len,
            plan.ops,
            header.root_start,
            header.root_end,
            False,
            *Self.Ts,
        ](self.args, rodata_span, writer)


def html[
    dsl: StaticString, *Ts: AnyType, strict_attrs: Bool = True
](var *args: *Ts) -> PositionalTemplate[
    dsl, strict_attrs, *Ts
] where Ts.all_conforms_to[Movable]():
    """Compile and bind a positional Maud-style HTML template at compile time.
    """
    return PositionalTemplate[dsl, strict_attrs, *Ts](*args^)
