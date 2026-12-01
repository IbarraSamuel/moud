"""Layer 1: Zero-allocation rendering traits, escaping writers, and composition nodes."""

from .escape import (
    EscapingWriter,
    RawTextWriter,
    comptime_escape_html,
    comptime_escape_static,
)
from .render import (
    DoctypeNode,
    Either,
    Fragment,
    Markup,
    PreEscaped,
    Render,
    doctype,
    fragment,
    is_html_value_renderable,
    raw_html,
    raw_static,
    render_to,
    render_to_string,
    write_html_value,
)
