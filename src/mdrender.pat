"""patedit.mdrender: Markdown rendered to styled rows for the preview tab.

Blocks: ATX and setext headings, paragraphs (reflowed to the width),
fenced code (highlighted in the languages patedit knows), bullet,
numbered and task lists with hanging indents (nested by indentation),
block quotes with a bar, tables with box-drawing borders (columns shrunk
and cells wrapped when the width is short), horizontal rules. Inline:
emphasis, strong, strikethrough, code spans, links (with their URL, for
OSC 8), autolinks and bare URLs, images as `[image: alt]`, backslash
escapes. HTML is shown as text.
"""

from patty.style import Style, BOLD, ITALIC, UNDERLINE, STRIKE
from patty.width import graphemes, grapheme_width, text_width
from theme import Theme
from highlight import Lexer, lexer_for, parse_spans
from treesit import hl_parse, hl_lines, hl_drop

@clone
class Seg:
    """A run of text in one style.

    text: the text.
    style: its style.
    link: the URL it links to ("" for none).
    """
    text: str
    style: Style
    link: str = ""

@clone
class MdRow:
    """A screen row of the rendered document.

    segs: its runs, left to right.
    bg: a background filling the row from `bg_x` on (-1: none).
    bg_x: where that background starts.
    """
    segs: list[Seg]
    bg: int = -1
    bg_x: int = 0

    def width(self) -> int:
        """The row's width.

        returns: the columns its runs take.
        """
        var w = 0
        for s in self.segs:
            w += text_width(s.text)
        return w

private BULLETS = ["•", "◦", "▪"]
# the native parses of code blocks use document ids from here on
private CODE_ID = 2000000000

def __prefixed(rows: list[MdRow], first: Seg, rest: Seg) -> list[MdRow]:
    """Rows with a prefix: one on the first row, another on the others
    (a list marker and its hanging indent, a quote's bar).

    rows: the rows.
    first: the first row's prefix.
    rest: the other rows'.
    returns: the new rows.
    """
    var out: list[MdRow] = []
    for k in range(len(rows)):
        var p = first.clone() if k == 0 else rest.clone()
        var segs: list[Seg] = [p.clone()]
        for s in rows[k].segs:
            segs.append(s.clone())
        out.append(MdRow(segs, rows[k].bg, rows[k].bg_x + text_width(p.text)))
    return out

def __spaces(n: int) -> str:
    """A run of spaces.

    n: how many.
    returns: the spaces.
    """
    return " " * max(0, n)

def __indent(s: str) -> int:
    """A line's indentation (a tab counts 4).

    s: the line.
    returns: the columns.
    """
    var n = 0
    for i in range(s.byte_len()):
        var b = s.byte(i)
        if b == 32:
            n += 1
        elif b == 9:
            n += 4
        else:
            return n
    return n

def __dedent(s: str, n: int) -> str:
    """A line without up to n columns of indentation.

    s: the line.
    n: the columns.
    returns: the line.
    """
    var i = 0
    var c = 0
    while i < s.byte_len() and c < n:
        var b = s.byte(i)
        if b == 32:
            c += 1
        elif b == 9:
            c += 4
        else:
            break
        i += 1
    return s.byte_slice(i, s.byte_len())

def __is_fence(s: str) -> bool:
    """Whether a line opens or closes a fenced code block.

    s: the line.
    returns: true for ``` or ~~~ (up to 3 spaces before).
    """
    var t = s.trim_start()
    return __indent(s) < 4 and (t.starts_with("```") or t.starts_with("~~~"))

def __heading_level(s: str) -> int:
    """An ATX heading's level.

    s: the line.
    returns: 1 to 6, 0 when the line is not a heading.
    """
    if __indent(s) >= 4:
        return 0
    var t = s.trim_start()
    var n = 0
    while n < t.byte_len() and t.byte(n) == 35:
        n += 1
    if n < 1 or n > 6:
        return 0
    if n == t.byte_len() or t.byte(n) == 32 or t.byte(n) == 9:
        return n
    return 0

def __is_rule(s: str) -> bool:
    """Whether a line is a horizontal rule (three or more -, * or _).

    s: the line.
    returns: true for a rule.
    """
    var t = s.trim()
    if t.byte_len() < 3 or __indent(s) >= 4:
        return false
    var c = t.byte(0)
    if c != 45 and c != 42 and c != 95:
        return false
    var n = 0
    for i in range(t.byte_len()):
        var b = t.byte(i)
        if b == c:
            n += 1
        elif b != 32:
            return false
    return n >= 3

def __list_marker(s: str) -> (int, str, int):
    """A list item's marker.

    s: the line.
    returns: its indentation, the marker ("-", "*", "+" or "12." / "12)";
    "" when the line is not an item), and the column its text starts at.
    """
    var ind = __indent(s)
    var t = s.trim_start()
    var n = t.byte_len()
    if (
        n >= 2
        and (t.byte(0) == 45 or t.byte(0) == 42 or t.byte(0) == 43)
        and (t.byte(1) == 32 or t.byte(1) == 9)
    ):
        return (ind, t.byte_slice(0, 1), ind + 2)
    if n >= 1 and (t.byte(0) == 45 or t.byte(0) == 42 or t.byte(0) == 43) and n == 1:
        return (ind, t.byte_slice(0, 1), ind + 2)
    var i = 0
    while i < n and i < 9 and t.byte(i) >= 48 and t.byte(i) <= 57:
        i += 1
    if i > 0 and i + 1 < n and (t.byte(i) == 46 or t.byte(i) == 41) and t.byte(i + 1) == 32:
        return (ind, t.byte_slice(0, i + 1), ind + i + 2)
    return (ind, "", 0)

def __is_table_sep(s: str) -> bool:
    """Whether a line is a table's delimiter row (`|---|:--:|`).

    s: the line.
    returns: true for one.
    """
    var t = s.trim()
    if not t.contains("-"):
        return false
    var has_bar = t.contains("|")
    for i in range(t.byte_len()):
        var b = t.byte(i)
        if b != 45 and b != 58 and b != 124 and b != 32:
            return false
    return has_bar or t.starts_with(":") or t.contains(" ")

def __cells(s: str) -> list[str]:
    """A table row's cells (`\\|` is a bar in a cell).

    s: the row.
    returns: the cells, trimmed.
    """
    var t = s.trim()
    if t.starts_with("|"):
        t = t.byte_slice(1, t.byte_len())
    if t.ends_with("|") and not t.ends_with("\\|"):
        t = t.byte_slice(0, t.byte_len() - 1)
    var out: list[str] = []
    var cur: list[str] = []
    var i = 0
    var n = t.byte_len()
    var start = 0
    var in_code = false
    while i < n:
        var b = t.byte(i)
        if b == 92 and i + 1 < n and t.byte(i + 1) == 124:
            cur.append(t.byte_slice(start, i))
            cur.append("|")
            i += 2
            start = i
            continue
        if b == 96:
            in_code = not in_code
        if b == 124 and not in_code:
            cur.append(t.byte_slice(start, i))
            out.append("".join(cur).trim())
            cur = []
            start = i + 1
        i += 1
    cur.append(t.byte_slice(start, n))
    out.append("".join(cur).trim())
    return out

def __starts_block(s: str) -> bool:
    """Whether a line starts a block that ends a paragraph.

    s: the line.
    returns: true for a heading, a fence, a rule, a quote or a list item.
    """
    return (
        __heading_level(s) > 0
        or __is_fence(s)
        or __is_rule(s)
        or s.trim_start().starts_with(">")
        or __list_marker(s)[1] != ""
    )

# ---- inline ---------------------------------------------------------------

def __is_alnum(b: uint8) -> bool:
    """Whether a byte is a letter or a digit (any byte of a non-ASCII
    character counts).

    b: the byte.
    returns: true for one.
    """
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b >= 128

def __url_end(s: str, i: int) -> int:
    """Where a bare URL starting at a place ends (trailing punctuation
    left out).

    s: the text.
    i: the URL's start.
    returns: the end.
    """
    var j = i
    var n = s.byte_len()
    while j < n and s.byte(j) != 32 and s.byte(j) != 9 and s.byte(j) != 60 and s.byte(j) != 62:
        j += 1
    while j > i:
        var b = s.byte(j - 1)
        if (
            b == 46
            or b == 44
            or b == 59
            or b == 58
            or b == 41
            or b == 33
            or b == 63
            or b == 39
            or b == 34
        ):
            j -= 1
        else:
            break
    return j

def inline(s: str, base: Style, th: Theme) -> list[Seg]:
    """A paragraph's text as styled runs.

    s: the text (its lines joined).
    base: the style of plain text (a heading's, a table header's).
    th: the theme.
    returns: the runs.
    """
    var out: list[Seg] = []
    var buf: list[str] = []
    var bold = false
    var italic = false
    var strike = false
    var n = s.byte_len()
    var i = 0
    var start = 0
    while i < n:
        var b = s.byte(i)
        var special = (
            b == 92
            or b == 96
            or b == 42
            or b == 95
            or b == 126
            or b == 91
            or b == 33
            or b == 60
            or b == 104
        )
        if not special:
            i += 1
            continue
        # the plain text before
        buf.append(s.byte_slice(start, i))
        var st = __style(base, bold, italic, strike)
        if (
            b == 92
            and i + 1 < n
            and s.byte(i + 1) < 128
            and not __is_alnum(s.byte(i + 1))
            and s.byte(i + 1) != 32
        ):
            # an escaped character
            buf.append(s.byte_slice(i + 1, i + 2))
            i += 2
            start = i
            continue
        if b == 96:
            var k = i
            while k < n and s.byte(k) == 96:
                k += 1
            var tick = s.byte_slice(i, k)
            var e = s.find_from(tick, k)
            if e > 0:
                __flush(out, buf, st)
                var code = s.byte_slice(k, e).trim()
                out.append(Seg(code, Style(th.syntax[1], th.line, 0)))
                i = e + tick.byte_len()
                start = i
                continue
            buf.append(tick)
            i = k
            start = i
            continue
        if b == 42 or b == 95 or b == 126:
            var k = i
            while k < n and s.byte(k) == b:
                k += 1
            var run = s.byte_slice(i, k)
            var cnt = k - i
            var prev_alnum = i > 0 and __is_alnum(s.byte(i - 1))
            var next_alnum = k < n and __is_alnum(s.byte(k))
            var next_space = k >= n or s.byte(k) == 32
            var prev_space = i == 0 or s.byte(i - 1) == 32
            if b == 95 and prev_alnum and next_alnum:
                buf.append(run)
                i = k
                start = i
                continue
            if b == 126:
                if cnt == 2 and (strike or (not next_space and s.find_from("~~", k) > 0)):
                    __flush(out, buf, st)
                    strike = not strike
                else:
                    buf.append(run)
                i = k
                start = i
                continue
            # emphasis: opens before text with a closing run further on,
            # closes when open
            var want_bold = cnt >= 2
            var want_italic = cnt == 1 or cnt >= 3
            var closes = (want_bold and bold) or (want_italic and italic)
            var opens = not next_space and s.find_from(run, k) > 0
            if closes and not prev_space:
                __flush(out, buf, st)
                if want_bold:
                    bold = false
                if want_italic:
                    italic = false
            elif opens:
                __flush(out, buf, st)
                if want_bold:
                    bold = true
                if want_italic:
                    italic = true
            else:
                buf.append(run)
            i = k
            start = i
            continue
        if b == 33 and i + 1 < n and s.byte(i + 1) == 91:
            # an image: its alt text
            var cb = s.find_from("](", i + 2)
            var ce = s.find_from(")", cb + 2) if cb > 0 else -1
            if cb > 0 and ce > 0:
                __flush(out, buf, st)
                out.append(
                    Seg("[image: " + s.byte_slice(i + 2, cb) + "]", Style(th.muted, -1, ITALIC)),
                )
                i = ce + 1
                start = i
                continue
            buf.append("!")
            i += 1
            start = i
            continue
        if b == 91:
            # a link: [text](url), [text][ref], [text]
            var cb = s.find_from("]", i + 1)
            if cb > 0 and cb + 1 < n and s.byte(cb + 1) == 40:
                var ce = s.find_from(")", cb + 2)
                if ce > 0:
                    __flush(out, buf, st)
                    var url = s.byte_slice(cb + 2, ce).trim()
                    var sp = url.find(" ")
                    if sp > 0:
                        url = url.byte_slice(0, sp)
                    for sg in inline(
                        s.byte_slice(i + 1, cb),
                        Style(th.accent, -1, UNDERLINE | st.attrs),
                        th,
                    ):
                        var x = sg.clone()
                        x.link = url
                        out.append(x)
                    i = ce + 1
                    start = i
                    continue
            buf.append("[")
            i += 1
            start = i
            continue
        if b == 60:
            # an autolink <https://...>
            var ce = s.find_from(">", i + 1)
            var inner = s.byte_slice(i + 1, ce) if ce > 0 else ""
            if (
                ce > 0
                and (inner.starts_with("http://") or inner.starts_with("https://") or inner.starts_with("mailto:"))
            ):
                __flush(out, buf, st)
                out.append(Seg(inner, Style(th.accent, -1, UNDERLINE), inner))
                i = ce + 1
                start = i
                continue
            buf.append("<")
            i += 1
            start = i
            continue
        if (
            b == 104
            and (i == 0 or s.byte(i - 1) == 32 or s.byte(i - 1) == 40)
            and (s.find_from("https://", i) == i or s.find_from("http://", i) == i)
        ):
            var e = __url_end(s, i)
            __flush(out, buf, st)
            var url = s.byte_slice(i, e)
            out.append(Seg(url, Style(th.accent, -1, UNDERLINE), url))
            i = e
            start = i
            continue
        buf.append(s.byte_slice(i, i + 1))
        i += 1
        start = i
    buf.append(s.byte_slice(start, n))
    __flush(out, buf, __style(base, bold, italic, strike))
    return out

def __style(base: Style, bold: bool, italic: bool, strike: bool) -> Style:
    """Plain text's style with the emphasis in force.

    base: the plain style.
    bold: strong.
    italic: emphasis.
    strike: strikethrough.
    returns: the style.
    """
    var a = base.attrs
    if bold:
        a = a | BOLD
    if italic:
        a = a | ITALIC
    if strike:
        a = a | STRIKE
    return Style(base.fg, base.bg, a)

def __flush(out: var list[Seg], buf: var list[str], st: Style):
    """Add the text gathered as a run.

    out: the runs.
    buf: the text gathered (emptied).
    st: its style.
    """
    var t = "".join(buf)
    buf.clear()
    if t != "":
        out.append(Seg(t, st))

def wrap(segs: list[Seg], width: int) -> list[MdRow]:
    """Runs reflowed into rows of a width: words kept whole (a longer one
    cut), blanks between words collapsed to one.

    segs: the runs.
    width: the rows' width.
    returns: the rows (one at least).
    """
    var w = max(1, width)
    var rows: list[MdRow] = []
    var cur: list[Seg] = []
    var x = 0
    var space = false
    var space_st = Style()
    for sg in segs:
        var parts = sg.text.replace("\t", " ").split(" ")
        for pi in range(len(parts)):
            if pi > 0:
                space = true
                space_st = sg.style
            var word = parts[pi]
            if word == "":
                continue
            var ww = text_width(word)
            if x > 0 and space and x + 1 + ww > w:
                rows.append(MdRow(cur))
                cur = []
                x = 0
                space = false
            if x > 0 and space:
                cur.append(
                    Seg(
                        " ",
                        Style(-1, space_st.bg if sg.link == "" else -1, space_st.attrs & STRIKE),
                        sg.link if sg.link != "" else "",
                    ),
                )
                x += 1
            space = false
            if x + ww <= w:
                cur.append(Seg(word, sg.style, sg.link))
                x += ww
                continue
            # a word longer than the row: cut it
            var piece: list[str] = []
            for g in graphemes(word):
                var gw = grapheme_width(g)
                if x + gw > w and (x > 0 or len(piece) > 0):
                    if len(piece) > 0:
                        cur.append(Seg("".join(piece), sg.style, sg.link))
                    rows.append(MdRow(cur))
                    cur = []
                    x = 0
                    piece = []
                piece.append(g)
                x += gw
            if len(piece) > 0:
                cur.append(Seg("".join(piece), sg.style, sg.link))
    if len(cur) > 0 or len(rows) == 0:
        rows.append(MdRow(cur))
    return rows

# ---- code -----------------------------------------------------------------

def __code_rows(code: list[str], lang: str, width: int, th: Theme) -> list[MdRow]:
    """A fenced block's rows: highlighted in its language when patedit
    knows it, on a shaded background, long lines cut.

    code: the block's lines.
    lang: the fence's language.
    width: the width.
    th: the theme.
    returns: the rows.
    """
    var l = lang.lower()
    var native = ""
    var lexed = ""
    match l:
        case "rust":
            native = "rust"
        case "rs":
            native = "rust"
        case "python":
            native = "python"
        case "py":
            native = "python"
        case "toml":
            native = "toml"
        case "yaml":
            native = "yaml"
        case "yml":
            native = "yaml"
        case "markdown":
            native = "markdown"
        case "md":
            native = "markdown"
        case "pat":
            lexed = "pat"
        case "csv":
            lexed = "csv"
        case "tsv":
            lexed = "tsv"
        case "diff":
            lexed = "diff"
        case "patch":
            lexed = "diff"
        case _:
            pass
    var spans: list[list[(int, int, int)]] = []
    if native != "" and len(code) > 0:
        if hl_parse(CODE_ID, native, "\n".join(code) + "\n"):
            for ln in hl_lines(CODE_ID, 0, len(code)):
                spans.append(parse_spans(ln))
        hl_drop(CODE_ID)
    elif lexed != "":
        var lx = lexer_for(lexed)
        var state = 0
        for ln in code:
            var r = lx.lex(ln, state)
            spans.append(r[0].clone())
            state = r[1]
    var rows: list[MdRow] = []
    var cw = max(1, width - 2)
    var plain = Style(th.fg, th.line, 0)
    for k in range(len(code)):
        var ln = code[k].replace("\t", "    ")
        var sp = spans[k] if k < len(spans) else []
        # the line's runs by span
        var segs: list[Seg] = [Seg(" ", plain)]
        var x = 0
        var off = 0
        var si = 0
        for g in graphemes(ln):
            var gw = max(1, grapheme_width(g))
            if x + gw > cw:
                rows.append(MdRow(segs, th.line, 0))
                segs = [Seg("  ", plain)]
                x = 1
            while si < len(sp) and sp[si][1] <= off:
                si += 1
            var st = plain
            if si < len(sp) and sp[si][0] <= off:
                var cs = th.class_style(sp[si][2])
                st = Style(cs.fg if cs.fg >= 0 else th.fg, th.line, cs.attrs)
            var last = len(segs) - 1
            if segs[last].style.fg == st.fg and segs[last].style.attrs == st.attrs:
                segs[last].text = segs[last].text + g
            else:
                segs.append(Seg(g, st))
            x += gw
            off += g.byte_len()
        rows.append(MdRow(segs, th.line, 0))
    if len(rows) == 0:
        rows.append(MdRow([Seg(" ", plain)], th.line, 0))
    return rows

# ---- tables ---------------------------------------------------------------

def __plain(segs: list[Seg]) -> int:
    """The width runs take on one row.

    segs: the runs.
    returns: the columns.
    """
    var w = 0
    for s in segs:
        w += text_width(s.text)
    return w

def __table_rows(lines: list[str], width: int, th: Theme) -> list[MdRow]:
    """A table with box-drawing borders: the header bold, the columns
    aligned as the delimiter row says, narrowed (their cells wrapped) when
    the width is short.

    lines: the table's lines (header, delimiter, rows).
    width: the width.
    th: the theme.
    returns: the rows.
    """
    var head = __cells(lines[0])
    var aligns: list[str] = []
    for c in __cells(lines[1]):
        var a = "left"
        if c.starts_with(":") and c.ends_with(":"):
            a = "center"
        elif c.ends_with(":"):
            a = "right"
        aligns.append(a)
    var body: list[list[str]] = [head]
    for k in range(2, len(lines)):
        body.append(__cells(lines[k]))
    return __grid(body, aligns, width, th, true, 0)

def __grid(
    body: list[list[str]],
    aligns: list[str],
    width: int,
    th: Theme,
    markdown: bool,
    max_col: int,
) -> list[MdRow]:
    """A table with box-drawing borders: the first row the header (bold),
    each column aligned as `aligns` says ("left", "right", "center"),
    narrowed (its cells wrapped) when the width is short.

    body: the rows' cells, the header first (a short row is padded).
    aligns: the columns' alignments.
    width: the width.
    th: the theme.
    markdown: the cells are Markdown (inline styles), else plain text.
    max_col: 0, the columns narrowed to fit the width; else each column at
        most this wide (its longer cells wrapped) and the table as wide as
        its columns (the preview scrolls it sideways).
    returns: the rows.
    """
    var ncol = 0
    for r in body:
        ncol = max(ncol, len(r))
    var cells: list[list[list[Seg]]] = []
    var natural: list[int] = []
    for c in range(ncol):
        natural.append(1)
    for r in range(len(body)):
        var row: list[list[Seg]] = []
        for c in range(ncol):
            var txt = body[r][c] if c < len(body[r]) else ""
            var base = Style(-1, -1, BOLD) if r == 0 else Style()
            var segs = inline(txt, base, th) if markdown else [Seg(txt, base)]
            if markdown:
                natural[c] = max(natural[c], __plain(segs))
            else:
                for part in txt.split("\n"):
                    natural[c] = max(natural[c], text_width(part))
            row.append(segs)
        cells.append(row)
    # the columns' widths: as wide as their text, the widest shrunk first
    # when the borders and paddings leave too little
    var avail = max(ncol, width - 3 * ncol - 1)
    var ws = natural.clone()
    var total = 0
    for c in range(ncol):
        if max_col > 0:
            ws[c] = min(ws[c], max_col)
        total += ws[c]
    while max_col == 0 and total > avail:
        var wi = 0
        for c in range(ncol):
            if ws[c] > ws[wi]:
                wi = c
        if ws[wi] <= 3:
            break
        ws[wi] -= 1
        total -= 1
    var bst = Style(th.muted, -1, 0)
    var out: list[MdRow] = []
    out.append(MdRow([Seg(__border("┌", "┬", "┐", ws), bst)]))
    for r in range(len(cells)):
        var wrapped: list[list[MdRow]] = []
        var h = 1
        for c in range(ncol):
            var rs = __cell_rows(cells[r][c], ws[c], markdown)
            h = max(h, len(rs))
            wrapped.append(rs)
        for y in range(h):
            var segs: list[Seg] = [Seg("│", bst)]
            for c in range(ncol):
                var rs = wrapped[c]
                var line = rs[y].segs.clone() if y < len(rs) else []
                var lw = __plain(line)
                var pad = ws[c] - lw
                var left = 0
                var al = aligns[c] if c < len(aligns) else "left"
                if al == "right":
                    left = pad
                elif al == "center":
                    left = pad / 2
                segs.append(Seg(" " + __spaces(left), Style()))
                for sg in line:
                    segs.append(sg.clone())
                segs.append(Seg(__spaces(pad - left) + " ", Style()))
                segs.append(Seg("│", bst))
            out.append(MdRow(segs))
        if r == 0:
            out.append(MdRow([Seg(__border("├", "┼", "┤", ws), bst)]))
    out.append(MdRow([Seg(__border("└", "┴", "┘", ws), bst)]))
    return out

def __cell_rows(segs: list[Seg], width: int, markdown: bool) -> list[MdRow]:
    """A cell's rows at its column's width: a plain cell (one segment)
    breaks at its line breaks too (a quoted CSV field over lines).

    segs: the cell's segments.
    width: the column's width.
    markdown: the cell is Markdown (its breaks are already spaces).
    returns: the rows.
    """
    if markdown or len(segs) != 1 or not segs[0].text.contains("\n"):
        return wrap(segs, width)
    var out: list[MdRow] = []
    for part in segs[0].text.split("\n"):
        for r in wrap([Seg(part, segs[0].style.clone())], width):
            out.append(r.clone())
    return out

def __border(left: str, mid: str, right: str, ws: list[int]) -> str:
    """A table's border line.

    left: its left corner.
    mid: the joints between columns.
    right: its right corner.
    ws: the columns' widths.
    returns: the line.
    """
    var parts: list[str] = [left]
    for c in range(len(ws)):
        if c > 0:
            parts.append(mid)
        parts.append("─" * (ws[c] + 2))
    parts.append(right)
    return "".join(parts)

# ---- delimited data (CSV, TSV) ----------------------------------------------

# the data rows a CSV or TSV preview shows (the rest counted below them)
TABLE_ROWS = 1000
# a CSV or TSV column's widest (a longer cell wraps); a table wider than
# the pane scrolls sideways
TABLE_COLUMN = 40

def __quote_open(text: str, sep: char) -> bool:
    """Whether a record's text ends inside a quoted field (its next line
    belongs to it): a field that starts with `"` runs to the quote that
    is not doubled (std.csv's rule).

    text: the record so far.
    sep: the separator.
    returns: whether a quote is left open.
    """
    var s = int(sep)
    var start = true
    var quoted = false
    var i = 0
    var n = text.byte_len()
    while i < n:
        var c = int(text.byte(i))
        if quoted:
            if c == 34:
                if i + 1 < n and int(text.byte(i + 1)) == 34:
                    i += 1
                else:
                    quoted = false
        elif start and c == 34:
            quoted = true
            start = false
        elif c == s:
            start = true
        else:
            start = false
        i += 1
    return quoted

def records(text: str, sep: char, limit: int) -> (list[list[str]], int):
    """The records of delimited text as `read_csv` reads them (a quoted
    field may span lines, blank lines are skipped), at most `limit`.

    text: the text.
    sep: the separator (',' or '\t').
    limit: how many records to split at most.
    returns: the records' fields, and how many records there are in all.
    """
    var out: list[list[str]] = []
    var count = 0
    var rec = ""
    var open = false
    for line in text.split("\n"):
        var l = line
        if l.ends_with("\r"):
            l = l.byte_slice(0, l.byte_len() - 1)
        if open:
            rec = rec + "\n" + l
        elif l == "":
            continue
        else:
            rec = l
        open = __quote_open(rec, sep)
        if not open:
            count += 1
            if len(out) < limit:
                out.append(csv_split(rec, sep))
    if open:
        count += 1
        if len(out) < limit:
            out.append(csv_split(rec, sep))
    return (out, count)

def __is_number(s: str) -> bool:
    """Whether a cell reads as a number (an int or a float).

    s: the cell.
    returns: whether it is one.
    """
    return s.trim() != "" and s.parse_float().is_some()

def render_table(text: str, sep: char, width: int, th: Theme) -> list[MdRow]:
    """A CSV or TSV text as a table for the preview: the first record the
    header, a column of numbers aligned right, each column as wide as its
    cells up to TABLE_COLUMN (the table may be wider than `width`: the
    preview scrolls it sideways), the first TABLE_ROWS data rows (the
    others counted under the table).

    text: the file's text.
    sep: the separator (',' or '\t').
    width: the width.
    th: the theme.
    returns: the rows.
    """
    var got = records(text, sep, TABLE_ROWS + 1)
    var body = got[0]
    if len(body) == 0:
        return [MdRow([Seg("(no records)", Style(th.muted, -1, 0))])]
    var ncol = 0
    for r in body:
        ncol = max(ncol, len(r))
    var aligns: list[str] = []
    for c in range(ncol):
        var numeric = len(body) > 1
        for r in range(1, len(body)):
            if c < len(body[r]) and body[r][c].trim() != "" and not __is_number(body[r][c]):
                numeric = false
                break
        aligns.append("right" if numeric else "left")
    var out = __grid(body, aligns, width, th, false, TABLE_COLUMN)
    var more = got[1] - len(body)
    if more > 0:
        out.append(
            MdRow(
                [
                    Seg(
                        f"… {more} more rows (the preview shows the first {TABLE_ROWS})",
                        Style(th.muted, -1, 0),
                    ),
                ],
            ),
        )
    return out

# ---- blocks ---------------------------------------------------------------

def render(text: str, width: int, th: Theme) -> list[MdRow]:
    """A Markdown text's rows at a width.

    text: the text.
    width: the width (the pane's).
    th: the theme.
    returns: the rows.
    """
    var lines = text.replace("\r\n", "\n").split("\n")
    return __blocks(lines, max(10, width), th, 0)

def __rule_after(s: str) -> bool:
    """Whether a block is a heading or a rule (a blank row comes before
    one).

    s: its first line.
    returns: true for one.
    """
    return __heading_level(s) > 0 or __is_rule(s)

def __blocks(lines: list[str], width: int, th: Theme, depth: int) -> list[MdRow]:
    """The rows of a run of blocks, a blank row between blocks.

    lines: the blocks' lines.
    width: the width.
    th: the theme.
    depth: the lists' nesting (the bullets change with it).
    returns: the rows.
    """
    var out: list[MdRow] = []
    var i = 0
    var n = len(lines)
    var first = true
    var blank = false
    while i < n:
        var s = lines[i]
        if s.trim() == "":
            blank = true
            i += 1
            continue
        var block: list[MdRow] = []
        var tight = false
        if __is_fence(s):
            var t = s.trim_start()
            var ch = t.byte_slice(0, 1)
            var k = 0
            while k < t.byte_len() and t.byte_slice(k, k + 1) == ch:
                k += 1
            var fence = t.byte_slice(0, k)
            var info = t.byte_slice(k, t.byte_len()).trim().split(" ")[0]
            var code: list[str] = []
            i += 1
            while i < n and not lines[i].trim_start().starts_with(fence):
                code.append(lines[i])
                i += 1
            i += 1
            block = __code_rows(code, info, width, th)
        elif __heading_level(s) > 0:
            var lv = __heading_level(s)
            var t = s.trim_start().byte_slice(lv, s.trim_start().byte_len()).trim()
            while t.ends_with("#"):
                t = t.byte_slice(0, t.byte_len() - 1).trim_end()
            block = __heading(t, lv, width, th)
            i += 1
        elif __is_rule(s):
            block = [MdRow([Seg("─" * width, Style(th.muted, -1, 0))])]
            i += 1
        elif s.trim_start().starts_with(">"):
            var inner: list[str] = []
            while i < n and lines[i].trim_start().starts_with(">"):
                var q = lines[i].trim_start().byte_slice(1, lines[i].trim_start().byte_len())
                if q.starts_with(" "):
                    q = q.byte_slice(1, q.byte_len())
                inner.append(q)
                i += 1
            var bar = Seg("▎ ", Style(th.muted, -1, 0))
            var rows = __blocks(inner, width - 2, th, depth)
            for ri in range(len(rows)):
                for k in range(len(rows[ri].segs)):
                    var sst = rows[ri].segs[k].style
                    if sst.fg < 0:
                        rows[ri].segs[k].style = Style(th.muted, sst.bg, sst.attrs | ITALIC)
            block = __prefixed(rows, bar, bar)
        elif __list_marker(s)[1] != "":
            var lr = __list(lines, i, width, th, depth)
            block = lr[0].clone()
            i = lr[1]
        elif i + 1 < n and s.contains("|") and __is_table_sep(lines[i + 1]):
            var tl: list[str] = [s, lines[i + 1]]
            i += 2
            while i < n and lines[i].trim() != "" and lines[i].contains("|"):
                tl.append(lines[i])
                i += 1
            block = __table_rows(tl, width, th)
        else:
            # a paragraph (or a setext heading)
            var para: list[str] = [s.trim()]
            i += 1
            var level = 0
            while i < n and lines[i].trim() != "":
                var t = lines[i].trim()
                if (
                    t.byte_len() > 0
                    and (t.replace("=", "") == "" or (t.replace("-", "") == "" and t.byte_len() >= 2))
                ):
                    level = 1 if t.starts_with("=") else 2
                    i += 1
                    break
                if (
                    __starts_block(lines[i])
                    or (i + 1 < n and lines[i].contains("|") and __is_table_sep(lines[i + 1]))
                ):
                    break
                para.append(t)
                i += 1
            var joined = " ".join(para)
            if level > 0:
                block = __heading(joined, level, width, th)
            else:
                block = wrap(inline(joined, Style(), th), width)
        # a blank row where the text has a blank line (and around
        # headings and rules)
        if (
            not first
            and (blank or (len(out) > 0 and len(block) > 0 and (__heading_level(s) > 0 or __is_rule(s))))
        ):
            out.append(MdRow([]))
        first = false
        blank = false
        for r in move block:
            out.append(move r)
    return out

def __heading(t: str, level: int, width: int, th: Theme) -> list[MdRow]:
    """A heading's rows: bold in the theme's colors, the first two levels
    underlined by a rule.

    t: its text.
    level: its level.
    width: the width.
    th: the theme.
    returns: the rows.
    """
    var fg = th.syntax[5]
    match level:
        case 1:
            fg = th.accent
        case 2:
            fg = th.syntax[4]
        case 3:
            fg = th.syntax[0]
        case _:
            pass
    var rows = wrap(inline(t, Style(fg, -1, BOLD), th), width)
    if level == 1:
        rows.append(MdRow([Seg("═" * width, Style(th.accent, -1, 0))]))
    elif level == 2:
        rows.append(MdRow([Seg("─" * width, Style(th.muted, -1, 0))]))
    return rows

def __list(lines: list[str], at: int, width: int, th: Theme, depth: int) -> (list[MdRow], int):
    """A list's rows: each item's marker (a bullet by nesting depth, its
    number, a task's box), its content indented under its first line's
    text.

    lines: the text's lines.
    at: the first item's line.
    width: the width.
    th: the theme.
    depth: the nesting.
    returns: the rows, and the line after the list.
    """
    var out: list[MdRow] = []
    var i = at
    var n = len(lines)
    var base = __list_marker(lines[at])[0]
    var loose = false
    while i < n:
        var m = __list_marker(lines[i])
        if m[1] == "" or m[0] != base:
            break
        var col = m[2]
        var lt = lines[i].trim_start()
        var content: list[str] = [lt.byte_slice(m[1].byte_len(), lt.byte_len()).trim_start()]
        i += 1
        while i < n:
            var l = lines[i]
            if l.trim() == "":
                # a blank line: the item goes on when what follows is
                # indented under its text
                var j = i + 1
                while j < n and lines[j].trim() == "":
                    j += 1
                if j < n and __indent(lines[j]) >= col:
                    for k in range(i, j):
                        content.append("")
                    i = j
                    loose = true
                    continue
                break
            var lm = __list_marker(l)
            if __indent(l) >= col:
                content.append(__dedent(l, col))
                i += 1
                continue
            if lm[1] != "" or __starts_block(l):
                break
            # a lazy continuation of the item's paragraph
            content.append(l.trim())
            i += 1
        # the marker
        var mark = BULLETS[depth % 3]
        var mst = Style(th.syntax[6], -1, 0)
        if m[1].byte_len() > 1:
            mark = m[1]
            mst = Style(th.syntax[3], -1, 0)
        var c0 = content[0]
        if c0.starts_with("[ ] ") or c0 == "[ ]":
            mark = "☐"
            content[0] = c0.byte_slice(min(4, c0.byte_len()), c0.byte_len())
        elif c0.starts_with("[x] ") or c0.starts_with("[X] "):
            mark = "☑"
            mst = Style(th.green(), -1, 0)
            content[0] = c0.byte_slice(4, c0.byte_len())
        var lead = "  " if depth == 0 else ""
        var pw = text_width(lead + mark) + 1
        var rows = __blocks(content, max(4, width - pw), th, depth + 1)
        if len(rows) == 0:
            rows.append(MdRow([]))
        if loose and len(out) > 0:
            out.append(MdRow([]))
        for r in __prefixed(rows, Seg(lead + mark + " ", mst), Seg(__spaces(pw), Style())):
            out.append(r.clone())
    return (out, i)
