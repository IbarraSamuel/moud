"""Layer 2b: Linear RAII `with`-block streaming HTML builder & DOM-Stream bridge."""

from std.collections import ImmSpan
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.escape import RawTextWriter
from ..core.render import Render, _write_raw_text_inner, write_html_value
from ..dom.attr import AttrPack, HtmlAttr, NoAttrs
from ..vocab.names import is_valid_custom_tag, is_valid_html_comment
from ..vocab.tags import ContainerTag, Doctype, SvgTag, VoidTag


def _validate_stream_children[tag_name: StaticString, *Cs: AnyType]():
    comptime for i in range(Cs.length):
        comptime if conforms_to(Cs[i], HtmlAttr) or conforms_to(
            Cs[i], AttrPack
        ):
            comptime assert False, String(
                t"Child {i} of <{tag_name}> is an attribute"
                t" ({reflect[Cs[i]].base_name()}); wrap multiple attributes"
                t" in attrs(...)."
            )


struct TagScope[tag: ContainerTag, W: Writer, origin: MutOrigin](
    not Deinitable else "TagScope must be used inside a `with` block",
    Movable,
):
    """Linear move-only RAII context manager that writes `</tag>` deterministically on exit.

    Non-copyable and non-`Deinitable` by design: omitting `with` is a hard
    compile error, and every opened tag is closed exactly once via
    `__exit__(deinit self)`, even on early `return` or raised errors.
    """

    var _writer: MutPointer[Self.W, Self.origin]

    def __init__[
        A: AttrPack
    ](out self, writer: MutPointer[Self.W, Self.origin], attrs: A):
        comptime assert not Self.tag.is_raw_text(), (
            "Use stream.el[.script]/stream.el[.style] or el[.script]/el[.style]"
            " for raw-text tags to ensure </script> guarding."
        )
        comptime open_prefix = get_static_string[
            "<", ContainerTag.wire_name[Self.tag](), A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        self._writer = writer
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))

    @inline(.always)
    def __enter__(
        mut self,
    ) -> HtmlStream[Self.W, Self.origin] __accesses(none Self.origin):
        return HtmlStream[Self.W, Self.origin](self._writer)

    @inline(.always)
    def __exit__(deinit self):
        self._writer[].write_string(ContainerTag.close_tag[Self.tag]())


struct CustomTagScope[name: StaticString, W: Writer, origin: MutOrigin](
    not Deinitable else "CustomTagScope must be used inside a `with` block",
    Movable,
):
    """Linear RAII context manager for a WHATWG-validated Web Component tag."""

    var _writer: MutPointer[Self.W, Self.origin]

    def __init__[
        A: AttrPack
    ](out self, writer: MutPointer[Self.W, Self.origin], attrs: A):
        comptime assert is_valid_custom_tag(Self.name), String(
            t"Invalid Web Component tag name '{Self.name}': must start with a"
            t" lowercase ASCII letter, contain '-', and not be reserved."
        )
        comptime open_prefix = get_static_string[
            "<", Self.name, A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        self._writer = writer
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))

    @inline(.always)
    def __enter__(
        mut self,
    ) -> HtmlStream[Self.W, Self.origin] __accesses(none Self.origin):
        return HtmlStream[Self.W, Self.origin](self._writer)

    @inline(.always)
    def __exit__(deinit self):
        self._writer[].write_string(get_static_string["</", Self.name, ">"]())


struct SvgTagScope[tag: SvgTag, W: Writer, origin: MutOrigin](
    not Deinitable else "SvgTagScope must be used inside a `with` block",
    Movable,
):
    """Linear move-only RAII context manager for an inline SVG container element.
    """

    var _writer: MutPointer[Self.W, Self.origin]

    def __init__[
        A: AttrPack
    ](out self, writer: MutPointer[Self.W, Self.origin], attrs: A):
        comptime open_prefix = get_static_string[
            "<", SvgTag.wire_name[Self.tag](), A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        self._writer = writer
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))

    @inline(.always)
    def __enter__(
        mut self,
    ) -> HtmlStream[Self.W, Self.origin] __accesses(none Self.origin):
        return HtmlStream[Self.W, Self.origin](self._writer)

    @inline(.always)
    def __exit__(deinit self):
        self._writer[].write_string(SvgTag.close_tag[Self.tag]())


struct HtmlStream[W: Writer, origin: MutOrigin](Movable):
    """Imperative, zero-allocation streaming HTML cursor over any `Writer`."""

    var _writer: MutPointer[Self.W, Self.origin]

    @inline(.always)
    def __init__(
        out self, writer: MutPointer[Self.W, Self.origin]
    ) __accesses(none Self.origin):
        self._writer = writer

    @inline(.always)
    def doctype[kind: Doctype = .html5](mut self):
        self._writer[].write_string(Doctype.wire_bytes[kind]())

    @inline(.always)
    def comment[text: StaticString](mut self):
        """Emit a compile-time validated HTML comment (`<!--text-->`) from `.rodata`.
        """
        comptime assert is_valid_html_comment(text), String(
            t"Invalid HTML comment '{text}': must not contain '--', NUL, start"
            t" with '>' or '->', or end with '-'."
        )
        self._writer[].write_string(get_static_string["<!--", text, "-->"]())

    @inline(.always)
    def render[T: AnyType](mut self, value: T):
        """Stream a `Render` component, `Optional[Renderable]`, or escaped `Writable` value.
        """
        write_html_value(value, self._writer[])

    @inline(.always)
    def text[T: AnyType](mut self, value: T):
        """Stream an auto-escaped `Writable` or pre-escaped `Render` value."""
        write_html_value(value, self._writer[])

    @inline(.always)
    def raw(mut self, html: StringSpan):
        """Stream trusted raw HTML verbatim without escaping."""
        self._writer[].write_string(html)

    @inline(.always)
    def void[tag: VoidTag](mut self):
        """Emit a void element (`<br>`, `<hr>`, ...) with no attributes."""
        self._writer[].write_string(VoidTag.empty_tag[tag]())

    @inline(.always)
    def void[A: AttrPack, //, tag: VoidTag](mut self, attrs: A):
        """Emit a void element with a single `HtmlAttr` or `Attrs` pack."""
        comptime open_prefix = get_static_string[
            "<", VoidTag.wire_name[tag](), A.folded_static_html
        ]()
        comptime complete = get_static_string[open_prefix, ">"]()
        comptime if not A.has_dynamic:
            self._writer[].write_string(complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))

    @inline(.always)
    def _emit_el[
        A: AttrPack, //, tag: ContainerTag, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        _validate_stream_children[ContainerTag.wire_name[tag](), *Cs]()
        comptime open_prefix = get_static_string[
            "<", ContainerTag.wire_name[tag](), A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))

        comptime if tag.is_raw_text():
            var raw_w = RawTextWriter[tag](self._writer[])
            comptime for i in range(Cs.length):
                comptime if not (
                    conforms_to(Cs[i], HtmlAttr) or conforms_to(Cs[i], AttrPack)
                ):
                    _write_raw_text_inner(children[i], raw_w)
            raw_w.flush()
        else:
            comptime for i in range(Cs.length):
                comptime if not (
                    conforms_to(Cs[i], HtmlAttr) or conforms_to(Cs[i], AttrPack)
                ):
                    write_html_value(children[i], self._writer[])

        self._writer[].write_string(ContainerTag.close_tag[tag]())

    @inline(.always)
    def el[
        tag: ContainerTag, *Cs: AnyType
    ](mut self, *children: *Cs) where Cs.length == 0 or not conforms_to(
        Cs[0], AttrPack
    ):
        """Emit an inline leaf container element without opening a `with` block.
        """
        self._emit_el[tag](NoAttrs(), *children)

    @inline(.always)
    def el[
        A: AttrPack, //, tag: ContainerTag, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        """Emit an inline container element with a single `HtmlAttr` or `Attrs` pack.
        """
        self._emit_el[tag](attrs, *children)

    @inline(.always)
    def _emit_custom_el[
        A: AttrPack, //, name: StaticString, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        comptime assert is_valid_custom_tag(name), String(
            t"Invalid Web Component tag name '{name}': must start with a"
            t" lowercase ASCII letter, contain '-', and not be reserved."
        )
        _validate_stream_children[name, *Cs]()
        comptime open_prefix = get_static_string[
            "<", name, A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))
        comptime for i in range(Cs.length):
            comptime if not (
                conforms_to(Cs[i], HtmlAttr) or conforms_to(Cs[i], AttrPack)
            ):
                write_html_value(children[i], self._writer[])
        self._writer[].write_string(get_static_string["</", name, ">"]())

    @inline(.always)
    def custom_el[
        name: StaticString, *Cs: AnyType
    ](mut self, *children: *Cs) where Cs.length == 0 or not conforms_to(
        Cs[0], AttrPack
    ):
        """Emit an inline Web Component custom element without attributes."""
        self._emit_custom_el[name](NoAttrs(), *children)

    @inline(.always)
    def custom_el[
        A: AttrPack, //, name: StaticString, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        """Emit an inline Web Component custom element with attributes."""
        self._emit_custom_el[name](attrs, *children)

    @inline(.always)
    def _emit_svg_el[
        A: AttrPack, //, tag: SvgTag, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        _validate_stream_children[SvgTag.wire_name[tag](), *Cs]()
        comptime open_prefix = get_static_string[
            "<", SvgTag.wire_name[tag](), A.folded_static_html
        ]()
        comptime open_complete = get_static_string[open_prefix, ">"]()
        comptime if not A.has_dynamic:
            self._writer[].write_string(open_complete)
        else:
            self._writer[].write_string(open_prefix)
            attrs.write_dynamic_attrs(self._writer[])
            self._writer[].write_string(StaticString(">"))
        comptime for i in range(Cs.length):
            comptime if not (
                conforms_to(Cs[i], HtmlAttr) or conforms_to(Cs[i], AttrPack)
            ):
                write_html_value(children[i], self._writer[])
        self._writer[].write_string(SvgTag.close_tag[tag]())

    @inline(.always)
    def svg_el[
        tag: SvgTag, *Cs: AnyType
    ](mut self, *children: *Cs) where Cs.length == 0 or not conforms_to(
        Cs[0], AttrPack
    ):
        """Emit an inline SVG child element without attributes."""
        self._emit_svg_el[tag](NoAttrs(), *children)

    @inline(.always)
    def svg_el[
        A: AttrPack, //, tag: SvgTag, *Cs: AnyType
    ](mut self, attrs: A, *children: *Cs):
        """Emit an inline SVG child element with attributes."""
        self._emit_svg_el[tag](attrs, *children)

    @inline(.always)
    def open[tag: ContainerTag](mut self) -> TagScope[tag, Self.W, Self.origin]:
        """Open a scoped container tag closed automatically when `with` exits.
        """
        return TagScope[tag, Self.W, Self.origin](self._writer, NoAttrs())

    @inline(.always)
    def open[
        A: AttrPack, //, tag: ContainerTag
    ](mut self, attrs: A) -> TagScope[tag, Self.W, Self.origin]:
        """Open a scoped container tag with attributes closed automatically on exit.
        """
        return TagScope[tag, Self.W, Self.origin](self._writer, attrs)

    @inline(.always)
    def custom_open[
        name: StaticString
    ](mut self) -> CustomTagScope[name, Self.W, Self.origin]:
        """Open a scoped Web Component tag closed automatically when `with` exits.
        """
        return CustomTagScope[name, Self.W, Self.origin](
            self._writer, NoAttrs()
        )

    @inline(.always)
    def custom_open[
        A: AttrPack, //, name: StaticString
    ](mut self, attrs: A) -> CustomTagScope[name, Self.W, Self.origin]:
        """Open a scoped Web Component tag with attributes closed on exit."""
        return CustomTagScope[name, Self.W, Self.origin](self._writer, attrs)

    @inline(.always)
    def svg_open[
        tag: SvgTag
    ](mut self) -> SvgTagScope[tag, Self.W, Self.origin]:
        """Open a scoped inline SVG tag closed automatically when `with` exits.
        """
        return SvgTagScope[tag, Self.W, Self.origin](self._writer, NoAttrs())

    @inline(.always)
    def svg_open[
        A: AttrPack, //, tag: SvgTag
    ](mut self, attrs: A) -> SvgTagScope[tag, Self.W, Self.origin]:
        """Open a scoped inline SVG tag with attributes closed automatically on exit.
        """
        return SvgTagScope[tag, Self.W, Self.origin](self._writer, attrs)


def html_stream[
    W: Writer, origin: MutOrigin
](ref[origin] writer: W) -> HtmlStream[W, origin]:
    """Create a zero-allocation `HtmlStream` borrowing `writer`."""
    return HtmlStream[W, origin](Pointer(to=writer))


# ===-----------------------------------------------------------------------===#
# Opt-in zero-heap DOM <-> Stream closure bridge (`DynWriter`, `AnyStream`)
# ===-----------------------------------------------------------------------===#


def _dyn_writer_trampoline[
    W: Writer
](ptr: MutPointer[NoneType, MutUnsafeUntrackedOrigin], s: StringSpan):
    # SAFETY: `_write_fn` is always paired with a `_ptr` originally bitcast from
    # a live `MutPointer[W, ...]`.
    ptr.unsafe_bitcast[W]()[].write_string(s)


struct DynWriter[origin: MutOrigin = MutUnsafeUntrackedOrigin](Writer):
    """Stack-only 16-byte type-erased `Writer` handle (zero heap allocations).

    Tracks the borrowed writer's `MutOrigin` when used directly (`DynWriter(w)`),
    avoiding `Int` address laundering. Intended as an opt-in escape hatch for
    `stream_node` / `each_stream` closures where monomorphized `each(items)` /
    `each_el[.li](items)` do not fit; incurs one indirect call per `write_string`.
    """

    var _ptr: MutPointer[NoneType, Self.origin]
    var _write_fn: def(
        MutPointer[NoneType, MutUnsafeUntrackedOrigin], StringSpan
    ) thin -> None

    @inline(.always)
    def __init__[
        W: Writer
    ](out self, inner: MutPointer[W, Self.origin]) __accesses(none Self.origin):
        # SAFETY: Opaque type-erased pointer paired with `_dyn_writer_trampoline[W]`.
        self._ptr = inner.unsafe_bitcast[NoneType]()
        self._write_fn = _dyn_writer_trampoline[W]

    @inline(.always)
    def __init__[W: Writer](out self, ref[Self.origin] inner: W):
        # SAFETY: Opaque type-erased pointer paired with `_dyn_writer_trampoline[W]`.
        self._ptr = Pointer(to=inner).unsafe_bitcast[NoneType]()
        self._write_fn = _dyn_writer_trampoline[W]

    @inline(.always)
    def write_string(mut self, string: StringSpan):
        # SAFETY: `self._ptr` remains valid for the duration of this call.
        self._write_fn(
            self._ptr.unsafe_origin_cast[MutUnsafeUntrackedOrigin](), string
        )


comptime AnyStream = HtmlStream[
    DynWriter[MutUnsafeUntrackedOrigin], MutUnsafeUntrackedOrigin
]
"""Type-erased `HtmlStream` alias passed to `stream_node` and `each_stream` closures."""


struct StreamNode[F: def(mut AnyStream) -> None](
    Copyable where conforms_to(F, Copyable),
    Deinitable,
    Movable,
    Render,
):
    """Embed an imperative Layer 2b `HtmlStream` closure inside a Layer 2 DOM tree.
    """

    comptime static_size_hint: Int = 0

    var _fn: Self.F

    def __init__(out self, var f: Self.F):
        self._fn = f^

    def render_to(self, mut writer: Some[Writer]):
        # SAFETY: `writer` and `dw` remain pinned on this stack frame for the
        # entire synchronous `self._fn(s)` call (`_ = dw` extends `dw` past it).
        var dw = DynWriter[MutUnsafeUntrackedOrigin](
            Pointer(to=writer).unsafe_origin_cast[MutUnsafeUntrackedOrigin]()
        )
        var s = AnyStream(
            Pointer(to=dw).unsafe_origin_cast[MutUnsafeUntrackedOrigin]()
        )
        self._fn(s)
        _ = dw


def stream_node[F: def(mut AnyStream) -> None](var f: F) -> StreamNode[F]:
    """Embed a zero-heap streaming closure `(mut s: AnyStream)` inside a DOM tree.
    """
    return StreamNode[F](f^)


struct EachStream[
    T: AnyType, F: def(T, mut AnyStream) -> None, origin: ImmOrigin
](
    Copyable where conforms_to(F, Copyable),
    Deinitable,
    Movable,
    Render,
):
    """Opt-in zero-heap loop combinator passing each borrowed item + `AnyStream`
    to a closure (no return type annotation or item copies required).
    """

    comptime static_size_hint: Int = 0

    var items: ImmSpan[Self.T, Self.origin]
    var _fn: Self.F

    def __init__(
        out self, items: ImmSpan[Self.T, Self.origin], var f: Self.F
    ) __accesses(none Self.origin):
        self.items = items
        self._fn = f^

    def render_to(self, mut writer: Some[Writer]):
        # SAFETY: `writer` and `dw` remain pinned on this stack frame for the
        # entire synchronous loop (`_ = dw` extends `dw` past it).
        var dw = DynWriter[MutUnsafeUntrackedOrigin](
            Pointer(to=writer).unsafe_origin_cast[MutUnsafeUntrackedOrigin]()
        )
        var s = AnyStream(
            Pointer(to=dw).unsafe_origin_cast[MutUnsafeUntrackedOrigin]()
        )
        for i in range(len(self.items)):
            self._fn(self.items[i], s)
        _ = dw


def each_stream[
    T: AnyType, F: def(T, mut AnyStream) -> None, origin: ImmOrigin
](items: ImmSpan[T, origin], var f: F) -> EachStream[T, F, origin]:
    """Stream each item in `items` via a `(item, mut s: AnyStream)` closure."""
    return EachStream[T, F, origin](items, f^)


def each_stream[
    T: AnyType, F: def(T, mut AnyStream) -> None, origin: ImmOrigin
](ref[origin] items: List[T], var f: F) -> EachStream[
    T, F, type_of(Span(items)).origin
]:
    """Stream each item in `items` (borrowing `List`) via a `(item, mut s: AnyStream)` closure.
    """
    return EachStream[T, F, type_of(Span(items)).origin](Span(items), f^)


def each_stream[
    T: AnyType, N: Int, F: def(T, mut AnyStream) -> None, origin: ImmOrigin
](ref[origin] items: Array[T, N], var f: F) -> EachStream[
    T, F, type_of(Span(items)).origin
]:
    """Stream each item in `Array` via a `(item, mut s: AnyStream)` closure."""
    return EachStream[T, F, type_of(Span(items)).origin](Span(items), f^)
