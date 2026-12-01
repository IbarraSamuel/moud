"""Internal zero-copy collection visitor traits & stdlib `__extension` conformances.

Shared by Layer 3 (`@for` in `src/template/engine.mojo`) and Layer 4
(reflection rendering in `src/core/render.mojo`) so iterating `List`, `Span`,
`Array`, and `Dict` performs zero element copies and supports move-only types
(`List[MoveOnly]`, `Span[MoveOnly]`, `Array[MoveOnly, N]`).
"""

from std.memory import AddressSpace


trait _ItemVisitor:
    """Visitor invoked with an immutable reference to each collection item."""

    def visit[Item: AnyType](mut self, item: Item):
        """Process a single borrowed item without copying."""
        ...


trait _RefVisit:
    """Sequence container supporting zero-copy borrowed item visitation."""

    def _visit_items[V: _ItemVisitor](self, mut visitor: V):
        """Visit every element in order via `visitor.visit(item)`."""
        ...


trait _DictVisitor:
    """Visitor invoked with immutable references to each dictionary entry."""

    def visit_entry[K: AnyType, V: AnyType](mut self, key: K, value: V):
        """Process a single borrowed `(key, value)` entry without copying."""
        ...


trait _DictVisit:
    """Mapping container supporting zero-copy borrowed entry visitation."""

    def _visit_entries[Vis: _DictVisitor](self, mut visitor: Vis):
        """Visit every `(key, value)` entry in order."""
        ...


__extension List(_RefVisit):
    def _visit_items[V: _ItemVisitor](self, mut visitor: V):
        for i in range(len(self)):
            visitor.visit(self[i])


__extension Span(_RefVisit):
    def _visit_items[V: _ItemVisitor](self, mut visitor: V):
        comptime if Self.address_space == AddressSpace.generic:
            var s = rebind[Span[Self.T, Self.origin, address_space=.generic]](
                self
            )
            for i in range(len(s)):
                visitor.visit(s[i])
        else:
            comptime assert (
                False
            ), "HTML iteration over Span requires generic address space."


__extension Array(_RefVisit):
    def _visit_items[V: _ItemVisitor](self, mut visitor: V):
        for i in range(Self.length):
            visitor.visit(self[i])


__extension Dict(_DictVisit):
    def _visit_entries[Vis: _DictVisitor](self, mut visitor: Vis):
        for entry in self.items():
            visitor.visit_entry(entry.key, entry.value)
