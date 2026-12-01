"""Layer 3: Strict compile-time Maud-style HTML DSL compiler (`Template`, `html`)."""

from .engine import BoundTemplate, PositionalTemplate, Template, html
from .ir import (
    CompileError,
    CompileOutcome,
    CompiledHeader,
    ErrorKind,
    TemplateOp,
)
