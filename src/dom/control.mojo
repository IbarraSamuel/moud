"""Zero-allocation control-flow combinators (`when`, `when_lazy`, `when_some`, `either`, `either_lazy`, `each`, `each_el`)."""

from std.collections import ImmSpan
from std.collections.string.string_span import get_static_string
from std.reflection import reflect

from ..core.render import (
    Either,
    Render,
    is_html_value_renderable,
    write_html_value,
)
from ..vocab.tags import ContainerTag
from .attr import AttrPack, NoAttrs
from .element import _node_size_hint


# ===-----------------------------------------------------------------------===#
# Conditionals (eager & lazy)
# ===-----------------------------------------------------------------------===#


struct When[T: Movable & Deinitable](
    Copyable where conforms_to(T, Copyable), Deinitable, Movable, Render
):
    """Conditionally renders `node` only when `cond` is `True`."""

    comptime static_size_hint = _node_size_hint[Self.T]()

    var cond: Bool
    var node: Self.T

    def __init__(out self, cond: Bool, var node: Self.T):
        comptime assert is_html_value_renderable[Self.T](), String(
            t"when() node of type '{reflect[Self.T].name()}' is not renderable."
        )
        self.cond = cond
        self.node = node^

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        if self.cond:
            write_html_value(self.node, writer)


def when[T: Movable & Deinitable](cond: Bool, var node: T) -> When[T]:
    """Emit `node` only when `cond` is `True`."""
    return When[T](cond, node^)


struct WhenLazy[R: Movable & Deinitable, F: def() -> R](
    Copyable where conforms_to(F, Copyable), Deinitable, Movable, Render
):
    """Lazily evaluates `render_fn()` and renders its result only when `cond` is `True`.
    """

    comptime static_size_hint = _node_size_hint[Self.R]()

    var cond: Bool
    var render_fn: Self.F

    def __init__(out self, cond: Bool, var render_fn: Self.F):
        comptime assert is_html_value_renderable[Self.R](), String(
            t"when_lazy() return type '{reflect[Self.R].name()}' is not"
            t" renderable."
        )
        self.cond = cond
        self.render_fn = render_fn^

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        if self.cond:
            var node = self.render_fn()
            write_html_value(node, writer)


def when_lazy[
    R: Movable & Deinitable, F: def() -> R
](cond: Bool, var render_fn: F) -> WhenLazy[R, F]:
    """Lazily call `render_fn()` only when `cond` is `True`."""
    return WhenLazy[R, F](cond, render_fn^)


struct WhenSome[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](Copyable where conforms_to(F, Copyable), Deinitable, Movable, Render):
    """Zero-copy conditional unwrapping an `Optional[T]` lazily on `Some`."""

    comptime static_size_hint = _node_size_hint[Self.R]()

    var _opt: ImmPointer[Optional[Self.T], Self.origin]
    var render_fn: Self.F

    def __init__(
        out self, ref[Self.origin] opt: Optional[Self.T], var render_fn: Self.F
    ):
        comptime assert is_html_value_renderable[Self.R](), String(
            t"when_some() return type '{reflect[Self.R].name()}' is not"
            t" renderable."
        )
        self._opt = Pointer(to=opt)
        self.render_fn = render_fn^

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        if case .some(ref v) = self._opt[]:
            var node = self.render_fn(v)
            write_html_value(node, writer)


def when_some[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](ref[origin] opt: Optional[T], var render_fn: F) -> WhenSome[T, R, F, origin]:
    """Lazily invoke `render_fn(val)` only when `opt` is `Some`, without copying `opt`.
    """
    return WhenSome[T, R, F, origin](opt, render_fn^)


def either[
    A: Movable & Deinitable, B: Movable & Deinitable
](cond: Bool, var if_true: A, var if_false: B) -> Either[A, B]:
    """Return a stack-allocated `Either` union selecting between two typed branches.
    """
    if cond:
        return Either[A, B].left(if_true^)
    return Either[A, B].right(if_false^)


struct EitherLazy[
    A: Movable & Deinitable,
    B: Movable & Deinitable,
    FL: def() -> A,
    FR: def() -> B,
](
    Copyable where conforms_to(FL, Copyable) and conforms_to(FR, Copyable),
    Deinitable,
    Movable,
    Render,
):
    """Lazily evaluates ONLY the selected branch closure (`if_true` or `if_false`).
    """

    comptime static_size_hint = max(
        _node_size_hint[Self.A](), _node_size_hint[Self.B]()
    )

    var cond: Bool
    var if_true: Self.FL
    var if_false: Self.FR

    def __init__(
        out self, cond: Bool, var if_true: Self.FL, var if_false: Self.FR
    ):
        comptime assert is_html_value_renderable[Self.A](), String(
            t"either_lazy() true branch '{reflect[Self.A].name()}' is not"
            t" renderable."
        )
        comptime assert is_html_value_renderable[Self.B](), String(
            t"either_lazy() false branch '{reflect[Self.B].name()}' is not"
            t" renderable."
        )
        self.cond = cond
        self.if_true = if_true^
        self.if_false = if_false^

    @inline(.always)
    def render_to(self, mut writer: Some[Writer]):
        if self.cond:
            var a = self.if_true()
            write_html_value(a, writer)
        else:
            var b = self.if_false()
            write_html_value(b, writer)


def either_lazy[
    A: Movable & Deinitable,
    B: Movable & Deinitable,
    FL: def() -> A,
    FR: def() -> B,
](cond: Bool, var if_true: FL, var if_false: FR) -> EitherLazy[A, B, FL, FR]:
    """Lazily evaluate and render only the taken branch (`if_true` or `if_false`).
    """
    return EitherLazy[A, B, FL, FR](cond, if_true^, if_false^)


# ===-----------------------------------------------------------------------===#
# Monomorphized zero-overhead iteration (`each`, `each_el`)
# ===-----------------------------------------------------------------------===#


struct EachDirect[T: AnyType, origin: ImmOrigin](
    Render, TrivialRegisterPassable
):
    """Zero-callback, zero-copy loop combinator rendering each `T` directly."""

    comptime static_size_hint: Int = 0

    var items: ImmSpan[Self.T, Self.origin]

    def __init__(
        out self, items: ImmSpan[Self.T, Self.origin]
    ) __accesses(none Self.origin):
        comptime assert is_html_value_renderable[
            Self.T
        ](), (
            t"each() element type '{reflect[Self.T].name()}' is not renderable."
        )
        self.items = items

    def render_to(self, mut writer: Some[Writer]):
        for i in range(len(self.items)):
            write_html_value(self.items[i], writer)


struct EachEl[tag: ContainerTag, A: AttrPack, T: AnyType, origin: ImmOrigin](
    Copyable where conforms_to(A, Copyable),
    Deinitable where conforms_to(A, Deinitable),
    Movable where conforms_to(A, Movable),
    Render,
):
    """Zero-callback, zero-copy loop wrapping each item in `<tag ...>item</tag>`
    with `.rodata`-folded tags and static attributes.
    """

    comptime static_size_hint: Int = 0
    comptime _open_prefix = get_static_string[
        "<", ContainerTag.wire_name[Self.tag](), Self.A.folded_static_html
    ]()
    comptime _open_complete = get_static_string[Self._open_prefix, ">"]()
    comptime _close_tag = ContainerTag.close_tag[Self.tag]()

    var attrs: Self.A
    var items: ImmSpan[Self.T, Self.origin]

    def __init__(
        out self, var attrs: Self.A, items: ImmSpan[Self.T, Self.origin]
    ) where conforms_to(Self.A, Movable) __accesses(none Self.origin):
        comptime assert (
            not Self.tag.is_raw_text()
        ), "each_el does not support raw-text tags (.script/.style)."
        comptime assert is_html_value_renderable[
            Self.T
        ](), (
            t"each_el() item type '{reflect[Self.T].name()}' is not renderable."
        )
        self.attrs = attrs^
        self.items = items

    def render_to(self, mut writer: Some[Writer]):
        for i in range(len(self.items)):
            comptime if not Self.A.has_dynamic:
                writer.write_string(Self._open_complete)
            else:
                writer.write_string(Self._open_prefix)
                self.attrs.write_dynamic_attrs(writer)
                writer.write_string(StaticString(">"))
            write_html_value(self.items[i], writer)
            writer.write_string(Self._close_tag)


struct Each[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](Copyable where conforms_to(F, Copyable), Deinitable, Movable, Render):
    """Lazy zero-allocation loop combinator streaming `render_fn(item)` per element.
    """

    comptime static_size_hint: Int = 0

    var items: ImmSpan[Self.T, Self.origin]
    var render_fn: Self.F

    def __init__(
        out self, items: ImmSpan[Self.T, Self.origin], var render_fn: Self.F
    ) __accesses(none Self.origin):
        comptime assert is_html_value_renderable[
            Self.R
        ](), t"each() return type '{reflect[Self.R].name()}' is not renderable."
        self.items = items
        self.render_fn = render_fn^

    def render_to(self, mut writer: Some[Writer]):
        for i in range(len(self.items)):
            var node = self.render_fn(self.items[i])
            write_html_value(node, writer)


def each[
    T: AnyType, origin: ImmOrigin
](items: ImmSpan[T, origin]) -> EachDirect[T, origin]:
    """Stream each renderable item in `items` directly with zero copies and no callback.
    """
    return EachDirect[T, origin](items)


def each[
    T: AnyType, origin: ImmOrigin
](ref[origin] items: List[T]) -> EachDirect[T, type_of(Span(items)).origin]:
    """Stream each renderable item in `items` directly with zero copies and no callback.
    """
    return EachDirect[T, type_of(Span(items)).origin](Span(items))


def each[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](items: ImmSpan[T, origin], var render_fn: F) -> Each[T, R, F, origin]:
    """Stream HTML rendered by `render_fn` for every item in `items` with zero temp buffers.
    """
    return Each[T, R, F, origin](items, render_fn^)


def each[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](ref[origin] items: List[T], var render_fn: F) -> Each[
    T, R, F, type_of(Span(items)).origin
]:
    """Stream HTML rendered by `render_fn` for every item in `items` (borrowing `List`).
    """
    return Each[T, R, F, type_of(Span(items)).origin](Span(items), render_fn^)


def each_el[
    tag: ContainerTag, T: AnyType, origin: ImmOrigin
](items: ImmSpan[T, origin]) -> EachEl[tag, NoAttrs, T, origin]:
    """Wrap each item of `items` in `<tag>...</tag>` with zero copies and no callback.
    """
    return EachEl[tag, NoAttrs, T, origin](NoAttrs(), items)


def each_el[
    tag: ContainerTag, T: AnyType, origin: ImmOrigin
](ref[origin] items: List[T]) -> EachEl[
    tag, NoAttrs, T, type_of(Span(items)).origin
]:
    """Wrap each item of `items` in `<tag>...</tag>` with zero copies and no callback.
    """
    return EachEl[tag, NoAttrs, T, type_of(Span(items)).origin](
        NoAttrs(), Span(items)
    )


def each_el[
    A: AttrPack & Movable, //, tag: ContainerTag, T: AnyType, origin: ImmOrigin
](var attrs: A, items: ImmSpan[T, origin]) -> EachEl[tag, A, T, origin]:
    """Wrap each item of `items` in `<tag ...>...</tag>` with validated attributes.
    """
    return EachEl[tag, A, T, origin](attrs^, items)


def each_el[
    A: AttrPack & Movable, //, tag: ContainerTag, T: AnyType, origin: ImmOrigin
](var attrs: A, ref[origin] items: List[T]) -> EachEl[
    tag, A, T, type_of(Span(items)).origin
]:
    """Wrap each item of `items` in `<tag ...>...</tag>` (borrowing `List`)."""
    return EachEl[tag, A, T, type_of(Span(items)).origin](attrs^, Span(items))


def each[
    T: AnyType, N: Int, origin: ImmOrigin
](ref[origin] items: Array[T, N]) -> EachDirect[T, type_of(Span(items)).origin]:
    """Stream each renderable item in `Array` directly with zero copies and no callback.
    """
    return EachDirect[T, type_of(Span(items)).origin](Span(items))


def each[
    T: AnyType,
    N: Int,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](ref[origin] items: Array[T, N], var render_fn: F) -> Each[
    T, R, F, type_of(Span(items)).origin
]:
    """Stream HTML rendered by `render_fn` for every item in `Array`."""
    return Each[T, R, F, type_of(Span(items)).origin](Span(items), render_fn^)


def each_el[
    tag: ContainerTag, T: AnyType, N: Int, origin: ImmOrigin
](ref[origin] items: Array[T, N]) -> EachEl[
    tag, NoAttrs, T, type_of(Span(items)).origin
]:
    """Wrap each item of `Array` in `<tag>...</tag>` with zero copies and no callback.
    """
    return EachEl[tag, NoAttrs, T, type_of(Span(items)).origin](
        NoAttrs(), Span(items)
    )


def each_el[
    A: AttrPack & Movable,
    //,
    tag: ContainerTag,
    T: AnyType,
    N: Int,
    origin: ImmOrigin,
](var attrs: A, ref[origin] items: Array[T, N]) -> EachEl[
    tag, A, T, type_of(Span(items)).origin
]:
    """Wrap each item of `Array` in `<tag ...>...</tag>` with validated attributes.
    """
    return EachEl[tag, A, T, type_of(Span(items)).origin](attrs^, Span(items))
