"""Tests for Layer 0: typed HTML5 `__enum`/`__union` vocabulary and comptime validators."""

from std.testing import TestSuite, assert_equal, assert_false, assert_true

from moud import (
    AnyTag,
    AriaLive,
    AttrKey,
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
    is_valid_attr_name,
    is_valid_class_list,
    is_valid_custom_tag,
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
    assert_false(is_valid_class_list(""))
    assert_false(is_valid_class_list("   "))
    assert_false(is_valid_class_list('bad"class'))

    assert_true(is_valid_id("hero-1"))
    assert_false(is_valid_id("two words"))

    assert_true(is_valid_prefixed_attr("data-id"))
    assert_true(is_valid_prefixed_attr("aria-label"))
    assert_true(is_valid_prefixed_attr("hx-get"))
    assert_false(is_valid_prefixed_attr("data-"))
    assert_false(is_valid_prefixed_attr("foo-bar"))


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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
