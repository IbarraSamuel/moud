"""Tests for Layer 0: typed HTML5 `enum`/`union` vocabulary and comptime validators."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    AriaLive,
    BoolAttr,
    ButtonType,
    ContainerTag,
    CrossOrigin,
    CustomTag,
    DecodingMode,
    Dir,
    Doctype,
    HttpMethod,
    InputType,
    LinkTarget,
    LoadingMode,
    ReferrerPolicy,
    ValueAttr,
    VoidTag,
)
from moud.vocab import (
    AnyTag,
    AriaCurrent,
    AttrKey,
    EncType,
    FetchPriority,
    PopoverMode,
    PreloadMode,
    SvgAttr,
    SvgTag,
    ThScope,
    ascii_eq_ignore_case,
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_custom_tag,
    is_valid_html_comment,
    is_valid_id,
    is_valid_prefixed_attr,
)


def test_container_tag_wire_names() raises:
    comptime h2_name = ContainerTag.wire_name[.h2]()
    comptime var_name = ContainerTag.wire_name[.var_]()
    comptime del_name = ContainerTag.wire_name[.del_]()
    comptime div_open = ContainerTag.open_tag[.div]()
    comptime div_close = ContainerTag.close_tag[.div]()

    assert_equal(h2_name, "h2")
    assert_equal(var_name, "var")
    assert_equal(del_name, "del")
    assert_equal(div_open, "<div>")
    assert_equal(div_close, "</div>")
    assert_true(ContainerTag.script.is_raw_text())
    assert_true(ContainerTag.style.is_raw_text())
    assert_false(ContainerTag.div.is_raw_text())


def test_void_tag_wire_names() raises:
    comptime br_tag = VoidTag.empty_tag[.br]()
    comptime img_prefix = VoidTag.open_prefix[.img]()
    assert_equal(br_tag, "<br>")
    assert_equal(img_prefix, "<img")


def test_tag_reverse_lookup() raises:
    var h2 = ContainerTag.from_name("h2")
    assert_true(h2 == ContainerTag.h2)
    var var_t = ContainerTag.from_name("var")
    assert_true(var_t == ContainerTag.var_)
    var del_t = ContainerTag.from_name("del")
    assert_true(del_t == ContainerTag.del_)
    assert_true(ContainerTag.from_name("br") is None)
    assert_true(ContainerTag.from_name("h99") is None)

    var br = VoidTag.from_name("br")
    assert_true(br == VoidTag.br)
    assert_true(VoidTag.from_name("div") is None)


def test_attr_wire_names_and_lookup() raises:
    comptime cls_name = ValueAttr.wire_name[.class_]()
    comptime for_name = ValueAttr.wire_name[.for_]()
    comptime aria_name = ValueAttr.wire_name[.aria_label]()
    comptime http_eq = ValueAttr.wire_name[.http_equiv]()
    comptime access = ValueAttr.wire_name[.access_key]()
    comptime href_prefix = ValueAttr.attr_prefix[.href]()

    assert_equal(cls_name, "class")
    assert_equal(for_name, "for")
    assert_equal(aria_name, "aria-label")
    assert_equal(http_eq, "http-equiv")
    assert_equal(access, "accesskey")
    assert_equal(href_prefix, ' href="')

    assert_true(ValueAttr.from_name("class") == ValueAttr.class_)
    assert_true(ValueAttr.from_name("aria-label") == ValueAttr.aria_label)
    assert_true(ValueAttr.from_name("accesskey") == ValueAttr.access_key)
    assert_true(ValueAttr.from_name("not-an-attr") is None)

    comptime disabled_html = BoolAttr.static_html[.disabled]()
    comptime async_html = BoolAttr.static_html[.async_]()
    assert_equal(disabled_html, " disabled")
    assert_equal(async_html, " async")
    assert_true(BoolAttr.from_name("defer") == BoolAttr.defer_)


def test_constrained_value_enums() raises:
    assert_equal(InputType.wire_value[.datetime_local](), "datetime-local")
    assert_equal(InputType.wire_value[.email](), "email")
    assert_equal(HttpMethod.wire_value[.post](), "post")
    assert_equal(LinkTarget.wire_value[.blank](), "_blank")
    assert_equal(LinkTarget.wire_value[.self_](), "_self")
    assert_equal(ButtonType.wire_value[.submit](), "submit")
    assert_equal(Dir.wire_value[.ltr](), "ltr")
    assert_equal(LoadingMode.wire_value[.lazy](), "lazy")
    assert_equal(DecodingMode.wire_value[.async_](), "async")
    assert_equal(CrossOrigin.wire_value[.use_credentials](), "use-credentials")
    assert_equal(ReferrerPolicy.wire_value[.no_referrer](), "no-referrer")
    assert_equal(AriaLive.wire_value[.polite](), "polite")
    assert_equal(Doctype.wire_bytes[.html5](), "<!DOCTYPE html>")


def test_custom_tag_and_validators() raises:
    var widget = CustomTag["my-card"]()
    _ = widget
    assert_equal(CustomTag["my-card"].open_prefix(), "<my-card")
    assert_equal(CustomTag["my-card"].close_tag(), "</my-card>")

    assert_true(is_valid_custom_tag("x-foo"))
    assert_true(is_valid_custom_tag("my-card-2"))
    assert_false(is_valid_custom_tag("mycard"))
    assert_false(is_valid_custom_tag("My-Card"))
    assert_false(is_valid_custom_tag("-bad"))
    assert_false(is_valid_custom_tag("font-face"))

    assert_true(is_valid_attr_name("data-user-id"))
    assert_false(is_valid_attr_name(""))
    assert_false(is_valid_attr_name("bad attr"))
    assert_false(is_valid_attr_name("a=b"))
    assert_false(is_valid_attr_name('a"b'))
    assert_false(is_valid_attr_name("a>b"))

    assert_true(is_valid_class_list("card flex gap-2"))
    assert_true(is_valid_class_list("[&>svg]:w-4 before:content-['*']"))
    assert_false(is_valid_class_list(""))
    assert_false(is_valid_class_list("   "))
    assert_false(is_valid_class_list("bad\nclass"))

    assert_true(is_valid_id("hero-1"))
    assert_false(is_valid_id("two words"))

    assert_true(is_valid_prefixed_attr("data-id"))
    assert_true(is_valid_prefixed_attr("aria-label"))
    assert_true(is_valid_prefixed_attr("hx-get"))
    assert_false(is_valid_prefixed_attr("data-"))
    assert_false(is_valid_prefixed_attr("foo-bar"))

    assert_true(ascii_eq_ignore_case("CLASS", "class"))
    assert_true(ascii_eq_ignore_case("Data-ID", "data-id"))
    assert_false(ascii_eq_ignore_case("href", "src"))

    assert_true(is_valid_html_comment(""))
    assert_true(is_valid_html_comment(" ok "))
    assert_false(is_valid_html_comment(">bad"))
    assert_false(is_valid_html_comment("->bad"))
    assert_false(is_valid_html_comment("a--b"))
    assert_false(is_valid_html_comment("bad-"))
    assert_false(is_valid_html_comment("a<!--b"))


def test_runtime_constrained_enum_wire_values() raises:
    var dt = InputType.datetime_local
    var tgt = LinkTarget.blank
    var tgt_self = LinkTarget.self
    var meth = HttpMethod.post
    var btype = ButtonType.submit
    var d = Dir.rtl
    var load = LoadingMode.lazy
    var dec = DecodingMode.async_
    var co = CrossOrigin.use_credentials
    var rp = ReferrerPolicy.no_referrer
    var al = AriaLive.assertive
    var enc = EncType.multipart
    var fp = FetchPriority.high
    var pl = PreloadMode.metadata
    var sc = ThScope.col
    var pm = PopoverMode.manual
    var ac = AriaCurrent.page
    var ac_t = AriaCurrent.true

    assert_equal(String(dt), "datetime-local")
    assert_equal(String(tgt), "_blank")
    assert_equal(String(tgt_self), "_self")
    assert_equal(String(meth), "post")
    assert_equal(String(btype), "submit")
    assert_equal(String(d), "rtl")
    assert_equal(String(load), "lazy")
    assert_equal(String(dec), "async")
    assert_equal(String(co), "use-credentials")
    assert_equal(String(rp), "no-referrer")
    assert_equal(String(al), "assertive")
    assert_equal(String(enc), "multipart/form-data")
    assert_equal(
        EncType.wire_value[.urlencoded](), "application/x-www-form-urlencoded"
    )
    assert_equal(EncType.wire_value[.plain](), "text/plain")
    assert_equal(String(fp), "high")
    assert_equal(String(pl), "metadata")
    assert_equal(String(sc), "col")
    assert_equal(String(pm), "manual")
    assert_equal(String(ac), "page")
    assert_equal(String(ac_t), "true")
    assert_equal(AriaCurrent.wire_value[.false](), "false")


def test_svg_vocab_and_new_html_attrs() raises:
    assert_equal(SvgTag.wire_name[.path](), "path")
    assert_equal(SvgTag.wire_name[.clip_path](), "clipPath")
    assert_equal(SvgTag.wire_name[.clipPath](), "clipPath")
    assert_equal(SvgTag.wire_name[.linear_gradient](), "linearGradient")
    assert_equal(SvgTag.wire_name[.radial_gradient](), "radialGradient")
    assert_equal(SvgTag.open_tag[.g](), "<g>")
    assert_equal(SvgTag.close_tag[.clip_path](), "</clipPath>")
    assert_equal(String(SvgTag.linear_gradient), "linearGradient")
    assert_true(SvgTag.from_name("clipPath") == SvgTag.clip_path)
    assert_true(SvgTag.from_name("path") == SvgTag.path)
    assert_true(SvgTag.from_name("div") is None)

    assert_equal(SvgAttr.wire_name[.view_box](), "viewBox")
    assert_equal(SvgAttr.wire_name[.viewBox](), "viewBox")
    assert_equal(
        SvgAttr.wire_name[.preserve_aspect_ratio](), "preserveAspectRatio"
    )
    assert_equal(SvgAttr.wire_name[.gradient_units](), "gradientUnits")
    assert_equal(SvgAttr.wire_name[.stroke_width](), "stroke-width")
    assert_equal(SvgAttr.wire_name[.clip_path](), "clip-path")
    assert_equal(SvgAttr.attr_prefix[.d](), ' d="')
    assert_equal(String(SvgAttr.view_box), "viewBox")
    assert_true(SvgAttr.from_name("viewBox") == SvgAttr.view_box)
    assert_true(SvgAttr.from_name("stroke-width") == SvgAttr.stroke_width)

    assert_equal(ValueAttr.wire_name[.property](), "property")
    assert_equal(ValueAttr.wire_name[.popover](), "popover")
    assert_equal(ValueAttr.wire_name[.hidden](), "hidden")
    assert_equal(ValueAttr.wire_name[.hreflang](), "hreflang")
    assert_equal(ValueAttr.wire_name[.aria_required](), "aria-required")
    assert_equal(ValueAttr.wire_name[.accesskey](), "accesskey")
    assert_equal(
        ValueAttr.wire_name[.aria_roledescription](), "aria-roledescription"
    )
    assert_equal(BoolAttr.wire_name[.download](), "download")
    assert_equal(BoolAttr.wire_name[.defer](), "defer")
    assert_true(ValueAttr.from_name("property") == ValueAttr.property)
    assert_true(BoolAttr.from_name("download") == BoolAttr.download)


def test_unions() raises:
    var t: AnyTag = .container(.h2)
    var kind: Int
    match t:
        case .container(.h2):
            kind = 1
        case .container(_):
            kind = 2
        case .void(_):
            kind = 3
        case .custom(_):
            kind = 4
    assert_equal(kind, 1)

    var k: AttrKey = .value(.href)
    var is_href = False
    if case .value(.href) = k:
        is_href = True
    assert_true(is_href)


def test_wire_writable_and_c1_controls() raises:
    assert_equal(String(ContainerTag.var_), "var")
    assert_equal(String(ContainerTag.del_), "del")
    assert_equal(String(ContainerTag.h2), "h2")
    assert_equal(String(VoidTag.br), "br")
    assert_equal(String(VoidTag.img), "img")
    assert_equal(String(Doctype.html5), "<!DOCTYPE html>")
    assert_equal(String(BoolAttr.async_), "async")
    assert_equal(String(BoolAttr.disabled), "disabled")
    assert_equal(String(ValueAttr.class_), "class")
    assert_equal(String(ValueAttr.access_key), "accesskey")
    assert_equal(String(ValueAttr.aria_label), "aria-label")

    # UTF-8 C1 control bytes (0xC2 0x80..0x9F) rejected
    assert_false(is_valid_attr_name("a\u0080b"))
    assert_false(is_valid_attr_name("a\u0085b"))
    assert_false(is_valid_attr_name("a\u009Fb"))
    assert_false(is_valid_class_list("card\u0080x"))
    assert_false(is_valid_class_list("card\u0085x"))
    assert_false(is_valid_class_list("card\u009Fx"))

    # Valid non-control multi-byte UTF-8 remains allowed
    assert_true(is_valid_class_list("café 日本語"))
    assert_true(is_valid_attr_name("data-café"))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
