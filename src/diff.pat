"""patedit.diff: the differences between two versions of a text, by
lines (Myers' algorithm), as hunks and as a unified diff.

The common start and end are set aside first; past `MAX_D` differing
lines the rest of the middle is one hunk (a file rewritten whole).
"""

MAX_D = 3000

@copy
class Hunk:
    """A run of lines that differ.

    a: its first line in the old text.
    a_len: the old lines it replaces (0: lines added).
    b: its first line in the new text.
    b_len: the new lines (0: lines removed).
    """
    a: int
    a_len: int
    b: int
    b_len: int

def __snake(a: list[str], b: list[str], ao: int, bo: int, x0: int, y0: int, n: int, m: int) -> int:
    """How far two texts agree from a place on.

    a: the old lines.
    b: the new lines.
    ao: the old middle's offset.
    bo: the new middle's offset.
    x0: the old place, in the middle.
    y0: the new place.
    n: the old middle's length.
    m: the new middle's length.
    returns: the old place after the equal lines.
    """
    var x = x0
    var y = y0
    while x < n and y < m and a[ao + x] == b[bo + y]:
        x += 1
        y += 1
    return x

def diff_lines(a: list[str], b: list[str]) -> list[Hunk]:
    """The hunks that turn one list of lines into another.

    a: the old lines.
    b: the new lines.
    returns: the hunks, in order.
    """
    var na = len(a)
    var nb = len(b)
    var pre = 0
    while pre < na and pre < nb and a[pre] == b[pre]:
        pre += 1
    var suf = 0
    while suf < na - pre and suf < nb - pre and a[na - 1 - suf] == b[nb - 1 - suf]:
        suf += 1
    var n = na - pre - suf
    var m = nb - pre - suf
    var out: list[Hunk] = []
    if n == 0 and m == 0:
        return out
    if n == 0 or m == 0:
        out.append(Hunk(pre, n, pre, m))
        return out
    var mx = n + m
    var off = mx + 1
    var v: list[int] = []
    for i in range(2 * mx + 3):
        v.append(0)
    # the frontier before each step, kept for the walk back: v[-d-1..d+1]
    var trace: list[list[int]] = []
    var found = -1
    var d = 0
    while d <= mx and d <= MAX_D:
        var snap: list[int] = []
        for kk in range(-d - 1, d + 2):
            snap.append(v[off + kk])
        trace.append(snap)
        var k = -d
        var done = false
        while k <= d:
            var x = 0
            if k == -d or (k != d and v[off + k - 1] < v[off + k + 1]):
                x = v[off + k + 1]
            else:
                x = v[off + k - 1] + 1
            var y = x - k
            x = __snake(a, b, pre, pre, x, y, n, m)
            v[off + k] = x
            if x >= n and x - k >= m:
                done = true
                break
            k += 2
        if done:
            found = d
            break
        d += 1
    if found < 0:
        out.append(Hunk(pre, n, pre, m))
        return out
    # walk back from the end: each step one line removed or added, after
    # a run of equal lines; the ops collected from the end
    var ops: list[int] = []  # 0 equal, 1 removed, 2 added
    var x = n
    var y = m
    var dd = found
    while dd >= 0:
        var snap = trace[dd]
        var k = x - y
        var prev_k = k - 1
        if k == -dd or (k != dd and snap[k - 1 + dd + 1] < snap[k + 1 + dd + 1]):
            prev_k = k + 1
        var prev_x = snap[prev_k + dd + 1]
        var prev_y = prev_x - prev_k
        while x > prev_x and y > prev_y:
            ops.append(0)
            x -= 1
            y -= 1
        if dd > 0:
            ops.append(2 if x == prev_x else 1)
        x = prev_x
        y = prev_y
        dd -= 1
    # the ops forward, grouped into hunks
    var ia = pre
    var ib = pre
    var i = len(ops) - 1
    while i >= 0:
        if ops[i] == 0:
            ia += 1
            ib += 1
            i -= 1
            continue
        var h = Hunk(ia, 0, ib, 0)
        while i >= 0 and ops[i] != 0:
            if ops[i] == 1:
                h.a_len += 1
                ia += 1
            else:
                h.b_len += 1
                ib += 1
            i -= 1
        out.append(h)
    return out

def unified(a: list[str], b: list[str], hunks: list[Hunk], context: int = 3) -> list[str]:
    """A unified diff's lines (without file headers): `@@` headers, then
    context lines starting with a space, removed ones with `-`, added
    ones with `+`.

    a: the old lines.
    b: the new lines.
    hunks: their hunks.
    context: the equal lines shown around each hunk.
    returns: the lines.
    """
    var out: list[str] = []
    var i = 0
    while i < len(hunks):
        # hunks closer than twice the context share a block
        var j = i
        while j + 1 < len(hunks) and hunks[j + 1].a - (hunks[j].a + hunks[j].a_len) <= 2 * context:
            j += 1
        var a0 = max(0, hunks[i].a - context)
        var b0 = max(0, hunks[i].b - context)
        var a1 = min(len(a), hunks[j].a + hunks[j].a_len + context)
        var b1 = min(len(b), hunks[j].b + hunks[j].b_len + context)
        out.append(f"@@ -{a0 + 1},{a1 - a0} +{b0 + 1},{b1 - b0} @@")
        var pa = a0
        for k in range(i, j + 1):
            var h = hunks[k]
            while pa < h.a:
                out.append(" " + a[pa])
                pa += 1
            for t in range(h.a, h.a + h.a_len):
                out.append("-" + a[t])
            for t in range(h.b, h.b + h.b_len):
                out.append("+" + b[t])
            pa = h.a + h.a_len
        while pa < a1:
            out.append(" " + a[pa])
            pa += 1
        i = j + 1
    return out

def line_marks(hunks: list[Hunk], n: int) -> list[int]:
    """A mark per line of the new text: 0 unchanged, 1 added, 2 changed,
    3 lines removed just above it.

    hunks: the hunks from the old text to the new.
    n: the new text's line count.
    returns: the marks.
    """
    var out: list[int] = []
    for i in range(n):
        out.append(0)
    for h in hunks:
        if h.b_len == 0:
            if h.b < n:
                out[h.b] = 3
            elif n > 0:
                out[n - 1] = 3
            continue
        var kind = 1 if h.a_len == 0 else 2
        for i in range(h.b, min(n, h.b + h.b_len)):
            out[i] = kind
    return out
