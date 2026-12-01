"""Layer 0: Closed HTML5 & SVG `__enum` and `__union` vocabularies and comptime validators."""

from .attrs import (
    AriaCurrent,
    AriaLive,
    AttrKey,
    BoolAttr,
    ButtonType,
    CrossOrigin,
    DecodingMode,
    Dir,
    EncType,
    FetchPriority,
    HttpMethod,
    InputType,
    LinkTarget,
    LoadingMode,
    PopoverMode,
    PreloadMode,
    ReferrerPolicy,
    SvgAttr,
    ThScope,
    ValueAttr,
)
from .names import (
    ascii_eq_ignore_case,
    enum_wire_name,
    enum_wire_name_by_idx,
    enum_wire_name_runtime,
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_custom_tag,
    is_valid_html_comment,
    is_valid_id,
    is_valid_prefixed_attr,
    lookup_enum_case,
    lookup_enum_case_idx,
)
from .tags import AnyTag, ContainerTag, CustomTag, Doctype, SvgTag, VoidTag
