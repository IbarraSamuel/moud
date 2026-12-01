"""Zero-cost typed HTML elements (`Element`, `VoidElement`, `CustomElement`)."""

from std.builtin.rebind import downcast
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.escape import RawTextWriter
from ..core.render import Render, is_html_value_renderable, write_html_value
from ..vocab.names import is_valid_custom_tag
from ..vocab.tags import ContainerTag, VoidTag
from .attr import AttrPack, Attrs, NoAttrs


def _children_size_hint[*Cs: AnyType]() -> Int:
    var total = 0
    comptime for i in range(Cs.length):
        comptime if conforms_to(Cs[i], Render):
            total += downcast[Cs[i], Render].static_size_hint
    return total


struct Element[tag: ContainerTag, A: AttrPack, *Children: AnyType](
    Copyable where (
        conforms_to(A, Copyable) and Children.all_conforms_to[Copyable]()
    ),
    Deinitable where (
        conforms_to(A, Deinitable) and Children.all_conforms_to[Deinitable]()
    ),
    Movable where (
        conforms_to(A, Movable) and Children.all_conforms_to[Movable]()
    ),
    Render,
):
    """Typed HTML5 container element with `.rodata`-folded tags & static attributes.

    `tag` is strictly a `ContainerTag`, so passing a void tag like `.br` is an
    immediate IDE error before compilation even runs.
    """

    comptime _open_prefix = get_static_string[
        "<", ContainerTag.wire_name[Self.tag](), Self.A.folded_static_html
    ]()
    comptime _open_complete = get_static_string[Self._open_prefix, ">"]()
    comptime _close_tag = ContainerTag.close_tag[Self.tag]()
    comptime static_size_hint = (
        Self._open_complete.byte_length()
        + Self._close_tag.byte_length()
        + _children_size_hint[*Self.Children]()
    )

    var attrs: Self.A
    var children: Tuple[*Self.Children]

    def __init__(
        out self, var attrs: Self.A, var *children: *Self.Children
    ) where (
        conforms_to(Self.A, Movable)
        and Self.Children.all_conforms_to[Movable]()
    ):
        comptime for i in range(Self.Children.length):
            comptime assert is_html_value_renderable[
                Self.Children[i]
            ](), String(
                t"Child {i} of <{ContainerTag.wire_name[Self.tag]()}> has"
                t" unrenderable type '{reflect[Self.Children[i]].name()}'."
            )
        self.attrs = attrs^
        self.children = Tuple[*Self.Children](*children^)

    def render_to(self, mut writer: Some[Writer]):
        comptime if not Self.A.has_dynamic:
            writer.write_string(Self._open_complete)
        else:
            writer.write_string(Self._open_prefix)
            self.attrs.write_dynamic_attrs(writer)
            writer.write_string(StaticString(">"))

        comptime if Self.tag.is_raw_text():
            var raw_w = RawTextWriter[Self.tag](Pointer(to=writer))
            comptime for i in range(Self.Children.length):
                comptime assert conforms_to(Self.Children[i], Writable), String(
                    t"Raw-text element <{ContainerTag.wire_name[Self.tag]()}>"
                    t" child must conform to `Writable`."
                )
                self.children[i].write_to(raw_w)
            raw_w.flush()
        else:
            comptime for i in range(Self.Children.length):
                write_html_value(self.children[i], writer)

        writer.write_string(Self._close_tag)


struct VoidElement[tag: VoidTag, A: AttrPack](
    Copyable where conforms_to(A, Copyable),
    Deinitable where conforms_to(A, Deinitable),
    Movable where conforms_to(A, Movable),
    Render,
):
    """Typed HTML5 void element (`<br>`, `<img>`, `<input>`, ...).

    Intentionally has NO children parameter or constructor overload: attempting
    to pass children to a void element fails immediately in the IDE.
    """

    comptime _open_prefix = get_static_string[
        "<", VoidTag.wire_name[Self.tag](), Self.A.folded_static_html
    ]()
    comptime _complete = get_static_string[Self._open_prefix, ">"]()
    comptime static_size_hint = Self._complete.byte_length()

    var attrs: Self.A

    def __init__(
        out self, var attrs: Self.A
    ) where conforms_to(Self.A, Movable):
        self.attrs = attrs^

    def render_to(self, mut writer: Some[Writer]):
        comptime if not Self.A.has_dynamic:
            writer.write_string(Self._complete)
        else:
            writer.write_string(Self._open_prefix)
            self.attrs.write_dynamic_attrs(writer)
            writer.write_string(StaticString(">"))


struct CustomElement[name: StaticString, A: AttrPack, *Children: AnyType](
    Copyable where (
        conforms_to(A, Copyable) and Children.all_conforms_to[Copyable]()
    ),
    Deinitable where (
        conforms_to(A, Deinitable) and Children.all_conforms_to[Deinitable]()
    ),
    Movable where (
        conforms_to(A, Movable) and Children.all_conforms_to[Movable]()
    ),
    Render,
):
    """Comptime-validated Web Component custom element (`<my-card>...</my-card>`).
    """

    comptime _open_prefix = get_static_string[
        "<", Self.name, Self.A.folded_static_html
    ]()
    comptime _open_complete = get_static_string[Self._open_prefix, ">"]()
    comptime _close_tag = get_static_string["</", Self.name, ">"]()
    comptime static_size_hint = (
        Self._open_complete.byte_length()
        + Self._close_tag.byte_length()
        + _children_size_hint[*Self.Children]()
    )

    var attrs: Self.A
    var children: Tuple[*Self.Children]

    def __init__(
        out self, var attrs: Self.A, var *children: *Self.Children
    ) where (
        conforms_to(Self.A, Movable)
        and Self.Children.all_conforms_to[Movable]()
    ):
        comptime assert is_valid_custom_tag(Self.name), String(
            t"Invalid Web Component tag name '{Self.name}': must start with a"
            t" lowercase ASCII letter, contain '-', and not be reserved."
        )
        comptime for i in range(Self.Children.length):
            comptime assert is_html_value_renderable[
                Self.Children[i]
            ](), String(
                t"Child {i} of <{Self.name}> is not renderable as HTML."
            )
        self.attrs = attrs^
        self.children = Tuple[*Self.Children](*children^)

    def render_to(self, mut writer: Some[Writer]):
        comptime if not Self.A.has_dynamic:
            writer.write_string(Self._open_complete)
        else:
            writer.write_string(Self._open_prefix)
            self.attrs.write_dynamic_attrs(writer)
            writer.write_string(StaticString(">"))

        comptime for i in range(Self.Children.length):
            write_html_value(self.children[i], writer)

        writer.write_string(Self._close_tag)


# ===-----------------------------------------------------------------------===#
# Ergonomic element constructors
# ===-----------------------------------------------------------------------===#


def el[
    tag: ContainerTag, *Cs: AnyType
](var *children: *Cs) -> Element[tag, NoAttrs, *Cs] where Cs.all_conforms_to[
    Movable
]() and (Cs.length == 0 or not conforms_to(Cs[0], AttrPack)):
    """Build a typed HTML5 container element without attributes."""
    return Element[tag, NoAttrs, *Cs](NoAttrs(), *children^)


def el[
    A: AttrPack & Movable, //, tag: ContainerTag, *Cs: AnyType
](var attrs: A, var *children: *Cs) -> Element[
    tag, A, *Cs
] where Cs.all_conforms_to[Movable]():
    """Build a typed HTML5 container element with a validated `Attrs` pack."""
    return Element[tag, A, *Cs](attrs^, *children^)


def void[tag: VoidTag]() -> VoidElement[tag, NoAttrs]:
    """Build a typed HTML5 void element (`<br>`, `<hr>`, ...) with no attributes.
    """
    return VoidElement[tag, NoAttrs](NoAttrs())


def void[
    A: AttrPack & Movable, //, tag: VoidTag
](var attrs: A) -> VoidElement[tag, A]:
    """Build a typed HTML5 void element with validated attributes (no children).
    """
    return VoidElement[tag, A](attrs^)


def custom_el[
    name: StaticString, *Cs: AnyType
](var *children: *Cs) -> CustomElement[
    name, NoAttrs, *Cs
] where Cs.all_conforms_to[Movable]() and (
    Cs.length == 0 or not conforms_to(Cs[0], AttrPack)
):
    """Build a comptime-validated Web Component custom element without attributes.
    """
    return CustomElement[name, NoAttrs, *Cs](NoAttrs(), *children^)


def custom_el[
    A: AttrPack & Movable, //, name: StaticString, *Cs: AnyType
](var attrs: A, var *children: *Cs) -> CustomElement[
    name, A, *Cs
] where Cs.all_conforms_to[Movable]():
    """Build a comptime-validated Web Component custom element with attributes.
    """
    return CustomElement[name, A, *Cs](attrs^, *children^)
