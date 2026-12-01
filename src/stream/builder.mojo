"""Layer 2b: Linear RAII `with`-block streaming HTML builder."""

from std.collections.string.string_span import get_static_string

from ..core.render import write_html_value
from ..dom.attr import AttrPack, NoAttrs
from ..vocab.tags import ContainerTag, Doctype, VoidTag


struct TagScope[tag: ContainerTag, W: Writer, origin: MutOrigin](Movable):
    """Move-only RAII context manager that writes `</tag>` deterministically on exit.

    Non-copyable by design: every opened tag is closed exactly once via
    `__exit__(deinit self)`, even on early `return` or raised errors.
    """

    var _writer: MutPointer[Self.W, Self.origin]

    def __init__[
        A: AttrPack
    ](out self, writer: MutPointer[Self.W, Self.origin], attrs: A):
        comptime assert not Self.tag.is_raw_text(), (
            "Use el[.script]/el[.style] for raw-text tags to ensure </script>"
            " guarding."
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
    def __enter__(mut self) -> HtmlStream[Self.W, origin_of(self)]:
        return HtmlStream[Self.W, origin_of(self)](
            MutPointer[Self.W, origin_of(self)](
                unsafe_from_address=Int(self._writer)
            )
        )

    @inline(.always)
    def __exit__(deinit self):
        self._writer[].write_string(ContainerTag.close_tag[Self.tag]())


struct HtmlStream[W: Writer, origin: MutOrigin](Movable):
    """Imperative, zero-allocation streaming HTML cursor over any `Writer`."""

    var _writer: MutPointer[Self.W, Self.origin]

    @inline(.always)
    def __init__(out self, writer: MutPointer[Self.W, Self.origin]):
        self._writer = writer

    @inline(.always)
    def doctype[kind: Doctype = .html5](mut self):
        self._writer[].write_string(Doctype.wire_bytes[kind]())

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
        """Emit a void element with a validated `Attrs` pack."""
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
        comptime for i in range(Cs.length):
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
        """Emit an inline container element with attributes and children."""
        self._emit_el[tag](attrs, *children)

    @inline(.always)
    def open[
        tag: ContainerTag
    ](mut self) -> TagScope[tag, Self.W, origin_of(self)]:
        """Open a scoped container tag closed automatically when `with` exits.
        """
        return TagScope[tag, Self.W, origin_of(self)](
            MutPointer[Self.W, origin_of(self)](
                unsafe_from_address=Int(self._writer)
            ),
            NoAttrs(),
        )

    @inline(.always)
    def open[
        A: AttrPack, //, tag: ContainerTag
    ](mut self, attrs: A) -> TagScope[tag, Self.W, origin_of(self)]:
        """Open a scoped container tag with attributes closed automatically on exit.
        """
        return TagScope[tag, Self.W, origin_of(self)](
            MutPointer[Self.W, origin_of(self)](
                unsafe_from_address=Int(self._writer)
            ),
            attrs,
        )


def html_stream[
    W: Writer, origin: MutOrigin
](ref[origin] writer: W) -> HtmlStream[W, origin]:
    """Create a zero-allocation `HtmlStream` borrowing `writer`."""
    return HtmlStream[W, origin](Pointer(to=writer))
