"""patedit.wrap: soft wrap, a line cut into screen rows at the pane's
width. A row ends after the last blank that fits (a word longer than a
row is cut where the row ends); the rows after the first start at the
line's own indentation (at most half the width).

A line's rows are computed when they are needed (drawn, moved through):
the visible lines and the cursor's neighbours, never the whole file.
"""

from patty.width import graphemes, grapheme_width
# a tab's stops
TAB = 4

def indent_width(s: str, width: int) -> int:
    """Where a line's continuation rows start: its indentation's width
    (tabs to their stops), at most half the row's width.

    s: the line.
    width: the row's width.
    returns: the column.
    """
    var x = 0
    var i = 0
    var n = s.byte_len()
    while i < n:
        var b = s.byte(i)
        if b == 32:
            x += 1
        elif b == 9:
            x = (x / TAB + 1) * TAB
        else:
            break
        i += 1
    if i >= n:
        return 0
    return min(x, width / 2)

def breaks(s: str, width: int) -> list[int]:
    """Where each screen row of a line starts.

    s: the line.
    width: the row's width (the text's columns).
    returns: the byte offsets, the first 0.
    """
    var out: list[int] = [0]
    var n = s.byte_len()
    if width < 2 or n <= width and n == len(s) and s.find("\t") < 0:
        return out
    var ind = indent_width(s, width)
    var avail = width
    var ascii = n == len(s)
    var gs = graphemes(s) if not ascii else []
    var count = n if ascii else len(gs)
    var x = 0
    var used = 0
    var off = 0
    # the last place a row may end: after a blank, and the row's width up
    # to there
    var cut = -1
    var cut_used = 0
    for k in range(count):
        var g = str(s[k]) if ascii else gs[k]
        var gl = g.byte_len()
        var w = 0
        if g == "\t":
            w = (x / TAB + 1) * TAB - x
        else:
            w = grapheme_width(g)
            if w == 0 and gl > 0 and g.byte(0) < 32:
                w = 1
        if used + w > avail and used > 0:
            if cut > out[len(out) - 1] and g != " " and g != "\t":
                out.append(cut)
                used = used - cut_used
            else:
                out.append(off)
                used = 0
            avail = width - ind
            cut = -1
        used += w
        x += w
        off += gl
        if g == " " or g == "\t":
            cut = off
            cut_used = used
    return out

def row_of(bs: list[int], col: int, after: bool = false) -> int:
    """The row a place of the line falls on.

    bs: the line's rows (`breaks`).
    col: the byte offset.
    after: a place at a row's start is shown at the end of the row
    before (the cursor after End).
    returns: the row.
    """
    var k = 0
    while k + 1 < len(bs) and bs[k + 1] <= col:
        k += 1
    if after and k > 0 and bs[k] == col:
        k -= 1
    return k

def row_x(s: str, bs: list[int], k: int, col: int, ind: int) -> int:
    """A place's column on its screen row.

    s: the line.
    bs: its rows.
    k: the row.
    col: the byte offset.
    ind: the continuation rows' indentation.
    returns: the column from the text's left.
    """
    var x = __col_x(s, col)
    if k == 0:
        return x
    return ind + x - __col_x(s, bs[k])

def row_col(s: str, bs: list[int], k: int, vx: int, ind: int) -> (int, bool):
    """The place on a screen row nearest a column.

    s: the line.
    bs: its rows.
    k: the row.
    vx: the column from the text's left.
    ind: the continuation rows' indentation.
    returns: the byte offset, and whether it is the end of a row followed
    by another (the cursor then shows at this row's end).
    """
    var start = bs[k]
    var end = bs[k + 1] if k + 1 < len(bs) else s.byte_len()
    var x0 = __col_x(s, start)
    var want = vx if k == 0 else x0 + max(0, vx - ind)
    var cx = x0
    var off = start
    var r = -1
    for g in graphemes(s.byte_slice(start, end)):
        var w = (cx / TAB + 1) * TAB - cx if g == "\t" else max(1, grapheme_width(g))
        if cx + w > want:
            r = off + g.byte_len() if want - cx > w / 2 and w > 1 else off
            break
        cx += w
        off += g.byte_len()
    if r < 0:
        r = off
    return (r, k + 1 < len(bs) and r == end)

def __col_x(s: str, col: int) -> int:
    """A byte offset's display column from the line's start.

    s: the line.
    col: the offset.
    returns: the column.
    """
    var n = s.byte_len()
    if n == len(s) and s.find("\t") < 0:
        return min(col, n)
    var x = 0
    var off = 0
    for g in graphemes(s):
        if off >= col:
            break
        if g == "\t":
            x = (x / TAB + 1) * TAB
        else:
            x += grapheme_width(g)
        off += g.byte_len()
    return x
