"""Layer 3: Strict compile-time Maud-style HTML DSL compiler (`Template`, `BorrowedTemplate`, `BoundTemplate`, `html`)."""

from .engine import (
    BorrowedTemplate,
    BoundTemplate,
    PositionalTemplate,
    Template,
    html,
)
from .ir import (
    CompileError,
    CompileOutcome,
    CompiledHeader,
    CompiledPlan,
    ErrorKind,
    FieldPath,
    SlotMode,
    TemplateOp,
)
