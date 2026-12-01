"""Closed HTML5 attribute vocabularies and constrained attribute-value `__enum`s."""

from std.collections.string.string_span import get_static_string

from .names import enum_wire_name, lookup_enum_case


__enum BoolAttr(Writable):
    """Standard HTML5 boolean attributes (presence = true, absence = false)."""

    case allowfullscreen
    case async_
    case autofocus
    case autoplay
    case checked
    case controls
    case default
    case defer_
    case disabled
    case formnovalidate
    case hidden
    case inert
    case ismap
    case itemscope
    case loop
    case multiple
    case muted
    case nomodule
    case novalidate
    case open
    case playsinline
    case popover
    case readonly
    case required
    case reversed
    case selected
    case shadowrootclonable

    @staticmethod
    def wire_name[attr: Self]() -> StaticString:
        """Return the compile-time `.rodata` HTML attribute name."""
        return enum_wire_name[Self, attr]()

    @staticmethod
    def static_html[attr: Self]() -> StaticString:
        """Return ` attr` as a compile-time `.rodata` `StaticString`."""
        return get_static_string[" ", Self.wire_name[attr]()]()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        return lookup_enum_case[Self](name)


__enum ValueAttr(Writable):
    """Standard HTML5 and ARIA key-value attributes."""

    # Global attributes
    case id
    case class_
    case style
    case title
    case lang
    case dir
    case role
    case tabindex
    case slot
    case part
    case draggable
    case contenteditable
    case spellcheck
    case translate
    case access_key
    case autocapitalize
    case enterkeyhint
    case inputmode
    case is_
    case nonce
    case itemid
    case itemprop
    case itemref
    case itemtype

    # Links, media & resources
    case href
    case src
    case alt
    case rel
    case target
    case download
    case media
    case sizes
    case srcset
    case as_
    case crossorigin
    case integrity
    case referrerpolicy
    case loading
    case decoding
    case fetchpriority
    case width
    case height
    case poster
    case preload
    case sandbox
    case srcdoc
    case allow
    case usemap
    case coords
    case shape

    # Document metadata
    case charset
    case content
    case http_equiv
    case name
    case value

    # Forms
    case type
    case placeholder
    case action
    case method
    case enctype
    case accept
    case accept_charset
    case autocomplete
    case for_
    case form
    case formaction
    case formenctype
    case formmethod
    case formtarget
    case min
    case max
    case step
    case pattern
    case maxlength
    case minlength
    case rows
    case cols
    case wrap
    case list
    case capture
    case dirname
    case high
    case low
    case optimum
    case size
    case popovertarget
    case popovertargetaction

    # Tables & lists
    case colspan
    case rowspan
    case headers
    case scope
    case span
    case start
    case cite
    case datetime

    # ARIA attributes
    case aria_label
    case aria_labelledby
    case aria_describedby
    case aria_hidden
    case aria_live
    case aria_expanded
    case aria_controls
    case aria_current
    case aria_disabled
    case aria_selected
    case aria_checked
    case aria_pressed
    case aria_modal
    case aria_busy
    case aria_invalid
    case aria_haspopup
    case aria_owns
    case aria_atomic
    case aria_relevant
    case aria_valuemin
    case aria_valuemax
    case aria_valuenow
    case aria_valuetext
    case aria_role_description
    case aria_errormessage
    case aria_details
    case aria_keyshortcuts

    @staticmethod
    def wire_name[attr: Self]() -> StaticString:
        """Return the compile-time `.rodata` HTML attribute name."""
        comptime match attr:
            case .access_key:
                return StaticString("accesskey")
            case .aria_role_description:
                return StaticString("aria-roledescription")
            case _:
                return enum_wire_name[Self, attr]()

    @staticmethod
    def attr_prefix[attr: Self]() -> StaticString:
        """Return ` attr="` as a compile-time `.rodata` `StaticString`."""
        return get_static_string[" ", Self.wire_name[attr](), '="']()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        if name == "accesskey":
            return Self.access_key
        if name == "aria-roledescription":
            return Self.aria_role_description
        return lookup_enum_case[Self](name)


# ===-----------------------------------------------------------------------===#
# Constrained attribute-value enums (IDE autocomplete on BOTH key and value)
# ===-----------------------------------------------------------------------===#


__enum InputType(Writable):
    """Valid `<input type="...">` values."""

    case button
    case checkbox
    case color
    case date
    case datetime_local
    case email
    case file
    case hidden
    case image
    case month
    case number
    case password
    case radio
    case range
    case reset
    case search
    case submit
    case tel
    case text
    case time
    case url
    case week

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum HttpMethod(Writable):
    """Valid `<form method="...">` values."""

    case get
    case post
    case dialog

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum LinkTarget(Writable):
    """Standard browsing-context `<a target="...">` keywords."""

    case self_
    case blank
    case parent
    case top

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        comptime match val:
            case .self_:
                return StaticString("_self")
            case .blank:
                return StaticString("_blank")
            case .parent:
                return StaticString("_parent")
            case .top:
                return StaticString("_top")


__enum ButtonType(Writable):
    """Valid `<button type="...">` values."""

    case button
    case submit
    case reset

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum Dir(Writable):
    """Valid `dir="..."` text-direction values."""

    case ltr
    case rtl
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum LoadingMode(Writable):
    """Valid `loading="..."` values for `<img>` and `<iframe>`."""

    case lazy
    case eager

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum DecodingMode(Writable):
    """Valid `decoding="..."` values for `<img>`."""

    case sync
    case async_
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum CrossOrigin(Writable):
    """Valid `crossorigin="..."` values."""

    case anonymous
    case use_credentials

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum ReferrerPolicy(Writable):
    """Valid `referrerpolicy="..."` values."""

    case no_referrer
    case no_referrer_when_downgrade
    case origin
    case origin_when_cross_origin
    case same_origin
    case strict_origin
    case strict_origin_when_cross_origin
    case unsafe_url

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__enum AriaLive(Writable):
    """Valid `aria-live="..."` politeness values."""

    case off
    case polite
    case assertive

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()


__union AttrKey(Equatable, ImplicitlyCopyable, Writable):
    """Unified attribute key ADT covering typed enums and validated prefixes."""

    case value(ValueAttr)
    case flag(BoolAttr)
    case data(StaticString)
    case aria(StaticString)
    case hx(StaticString)
    case custom(StaticString)
