"""Layer 4: Compile-time reflection and typed `@__annotation` struct-to-HTML engine."""

from .annotations import (
    Attr,
    Cls,
    DataAttr,
    Flag,
    Flatten,
    Id,
    Layout,
    Raw,
    Skip,
    SkipIfEmpty,
    SkipIfNone,
    StructLayout,
    Tag,
    Void,
    validate_struct_html_annotations,
)
from .reflect_render import (
    TableView,
    struct_to_html,
    table_of,
    write_struct_html,
)
