"""Closed HTML5 & SVG attribute vocabularies and constrained attribute-value `enum`s."""

from std.collections.string.string_span import get_static_string

from .names import (
    _WireWritable,
    enum_wire_name,
    enum_wire_name_runtime,
    lookup_enum_case,
)


enum BoolAttr(Writable, _WireWritable):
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
    case download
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
    case shadowrootdelegatesfocus
    case shadowrootserializable

    comptime defer = Self.defer_

    @staticmethod
    def wire_name[attr: Self]() -> StaticString:
        """Return the compile-time `.rodata` HTML attribute name."""
        return enum_wire_name[Self, attr]()

    def wire_name(self) -> StaticString:
        """Return the `.rodata` HTML attribute name for a runtime `BoolAttr`."""
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_name())

    @staticmethod
    def static_html[attr: Self]() -> StaticString:
        """Return ` attr` as a compile-time `.rodata` `StaticString`."""
        return get_static_string[" ", Self.wire_name[attr]()]()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        return lookup_enum_case[Self](name)


enum ValueAttr(Writable, _WireWritable):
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
    case autocorrect
    case enterkeyhint
    case inputmode
    case is_
    case nonce
    case hidden
    case popover
    case itemid
    case itemprop
    case itemref
    case itemtype

    # Links, media & resources
    case href
    case hreflang
    case ping
    case src
    case alt
    case rel
    case target
    case download
    case media
    case sizes
    case srcset
    case as_
    case blocking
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
    case shadowrootmode
    case closedby
    case command
    case commandfor

    # Document metadata & OpenGraph
    case charset
    case content
    case http_equiv
    case name
    case property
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
    case aria_activedescendant
    case aria_atomic
    case aria_autocomplete
    case aria_busy
    case aria_checked
    case aria_colcount
    case aria_colindex
    case aria_colspan
    case aria_controls
    case aria_current
    case aria_describedby
    case aria_description
    case aria_details
    case aria_disabled
    case aria_errormessage
    case aria_expanded
    case aria_flowto
    case aria_haspopup
    case aria_hidden
    case aria_invalid
    case aria_keyshortcuts
    case aria_label
    case aria_labelledby
    case aria_level
    case aria_live
    case aria_modal
    case aria_multiline
    case aria_multiselectable
    case aria_orientation
    case aria_owns
    case aria_placeholder
    case aria_posinset
    case aria_pressed
    case aria_readonly
    case aria_relevant
    case aria_required
    case aria_role_description
    case aria_rowcount
    case aria_rowindex
    case aria_rowspan
    case aria_selected
    case aria_setsize
    case aria_sort
    case aria_valuemax
    case aria_valuemin
    case aria_valuenow
    case aria_valuetext

    comptime accesskey = Self.access_key
    comptime aria_roledescription = Self.aria_role_description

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

    def wire_name(self) -> StaticString:
        """Return the `.rodata` HTML attribute name for a runtime `ValueAttr`.
        """
        match self:
            case .access_key:
                return StaticString("accesskey")
            case .aria_role_description:
                return StaticString("aria-roledescription")
            case _:
                return enum_wire_name_runtime[Self](
                    self._get_enum_discriminant()
                )

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_name())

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


enum SvgAttr(Writable, _WireWritable):
    """Common inline SVG element attributes (including camelCase wire names)."""

    case xmlns
    case view_box
    case d
    case fill
    case stroke
    case stroke_width
    case stroke_linecap
    case stroke_linejoin
    case stroke_dasharray
    case stroke_opacity
    case fill_opacity
    case fill_rule
    case clip_rule
    case opacity
    case cx
    case cy
    case r
    case rx
    case ry
    case x
    case y
    case x1
    case y1
    case x2
    case y2
    case width
    case height
    case points
    case transform
    case preserve_aspect_ratio
    case class_
    case id
    case style
    case href
    case role
    case aria_hidden
    case aria_label
    case focusable
    case offset
    case stop_color
    case stop_opacity
    case gradient_units
    case clip_path
    case mask

    comptime viewBox = Self.view_box
    comptime preserveAspectRatio = Self.preserve_aspect_ratio
    comptime gradientUnits = Self.gradient_units

    @staticmethod
    def wire_name[attr: Self]() -> StaticString:
        """Return the compile-time `.rodata` SVG attribute name."""
        comptime match attr:
            case .view_box:
                return StaticString("viewBox")
            case .preserve_aspect_ratio:
                return StaticString("preserveAspectRatio")
            case .gradient_units:
                return StaticString("gradientUnits")
            case _:
                return enum_wire_name[Self, attr]()

    def wire_name(self) -> StaticString:
        """Return the `.rodata` SVG attribute name for a runtime `SvgAttr`."""
        match self:
            case .view_box:
                return StaticString("viewBox")
            case .preserve_aspect_ratio:
                return StaticString("preserveAspectRatio")
            case .gradient_units:
                return StaticString("gradientUnits")
            case _:
                return enum_wire_name_runtime[Self](
                    self._get_enum_discriminant()
                )

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_name())

    @staticmethod
    def attr_prefix[attr: Self]() -> StaticString:
        """Return ` attr="` as a compile-time `.rodata` `StaticString`."""
        return get_static_string[" ", Self.wire_name[attr](), '="']()

    @staticmethod
    def from_name(name: StaticString) -> Optional[Self]:
        if name == "viewBox":
            return Self.view_box
        if name == "preserveAspectRatio":
            return Self.preserve_aspect_ratio
        if name == "gradientUnits":
            return Self.gradient_units
        return lookup_enum_case[Self](name)


# ===-----------------------------------------------------------------------===#
# Constrained attribute-value enums (IDE autocomplete on BOTH key and value)
# ===-----------------------------------------------------------------------===#


enum InputType(Writable, _WireWritable):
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

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum HttpMethod(Writable, _WireWritable):
    """Valid `<form method="...">` values."""

    case get
    case post
    case dialog

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum LinkTarget(Writable, _WireWritable):
    """Standard browsing-context `<a target="...">` keywords."""

    case self_
    case blank
    case parent
    case top

    comptime self = Self.self_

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

    def wire_value(self) -> StaticString:
        match self:
            case .self_:
                return StaticString("_self")
            case .blank:
                return StaticString("_blank")
            case .parent:
                return StaticString("_parent")
            case .top:
                return StaticString("_top")

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum ButtonType(Writable, _WireWritable):
    """Valid `<button type="...">` values."""

    case button
    case submit
    case reset

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum Dir(Writable, _WireWritable):
    """Valid `dir="..."` text-direction values."""

    case ltr
    case rtl
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum LoadingMode(Writable, _WireWritable):
    """Valid `loading="..."` values for `<img>` and `<iframe>`."""

    case lazy
    case eager

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum DecodingMode(Writable, _WireWritable):
    """Valid `decoding="..."` values for `<img>`."""

    case sync
    case async_
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum CrossOrigin(Writable, _WireWritable):
    """Valid `crossorigin="..."` values."""

    case anonymous
    case use_credentials

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum ReferrerPolicy(Writable, _WireWritable):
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

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum AriaLive(Writable, _WireWritable):
    """Valid `aria-live="..."` politeness values."""

    case off
    case polite
    case assertive

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum EncType(Writable, _WireWritable):
    """Valid `<form enctype="...">` MIME types."""

    case urlencoded
    case multipart
    case plain

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        comptime match val:
            case .urlencoded:
                return StaticString("application/x-www-form-urlencoded")
            case .multipart:
                return StaticString("multipart/form-data")
            case .plain:
                return StaticString("text/plain")

    def wire_value(self) -> StaticString:
        match self:
            case .urlencoded:
                return StaticString("application/x-www-form-urlencoded")
            case .multipart:
                return StaticString("multipart/form-data")
            case .plain:
                return StaticString("text/plain")

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum FetchPriority(Writable, _WireWritable):
    """Valid `fetchpriority="..."` hint values."""

    case high
    case low
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum PreloadMode(Writable, _WireWritable):
    """Valid `<audio>` / `<video preload="...">` hint values."""

    case none
    case metadata
    case auto

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum ThScope(Writable, _WireWritable):
    """Valid `<th scope="...">` table header scope values."""

    case row
    case col
    case rowgroup
    case colgroup

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum PopoverMode(Writable, _WireWritable):
    """Valid `popover="..."` attribute modes."""

    case auto
    case manual
    case hint

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


enum AriaCurrent(Writable, _WireWritable):
    """Valid `aria-current="..."` values."""

    case page
    case step
    case location
    case date
    case time
    case true
    case false

    @staticmethod
    def wire_value[val: Self]() -> StaticString:
        return enum_wire_name[Self, val]()

    def wire_value(self) -> StaticString:
        return enum_wire_name_runtime[Self](self._get_enum_discriminant())

    def write_to(self, mut writer: Some[Writer]):
        writer.write_string(self.wire_value())


union AttrKey(Equatable, ImplicitlyCopyable, Writable):
    """Unified attribute key ADT covering typed enums and validated prefixes."""

    case value(ValueAttr)
    case flag(BoolAttr)
    case data(StaticString)
    case aria(StaticString)
    case hx(StaticString)
    case custom(StaticString)
