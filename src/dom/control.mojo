"""Zero-allocation control-flow combinators (`when`, `either`, `each`)."""

from std.reflection import reflect

from ..core.render import (
    Either,
    Render,
    is_html_value_renderable,
    write_html_value,
)


struct When[T: Movable & Deinitable](
    Copyable where conforms_to(T, Copyable), Deinitable, Movable, Render
):
    """Conditionally renders `node` only when `cond` is `True`."""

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


def either[
    A: Movable & Deinitable, B: Movable & Deinitable
](cond: Bool, var if_true: A, var if_false: B) -> Either[A, B]:
    """Return a stack-allocated `Either` union selecting between two typed branches.
    """
    if cond:
        return Either[A, B].left(if_true^)
    return Either[A, B].right(if_false^)


struct Each[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](Copyable where conforms_to(F, Copyable), Deinitable, Movable, Render):
    """Lazy zero-allocation loop combinator streaming `render_fn(item)` per element.
    """

    var items: Span[Self.T, Self.origin]
    var render_fn: Self.F

    def __init__(
        out self, items: Span[Self.T, Self.origin], var render_fn: Self.F
    ):
        comptime assert is_html_value_renderable[Self.R](), String(
            t"each() return type '{reflect[Self.R].name()}' is not renderable."
        )
        self.items = items
        self.render_fn = render_fn^

    def render_to(self, mut writer: Some[Writer]):
        for i in range(len(self.items)):
            var node = self.render_fn(self.items[i])
            write_html_value(node, writer)


def each[
    T: AnyType,
    R: Movable & Deinitable,
    F: def(T) -> R,
    origin: ImmOrigin,
](items: Span[T, origin], var render_fn: F) -> Each[T, R, F, origin]:
    """Stream HTML rendered by `render_fn` for every item in `items` with zero temp buffers.
    """
    return Each[T, R, F, origin](items, render_fn^)
