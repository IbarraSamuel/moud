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
def _ascii_lower(b: Byte) -> Byte:
    if Byte(ord("A")) <= b <= Byte(ord("Z")):
        return b + Byte(32)
    return b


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

    @inline(.always)
    def __init__(out self, ref[Self.origin] inner: Self.W):
        self._inner = Pointer(to=inner)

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


@inline(.always)
def _is_raw_pattern_prefix[
    tag: ContainerTag
](buf: Array[Byte, 8], length: Int, next_byte: Byte) -> Bool:
    """Return True if `buf[0..length] + [next_byte]` is a prefix of a dangerous
    WHATWG raw-text breakout sequence (`</script` / `<!--` for `.script`,
    `</style` for `.style`).
    """
    var lb = _ascii_lower(next_byte)
    if length == 0:
        return next_byte == Byte(ord("<"))

    comptime if tag == .script:
        # Check `</script` (8 bytes, case-insensitive)
        var is_close = True
        comptime close_pat = StaticString("</script")
        var close_bytes = close_pat.as_bytes()
        if length < 8:
            var cp = close_bytes.unsafe_ptr()
            for j in range(length):
                if _ascii_lower(buf[j]) != cp[unsafe_offset=j]:
                    is_close = False
                    break
            if is_close and lb == cp[unsafe_offset=length]:
                return True

        # Check `<!--` (4 bytes)
        var is_comment = True
        comptime comment_pat = StaticString("<!--")
        var comment_bytes = comment_pat.as_bytes()
        if length < 4:
            var mp = comment_bytes.unsafe_ptr()
            for j in range(length):
                if buf[j] != mp[unsafe_offset=j]:
                    is_comment = False
                    break
            if is_comment and next_byte == mp[unsafe_offset=length]:
                return True
        return False
    else:
        # `.style`: check `</style` (7 bytes, case-insensitive)
        comptime style_pat = StaticString("</style")
        var style_bytes = style_pat.as_bytes()
        if length >= 7:
            return False
        var sp = style_bytes.unsafe_ptr()
        for j in range(length):
            if _ascii_lower(buf[j]) != sp[unsafe_offset=j]:
                return False
        return lb == sp[unsafe_offset=length]


struct RawTextWriter[tag: ContainerTag, W: Writer, origin: MutOrigin](Writer):
    """Zero-allocation `Writer` for raw-text elements (`<script>`, `<style>`).

    Prevents WHATWG HTML5 closing-tag and comment-state injection across
    arbitrary chunk boundaries without mangling valid JS expressions like
    `a < /re/` or `a </*comment*/ b`:
    - `<script>`: escapes case-insensitive `</script` -> `<\\/script` and
      `<!--` -> `<\\!--`.
    - `<style>`: escapes case-insensitive `</style` -> `\\3c /style`.

    Automatically flushes any trailing buffered prefix on destruction (`__deinit__`).
    """

    var _inner: MutPointer[Self.W, Self.origin]
    var _buf: Array[Byte, 8]
    var _buf_len: Int

    @inline(.always)
    def __init__(out self, inner: MutPointer[Self.W, Self.origin]):
        comptime assert (
            Self.tag.is_raw_text()
        ), "RawTextWriter requires a raw-text tag (.script or .style)"
        self._inner = inner
        self._buf = Array[Byte, 8](fill=Byte(0))
        self._buf_len = 0

    @inline(.always)
    def __init__(out self, ref[Self.origin] inner: Self.W):
        comptime assert (
            Self.tag.is_raw_text()
        ), "RawTextWriter requires a raw-text tag (.script or .style)"
        self._inner = Pointer(to=inner)
        self._buf = Array[Byte, 8](fill=Byte(0))
        self._buf_len = 0

    @inline(.always)
    def __deinit__(deinit self):
        self.flush()

    @inline(.always)
    def _flush_buf_raw(mut self):
        if self._buf_len > 0:
            self._inner[].write_string(
                StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=self._buf.unsafe_ptr(),
                        length=self._buf_len,
                    )
                )
            )
            self._buf_len = 0

    @inline(.always)
    def _emit_matched_pattern(mut self):
        comptime if Self.tag == .script:
            if self._buf_len == 4 and self._buf[1] == Byte(ord("!")):
                self._inner[].write_string(StaticString("<\\!--"))
            else:
                self._inner[].write_string(StaticString("<\\/"))
                self._inner[].write_string(
                    StringSpan(
                        unsafe_from_utf8=Span(
                            unsafe_ptr=self._buf.unsafe_ptr().unsafe_offset(2),
                            length=6,
                        )
                    )
                )
        else:
            self._inner[].write_string(StaticString("\\3c /"))
            self._inner[].write_string(
                StringSpan(
                    unsafe_from_utf8=Span(
                        unsafe_ptr=self._buf.unsafe_ptr().unsafe_offset(2),
                        length=5,
                    )
                )
            )
        self._buf_len = 0

    def write_string(mut self, string: StringSpan):
        var bytes = string.as_bytes()
        var n = len(bytes)
        if n == 0:
            return

        var ptr = bytes.unsafe_ptr()
        var i = 0

        while i < n:
            if self._buf_len == 0:
                var seg_start = i
                while i < n and ptr[unsafe_offset=i] != Byte(ord("<")):
                    i += 1
                if i > seg_start:
                    self._inner[].write_string(
                        StringSpan(
                            unsafe_from_utf8=Span(
                                unsafe_ptr=ptr.unsafe_offset(seg_start),
                                length=i - seg_start,
                            )
                        )
                    )
                if i < n:
                    self._buf[0] = Byte(ord("<"))
                    self._buf_len = 1
                    i += 1
            else:
                var b = ptr[unsafe_offset=i]
                if _is_raw_pattern_prefix[Self.tag](
                    self._buf, self._buf_len, b
                ):
                    self._buf[self._buf_len] = b
                    self._buf_len += 1
                    i += 1
                    comptime if Self.tag == .script:
                        if self._buf_len == 8 or (
                            self._buf_len == 4
                            and self._buf[1] == Byte(ord("!"))
                        ):
                            self._emit_matched_pattern()
                    else:
                        if self._buf_len == 7:
                            self._emit_matched_pattern()
                else:
                    # Because `<` only occurs at index 0 of all target patterns,
                    # no proper suffix of `_buf` can start a new match; flush
                    # `_buf` verbatim and re-process `b` in the next iteration.
                    self._flush_buf_raw()

    def flush(mut self):
        """Emit any trailing buffered prefix before closing the raw-text tag."""
        self._flush_buf_raw()


def comptime_escape_raw_text[tag: ContainerTag](text: StringSpan) -> String:
    """WHATWG-safe raw-text escaping for `<script>`/`<style>` (comptime-safe).
    """
    comptime assert (
        tag.is_raw_text()
    ), "comptime_escape_raw_text requires .script or .style"
    var bytes = text.as_bytes()
    var n = len(bytes)
    var out = String(capacity_bytes=n)
    var ptr = bytes.unsafe_ptr()

    var seg_start = 0
    var i = 0
    while i < n:
        if ptr[unsafe_offset=i] == Byte(ord("<")):
            comptime if tag == .script:
                if i + 8 <= n:
                    comptime pat = StaticString("</script")
                    var pp = pat.as_bytes().unsafe_ptr()
                    var matched = True
                    for k in range(8):
                        if (
                            _ascii_lower(ptr[unsafe_offset=i + k])
                            != pp[unsafe_offset=k]
                        ):
                            matched = False
                            break
                    if matched:
                        if i > seg_start:
                            out += StringSpan(
                                unsafe_from_utf8=Span(
                                    unsafe_ptr=ptr.unsafe_offset(seg_start),
                                    length=i - seg_start,
                                )
                            )
                        out += StaticString("<\\/")
                        out += StringSpan(
                            unsafe_from_utf8=Span(
                                unsafe_ptr=ptr.unsafe_offset(i + 2),
                                length=6,
                            )
                        )
                        i += 8
                        seg_start = i
                        continue
                if (
                    i + 4 <= n
                    and ptr[unsafe_offset=i + 1] == Byte(ord("!"))
                    and ptr[unsafe_offset=i + 2] == Byte(ord("-"))
                    and ptr[unsafe_offset=i + 3] == Byte(ord("-"))
                ):
                    if i > seg_start:
                        out += StringSpan(
                            unsafe_from_utf8=Span(
                                unsafe_ptr=ptr.unsafe_offset(seg_start),
                                length=i - seg_start,
                            )
                        )
                    out += StaticString("<\\!--")
                    i += 4
                    seg_start = i
                    continue
            else:
                if i + 7 <= n:
                    comptime pat = StaticString("</style")
                    var pp = pat.as_bytes().unsafe_ptr()
                    var matched = True
                    for k in range(7):
                        if (
                            _ascii_lower(ptr[unsafe_offset=i + k])
                            != pp[unsafe_offset=k]
                        ):
                            matched = False
                            break
                    if matched:
                        if i > seg_start:
                            out += StringSpan(
                                unsafe_from_utf8=Span(
                                    unsafe_ptr=ptr.unsafe_offset(seg_start),
                                    length=i - seg_start,
                                )
                            )
                        out += StaticString("\\3c /")
                        out += StringSpan(
                            unsafe_from_utf8=Span(
                                unsafe_ptr=ptr.unsafe_offset(i + 2),
                                length=5,
                            )
                        )
                        i += 7
                        seg_start = i
                        continue
        i += 1

    if seg_start < n:
        out += StringSpan(
            unsafe_from_utf8=Span(
                unsafe_ptr=ptr.unsafe_offset(seg_start),
                length=n - seg_start,
            )
        )
    return out^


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
