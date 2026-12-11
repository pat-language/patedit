"""patedit.editview: a document drawn in a rectangle: the gutter (change
marks, line numbers), the highlighted text, the selection and the
search matches, the cursor; and where a mouse cell falls in the text."""

from patty.term import Terminal
from patty.style import Style, rgb, BOLD, DIM, ITALIC, GRAY, REVERSE
from patty.layout import Rect
from patty.width import graphemes, grapheme_width
from doc import Doc, Pos, col_to_x, x_to_col
from wrap import TAB, breaks, indent_width, row_of, row_x, row_col
from highlight import Lexer, parse_spans
from theme import Theme
from treesit import hl_lines, hl_parse
from diff import diff_lines, line_marks
from matcher import matcher

private BIG_LEX = 50000

def __digits(n: int) -> int:
    """How many digits a number has.

    n: the number (at least 0).
    returns: the digits.
    """
    var d = 1
    var v = n
    while v >= 10:
        v = v / 10
        d += 1
    return d

def gutter_width(d: Doc) -> int:
    """The gutter's width: a mark, the line numbers, a space.

    d: the document.
    returns: the columns.
    """
    return __digits(d.line_count()) + 2

def rows_down(d: Doc, line: int, sub: int, n: int) -> (int, int):
    """The screen row n rows below another (wrapped lines count their
    rows).

    d: the document.
    line: the line.
    sub: its row.
    n: the rows to go down.
    returns: the line and its row (the last row at most).
    """
    var l = line
    var k = sub
    var left = n
    while left > 0:
        var nr = len(d.rows(l))
        if k + left < nr:
            return (l, k + left)
        if l + 1 >= d.line_count():
            return (l, nr - 1)
        left -= nr - k
        l += 1
        k = 0
    return (l, k)

def rows_up(d: Doc, line: int, sub: int, n: int) -> (int, int):
    """The screen row n rows above another.

    d: the document.
    line: the line.
    sub: its row.
    n: the rows to go up.
    returns: the line and its row (the first row at least).
    """
    var l = line
    var k = sub
    var left = n
    while left > 0:
        if k >= left:
            return (l, k - left)
        if l == 0:
            return (0, 0)
        left -= k + 1
        l -= 1
        k = len(d.rows(l)) - 1
    return (l, k)

def rows_between(d: Doc, line: int, sub: int, line2: int, sub2: int, limit: int) -> int:
    """How many screen rows lie from one row down to another (stopping at a
    limit).

    d: the document.
    line: the first row's line.
    sub: its row.
    line2: the second row's line (at or below the first).
    sub2: its row.
    limit: the count to stop at.
    returns: the rows, at most `limit`.
    """
    var n = 0
    var l = line
    var k = sub
    while n < limit:
        if l == line2:
            return n + sub2 - k
        n += len(d.rows(l)) - k
        l += 1
        k = 0
    return limit

def scroll_into_view(d: var Doc, r: Rect):
    """Scroll so the cursor shows (a few rows of margin), when the last
    command asked for it. Wrapped lines scroll by screen row, without a
    sideways scroll.

    d: the document.
    r: the text's rectangle (the gutter included).
    """
    var tw = max(1, r.w - gutter_width(d))
    d.wrap_w = tw if d.wrap else 0
    if d.wrapping():
        d.scroll_x = 0
        d.scroll_y = max(0, min(d.scroll_y, d.line_count() - 1))
        d.scroll_sub = max(0, min(d.scroll_sub, len(d.rows(d.scroll_y)) - 1))
        if d.reveal:
            var margin = min(3, max(0, (r.h - 1) / 2))
            var cl = d.cur.line
            var ck = d.cursor_row()
            var top = rows_up(d, cl, ck, margin)
            if top[0] < d.scroll_y or (top[0] == d.scroll_y and top[1] < d.scroll_sub):
                d.scroll_y = top[0]
                d.scroll_sub = top[1]
            else:
                var below = r.h - 1 - margin
                var n = rows_between(d, d.scroll_y, d.scroll_sub, cl, ck, below + 1)
                if n > below:
                    var t = rows_up(d, cl, ck, below)
                    d.scroll_y = t[0]
                    d.scroll_sub = t[1]
            d.reveal = false
        return
    d.scroll_sub = 0
    if d.reveal:
        var margin = min(3, max(0, (r.h - 1) / 2))
        if d.cur.line < d.scroll_y + margin:
            d.scroll_y = d.cur.line - margin
        if d.cur.line > d.scroll_y + r.h - 1 - margin:
            d.scroll_y = d.cur.line - r.h + 1 + margin
        var x = d.cursor_x()
        if x < d.scroll_x:
            d.scroll_x = max(0, x - 8)
        if x >= d.scroll_x + tw:
            d.scroll_x = x - tw + 8
        d.reveal = false
    d.scroll_y = max(0, min(d.scroll_y, d.line_count() - 1))
    d.scroll_x = max(0, d.scroll_x)

def scroll_rows(d: var Doc, n: int):
    """Scroll the view by screen rows (the wheel).

    d: the document.
    n: the rows down (negative: up).
    """
    if not d.wrapping():
        d.scroll_y = max(0, min(d.scroll_y + n, d.line_count() - 1))
        return
    var p = rows_down(d, d.scroll_y, d.scroll_sub, n) if n > 0 else rows_up(d, d.scroll_y, d.scroll_sub, -n)
    d.scroll_y = p[0]
    d.scroll_sub = p[1]

def ensure_parsed(d: var Doc, lang: str, now: float) -> bool:
    """Parse the document again with tree-sitter when it changed (at once
    for small files, a quarter second after the last change for larger
    ones).

    d: the document.
    lang: its language.
    now: the time.
    returns: whether a parse is still due (the caller draws again soon).
    """
    if (
        lang != "rust"
        and lang != "python"
        and lang != "markdown"
        and lang != "toml"
        and lang != "yaml"
    ):
        d.hl_native = false
        return false
    if d.hl_version == d.version:
        return false
    var size = d.buf.byte_len()
    if size > 4000000:
        d.hl_native = false
        return false
    if size > 200000 and now - d.hl_time < 0.25 and d.hl_version >= 0:
        return true
    d.hl_native = hl_parse(d.id, lang, d.text())
    d.hl_version = d.version
    d.hl_time = now
    return false

def __lex_state(d: var Doc, lx: Lexer, line: int) -> int:
    """The lexer's state at a line's start (lexing from the last known
    line; in a file of more than BIG_LEX lines, from a little above).

    d: the document.
    lx: the lexer.
    line: the line.
    returns: the state.
    """
    if d.lex_version < 0:
        d.lex_states = [0]
        d.lex_valid = 0
    d.lex_version = d.version
    if len(d.lex_states) == 0:
        d.lex_states = [0]
        d.lex_valid = 0
    var start = d.lex_valid
    if d.line_count() > BIG_LEX and line - start > 2000 and lx.lang != "csv":
        # too far to lex from the top: assume a clean start nearby (a CSV
        # file is lexed from the top, once, as a quoted field can span
        # lines: 0.1 s for 200 000 lines; the states stay cached)
        start = line - 200
        while len(d.lex_states) <= start:
            d.lex_states.append(0)
        d.lex_states[start] = 0
    var i = start
    while i < line:
        var st = lx.lex(d.line(i), d.lex_states[i])[1]
        if i + 1 < len(d.lex_states):
            d.lex_states[i + 1] = st
        else:
            d.lex_states.append(st)
        i += 1
    if line > d.lex_valid:
        d.lex_valid = line
    return d.lex_states[line] if line < len(d.lex_states) else 0

def ensure_marks(d: var Doc, seen: list[str]):
    """Compute the change marks against the text last looked at, when
    the document changed since.

    d: the document.
    seen: the lines as the user last looked at them.
    """
    if d.marks_version == d.version:
        return
    var cur = d.buf.all_lines()
    d.marks = line_marks(diff_lines(seen, cur), len(cur))
    d.marks_version = d.version

def draw_doc(
    t: var Terminal,
    d: var Doc,
    r: Rect,
    focused: bool,
    lx: Lexer,
    use_lexer: bool,
    query: str,
    th: Theme,
):
    """Draw a document: gutter, highlighted text, selection, matches,
    cursor.

    t: the terminal.
    d: the document (its scroll follows the cursor when asked).
    r: the rectangle.
    focused: whether the editor has the focus (the cursor shows).
    lx: its language's lexer.
    use_lexer: highlight with the lexer (when tree-sitter does not).
    query: the search text to mark ("" for none).
    th: the theme.
    """
    if r.w < 4 or r.h < 1:
        return
    scroll_into_view(d, r)
    var gw = gutter_width(d)
    var tw = r.w - gw
    var nd = gw - 2
    var top = d.scroll_y
    var n = d.line_count()
    var bottom = min(n, top + r.h)
    var native: list[str] = []
    if d.hl_native and d.hl_version >= 0:
        native = hl_lines(d.id, top, bottom)
    var lex_state = 0
    if use_lexer and not d.hl_native:
        lex_state = __lex_state(d, lx, top)
    var sr = d.sel_range()
    var has_sel = d.has_sel()
    var sel_bg_c = th.sel
    var match_bg = th.match_bg()
    var line_bg = th.line
    var wrapping = d.wrapping()
    var qm = matcher(query)
    with a = t.at(r):
        var y = 0
        var l = top
        var sub = d.scroll_sub if wrapping else 0
        while y < r.h:
            if l >= n:
                t.put(0, y, "~", Style(th.muted, -1, 0))
                y += 1
                continue
            var s = d.line(l)
            var is_cur = l == d.cur.line
            var bs = d.rows(l) if wrapping else [0]
            var ind = d.indent_of(l) if wrapping else 0
            var nrows = len(bs)
            # the line's first screen row (above the pane when it starts
            # in a line scrolled part way)
            var y0 = y - sub
            sub = 0
            var mk = d.marks[l] if l < len(d.marks) else 0
            var nst = Style(th.fg, -1, 0) if is_cur else Style(th.muted, -1, 0)
            for k in range(nrows):
                var ry = y0 + k
                if ry < 0 or ry >= r.h:
                    continue
                # the gutter: the change mark on every row, the number on
                # the first, a continuation mark on the others
                match mk:
                    case 1:
                        t.put(0, ry, "▎", Style(th.green(), -1, 0))
                    case 2:
                        t.put(0, ry, "▎", Style(th.yellow(), -1, 0))
                    case 3:
                        if k == nrows - 1:
                            t.put(0, ry, "▁", Style(th.red(), -1, 0))
                    case _:
                        pass
                if k == 0:
                    var num = str(l + 1)
                    t.put(1 + nd - len(num), ry, num, nst)
                else:
                    t.put(nd, ry, "↪", Style(th.muted, -1, 0))
                if is_cur and not has_sel:
                    with ln = t.at(Rect(r.x + gw, r.y + ry, tw, 1)):
                        t.fill(Style(-1, line_bg, 0))
            # the spans
            var spans: list[(int, int, int)] = []
            var li = l - top
            if len(native) > 0:
                spans = parse_spans(native[li] if li < len(native) else "")
            elif use_lexer:
                var res = lx.lex(s, lex_state)
                spans = res[0]
                lex_state = res[1]
                if l + 1 < len(d.lex_states):
                    d.lex_states[l + 1] = lex_state
                elif l + 1 == len(d.lex_states):
                    d.lex_states.append(lex_state)
                if l + 1 > d.lex_valid and l + 1 <= len(d.lex_states) - 1:
                    d.lex_valid = l + 1
            # the selection on this line
            var sa = -1
            var sb = -1
            if has_sel and l >= sr[0].line and l <= sr[1].line:
                sa = sr[0].col if l == sr[0].line else 0
                sb = sr[1].col if l == sr[1].line else s.byte_len() + 1
            var ms = qm.spans(s, 1000)
            # a CSV or TSV file's first line: its header, in bold
            var header = l == 0 and use_lexer and (lx.lang == "csv" or lx.lang == "tsv")
            # the clusters, styled, row by row (from the first column shown
            # when the line does not wrap)
            var x = 0
            var off = 0
            var si = 0
            var mi = 0
            var run: list[str] = []
            var run_x = -1
            var run_st = Style()
            var limit = 1000000000 if wrapping else d.scroll_x + tw
            var row = 0
            var ry = y0
            var base = 0
            var rx0 = 0
            var ascii = s.byte_len() == len(s)
            var gs = graphemes(s) if not ascii else []
            var count = s.byte_len() if ascii else len(gs)
            for k in range(count):
                if x >= limit or ry >= r.h:
                    break
                if row + 1 < nrows and off >= bs[row + 1]:
                    # the next screen row
                    if run_x >= 0 and ry >= 0:
                        t.put(gw + run_x, ry, "".join(run), run_st)
                    run = []
                    run_x = -1
                    row += 1
                    ry = y0 + row
                    base = ind
                    rx0 = x
                    if ry >= r.h:
                        break
                var g = str(s[k]) if ascii else gs[k]
                var gl = g.byte_len()
                var w = 0
                var shown = g
                if g == "\t":
                    w = (x / TAB + 1) * TAB - x
                    var sp: list[str] = []
                    for z in range(w):
                        sp.append(" ")
                    shown = "".join(sp)
                else:
                    w = grapheme_width(g)
                    if w == 0 and gl > 0 and g.byte(0) < 32:
                        shown = "�"
                        w = 1
                while si < len(spans) and spans[si][1] <= off:
                    si += 1
                var st = Style()
                if si < len(spans) and spans[si][0] <= off:
                    st = th.class_style(spans[si][2])
                if header:
                    st = st.with_attrs(BOLD)
                while mi < len(ms) and ms[mi][1] <= off:
                    mi += 1
                if mi < len(ms) and ms[mi][0] <= off:
                    st = st.with_bg(match_bg)
                if off >= sa and off < sb:
                    st = st.with_bg(sel_bg_c)
                elif is_cur and not has_sel:
                    st = st.with_bg(line_bg)
                if ry >= 0 and x + w > d.scroll_x:
                    var vx = base + max(x, d.scroll_x) - rx0 - d.scroll_x
                    if (
                        run_x < 0
                        or st.fg != run_st.fg
                        or st.bg != run_st.bg
                        or st.attrs != run_st.attrs
                    ):
                        if run_x >= 0:
                            t.put(gw + run_x, ry, "".join(run), run_st)
                        run = []
                        run_x = vx
                        run_st = st
                    if x < d.scroll_x:
                        # a wide or tab cluster cut by the left edge
                        for z in range(x + w - d.scroll_x):
                            run.append(" ")
                    else:
                        run.append(shown)
                x += w
                off += gl
            if run_x >= 0 and ry >= 0 and ry < r.h:
                t.put(gw + run_x, ry, "".join(run), run_st)
            var endx = base + x - rx0 - d.scroll_x
            if sb > s.byte_len() and ry >= 0 and ry < r.h and endx >= 0 and endx < tw:
                # the line break selected
                t.put(gw + endx, ry, " ", Style(-1, sel_bg_c, 0))
            if focused and is_cur:
                var ck = row_of(bs, d.cur.col, d.after)
                var cx = row_x(s, bs, ck, d.cur.col, ind) - d.scroll_x
                var cy = y0 + ck
                if cx >= 0 and cx < tw and cy >= 0 and cy < r.h:
                    t.set_cursor(gw + cx, cy)
            y = y0 + nrows
            l += 1

def hit(d: Doc, r: Rect, x: int, y: int) -> Pos:
    """The place in the text a screen cell shows (a cell above the text
    gives its start, one below its end).

    d: the document.
    r: the rectangle it is drawn in.
    x: the cell's column.
    y: its row.
    returns: the place.
    """
    var gw = gutter_width(d)
    if not d.wrapping():
        var l = d.scroll_y + (y - r.y)
        if l < 0:
            return Pos(0, 0)
        if l >= d.line_count():
            var last = d.line_count() - 1
            return Pos(last, d.line(last).byte_len())
        return Pos(l, x_to_col(d.line(l), max(0, d.scroll_x + x - r.x - gw)))
    if y < r.y:
        var up = rows_up(d, d.scroll_y, d.scroll_sub, r.y - y)
        return Pos(up[0], d.rows(up[0])[up[1]])
    var p = rows_down(d, d.scroll_y, d.scroll_sub, y - r.y)
    var want = rows_between(d, d.scroll_y, d.scroll_sub, p[0], p[1], y - r.y + 1)
    if want < y - r.y:
        # below the text's end
        var last = d.line_count() - 1
        return Pos(last, d.line(last).byte_len())
    var s = d.line(p[0])
    var bs = d.rows(p[0])
    var c = row_col(s, bs, p[1], max(0, x - r.x - gw), d.indent_of(p[0]))
    return Pos(p[0], c[0])
