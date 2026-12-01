"""Zero-allocation HTML text, attribute, and raw-text (`<script>`/`<style>`) escaping."""

from std.collections.string.string_span import get_static_string
from std.sys import simd_width_of

from ..vocab.tags import ContainerTag


@inline(.always)
def _is_escapable(b: Byte) -> Bool:
    return (
        b == Byte(ord("&"))
        or b == Byte(ord("<"))
        or b == Byte(ord(">"))
        or b == Byte(ord('"'))
        or b == Byte(ord("'"))
    )


@inline(.always)
def _escape_entity(b: Byte) -> StaticString:
    match b:
        case 38:  # '&'
            return StaticString("&amp;")
        case 60:  # '<'
            return StaticString("&lt;")
        case 62:  # '>'
            return StaticString("&gt;")
        case 34:  # '"'
            return StaticString("&quot;")
        case _:  # '\'' (39)
            return StaticString("&#39;")


@inline(.always)
def _find_next_escapable(ptr: ImmPointer[Byte, _], start: Int, end: Int) -> Int:
    """Return index of first HTML-escapable byte in `[start, end)`, or `end`.

    Uses portable SIMD chunk scanning (`simd_width_of[DType.uint8]()`) to skip
    clean runs at memory bandwidth speed before falling back to scalar scan.
    """
    var i = start
    comptime width = simd_width_of[DType.uint8]()

    comptime if width >= 4:
        comptime amp = SIMD[.uint8, width](Byte(ord("&")))
        comptime lt = SIMD[.uint8, width](Byte(ord("<")))
        comptime gt = SIMD[.uint8, width](Byte(ord(">")))
        comptime quot = SIMD[.uint8, width](Byte(ord('"')))
        comptime apos = SIMD[.uint8, width](Byte(ord("'")))

        while i + width <= end:
            var chunk = ptr.unsafe_load[width=width, alignment=1](i)
            var hit = (
                chunk.eq(amp)
                | chunk.eq(lt)
                | chunk.eq(gt)
                | chunk.eq(quot)
                | chunk.eq(apos)
            )
            if hit.reduce_or():
                break
            i += width

    while i < end:
        if _is_escapable(ptr[unsafe_offset=i]):
            return i
        i += 1
    return end


struct EscapingWriter[W: Writer, origin: MutOrigin](Writer):
    """Single-pass, zero-allocation `Writer` adapter that HTML-escapes all text.

    Clean contiguous slices are forwarded directly to the underlying `Writer`
    without intermediate `String` allocations.
    """

    var _inner: MutPointer[Self.W, Self.origin]

    @inline(.always)
    def __init__(out self, inner: MutPointer[Self.W, Self.origin]):
        self._inner = inner

    def write_string(mut self, string: StringSpan):
        var bytes = string.as_bytes()
        var n = len(bytes)
        if n == 0:
            return

        var ptr = bytes.unsafe_ptr()
        var cursor = 0
        while cursor < n:
            var next_esc = _find_next_escapable(ptr, cursor, n)
            if next_esc > cursor:
                var clean = StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=ptr.unsafe_offset(cursor),
                        length=next_esc - cursor,
                    )
                )
                self._inner[].write_string(clean)
            if next_esc < n:
                self._inner[].write_string(
                    _escape_entity(ptr[unsafe_offset=next_esc])
                )
                cursor = next_esc + 1
            else:
                break


struct RawTextWriter[tag: ContainerTag, W: Writer, origin: MutOrigin](Writer):
    """Zero-allocation `Writer` for raw-text elements (`<script>`, `<style>`).

    Prevents closing-tag injection (`</script`, `</style`) by rewriting `</`
    sequences (`<\\/` in `<script>`, `\\3c /` in `<style>`), including when `<`
    and `/` are split across consecutive `write_string` calls.
    """

    var _inner: MutPointer[Self.W, Self.origin]
    var _pending_lt: Bool

    @inline(.always)
    def __init__(out self, inner: MutPointer[Self.W, Self.origin]):
        comptime assert (
            Self.tag.is_raw_text()
        ), "RawTextWriter requires a raw-text tag (.script or .style)"
        self._inner = inner
        self._pending_lt = False

    @inline(.always)
    def _emit_escaped_close_seq(mut self):
        comptime if Self.tag == .script:
            self._inner[].write_string(StaticString("<\\/"))
        else:
            self._inner[].write_string(StaticString("\\3c /"))

    def write_string(mut self, string: StringSpan):
        var bytes = string.as_bytes()
        var n = len(bytes)
        if n == 0:
            return

        var ptr = bytes.unsafe_ptr()
        var cursor = 0

        if self._pending_lt:
            self._pending_lt = False
            if ptr[unsafe_offset=0] == Byte(ord("/")):
                self._emit_escaped_close_seq()
                cursor = 1
            else:
                self._inner[].write_string(StaticString("<"))

        var seg_start = cursor
        var i = cursor
        while i < n:
            if ptr[unsafe_offset=i] == Byte(ord("<")):
                if i + 1 < n and ptr[unsafe_offset=i + 1] == Byte(ord("/")):
                    if i > seg_start:
                        self._inner[].write_string(
                            StringSpan(
                                unsafe_from_utf8=Span(
                                    unsafe_ptr=ptr.unsafe_offset(seg_start),
                                    length=i - seg_start,
                                )
                            )
                        )
                    self._emit_escaped_close_seq()
                    i += 2
                    seg_start = i
                    continue
                elif i + 1 == n:
                    if i > seg_start:
                        self._inner[].write_string(
                            StringSpan(
                                unsafe_from_utf8=Span(
                                    unsafe_ptr=ptr.unsafe_offset(seg_start),
                                    length=i - seg_start,
                                )
                            )
                        )
                    self._pending_lt = True
                    return
            i += 1

        if seg_start < n:
            self._inner[].write_string(
                StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=ptr.unsafe_offset(seg_start),
                        length=n - seg_start,
                    )
                )
            )

    def flush(mut self):
        """Emit any trailing buffered `<` byte before closing the raw-text tag.
        """
        if self._pending_lt:
            self._pending_lt = False
            self._inner[].write_string(StaticString("<"))


def comptime_escape_html(text: StringSpan) -> String:
    """Escape HTML special characters in `text` (safe for `comptime` evaluation).
    """
    var bytes = text.as_bytes()
    var n = len(bytes)
    var out = String(capacity_bytes=n)
    var ptr = bytes.unsafe_ptr()

    var cursor = 0
    for i in range(n):
        var b = ptr[unsafe_offset=i]
        if _is_escapable(b):
            if i > cursor:
                out += StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=ptr.unsafe_offset(cursor), length=i - cursor
                    )
                )
            out += _escape_entity(b)
            cursor = i + 1

    if cursor < n:
        out += StringSpan(
            unsafe_from_utf8=Span(
                unsafe_ptr=ptr.unsafe_offset(cursor), length=n - cursor
            )
        )
    return out^


def comptime_escape_static[text: StaticString]() -> StaticString:
    """HTML-escape `text` at compile time and bake the result into `.rodata`."""
    return get_static_string[comptime_escape_html(text)]()
