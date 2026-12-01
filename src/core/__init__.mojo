"""Layer 1: Zero-allocation rendering traits, escaping writers, and composition nodes."""

from ._ref_visit import _DictVisit, _DictVisitor, _ItemVisitor, _RefVisit
from .escape import (
    EscapingWriter,
    RawTextWriter,
    comptime_escape_html,
    comptime_escape_raw_text,
    comptime_escape_static,
)
from .render import (
    Borrow,
    CommentNode,
    DoctypeNode,
    Either,
    EmptyNode,
    Fragment,
    Markup,
    PreEscaped,
    Render,
    borrow,
    comment,
    doctype,
    empty,
    fragment,
    is_html_value_renderable,
    raw_html,
    raw_static,
    render_to,
    render_to_string,
    write_html_value,
    write_raw_text_value,
)
