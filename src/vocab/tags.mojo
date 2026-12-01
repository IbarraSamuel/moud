"""Closed HTML5 element vocabularies (`ContainerTag`, `VoidTag`, `Doctype`, `CustomTag`, `AnyTag`)."""

from std.collections.string.string_span import get_static_string

from .names import (
    enum_wire_name,
    is_valid_custom_tag,
    lookup_enum_case,
)


__enum ContainerTag(Writable):
    """Standard HTML5 container elements that accept children and emit a closing tag.

    Void elements (`br`, `img`, `input`, etc.) are intentionally excluded and live
    in `VoidTag`, making invalid children on void tags an immediate IDE error.
    """

    # Document metadata & sectioning
    case html
    case head
    case title
    case body
    case header
    case footer
    case main
    case nav
    case section
    case article
    case aside
    case h1
    case h2
    case h3
    case h4
    case h5
    case h6
    case hgroup
    case address

    # Grouping & text semantics
    case div
    case span
    case p
    case pre
    case blockquote
    case ol
    case ul
    case li
    case dl
    case dt
    case dd
    case menu
    case search
    case figure
    case figcaption
    case a
    case em
    case strong
    case small
    case s
    case cite
    case q
    case dfn
    case abbr
    case ruby
    case rt
    case rp
    case data
    case time
    case code
    case var_
    case samp
    case kbd
    case sub
    case sup
    case i
    case b
    case u
    case mark
    case bdi
    case bdo
    case ins
    case del_

    # Tables
    case table
    case caption
    case colgroup
    case thead
    case tbody
    case tfoot
    case tr
    case th
    case td

    # Forms & interactive elements
    case form
    case label
    case button
    case select
    case datalist
    case optgroup
    case option
    case textarea
    case output
    case progress
    case meter
    case fieldset
    case legend
    case details
    case summary
    case dialog

    # Embedded media, scripting & templates
    case picture
    case iframe
    case object
    case video
    case audio
    case canvas
    case svg
    case math
    case map
    case script
    case noscript
    case style
    case template
    case slot

    @inline(.always)
    def is_raw_text(self) -> Bool:
        """Return True for HTML5 raw-text elements (`script`, `style`)."""
        return self == .script or self == .style

    @staticmethod
    def wire_name[tag: Self]() -> StaticString:
        """Return the compile-time `.rodata` HTML wire name for `tag`."""
        return enum_wire_name[Self, tag]()

    @staticmethod
    def open_prefix[tag: Self]() -> StaticString:
        """Return `<tag` as a compile-time `.rodata` `StaticString`."""
        return get_static_string["<", Self.wire_name[tag]()]()

    @staticmethod
    def open_tag[tag: Self]() -> StaticString:
        """Return `<tag>` as a compile-time `.rodata` `StaticString`."""
        return get_static_string["<", Self.wire_name[tag](), ">"]()

    @staticmethod
    def close_tag[tag: Self]() -> StaticString:
        """Return `</tag>` as a compile-time `.rodata` `StaticString`."""
        return get_static_string["</", Self.wire_name[tag](), ">"]()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        """Resolve an HTML5 wire name to its `ContainerTag` case."""
        return lookup_enum_case[Self](name)


__enum VoidTag(Writable):
    """The closed set of HTML5 void elements (no children, no closing tag)."""

    case area
    case base
    case br
    case col
    case embed
    case hr
    case img
    case input
    case link
    case meta
    case param
    case source
    case track
    case wbr

    @staticmethod
    def wire_name[tag: Self]() -> StaticString:
        """Return the compile-time `.rodata` HTML wire name for `tag`."""
        return enum_wire_name[Self, tag]()

    @staticmethod
    def open_prefix[tag: Self]() -> StaticString:
        """Return `<tag` as a compile-time `.rodata` `StaticString`."""
        return get_static_string["<", Self.wire_name[tag]()]()

    @staticmethod
    def empty_tag[tag: Self]() -> StaticString:
        """Return `<tag>` as a compile-time `.rodata` `StaticString`."""
        return get_static_string["<", Self.wire_name[tag](), ">"]()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        """Resolve an HTML5 wire name to its `VoidTag` case."""
        return lookup_enum_case[Self](name)


__enum Doctype(Writable):
    """HTML document type declarations."""

    case html5

    @staticmethod
    def wire_bytes[kind: Self]() -> StaticString:
        comptime match kind:
            case .html5:
                return StaticString("<!DOCTYPE html>")


struct CustomTag[name: StaticString](
    ImplicitlyCopyable, TrivialRegisterPassable
):
    """Compile-time validated WHATWG custom element name (Web Component)."""

    def __init__(out self):
        comptime assert is_valid_custom_tag(Self.name), String(
            t"Invalid HTML custom element name '{Self.name}': must start with a"
            t" lowercase ASCII letter, contain '-', use valid characters, and"
            t" not be a WHATWG reserved name."
        )

    @staticmethod
    def open_prefix() -> StaticString:
        comptime assert is_valid_custom_tag(Self.name), String(
            t"Invalid HTML custom element name '{Self.name}'."
        )
        return get_static_string["<", Self.name]()

    @staticmethod
    def close_tag() -> StaticString:
        comptime assert is_valid_custom_tag(Self.name), String(
            t"Invalid HTML custom element name '{Self.name}'."
        )
        return get_static_string["</", Self.name, ">"]()


__union AnyTag(Equatable, ImplicitlyCopyable, Writable):
    """Unified tag ADT covering standard containers, void elements, and Web Components.
    """

    case container(ContainerTag)
    case void(VoidTag)
    case custom(StaticString)
