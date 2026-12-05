"""Line diffs: hunks, unified text, gutter marks."""

from patedit.diff import diff_lines, unified, line_marks, Hunk

def __apply(a: list[str], b: list[str], hs: list[Hunk]) -> list[str]:
    """Rebuild the new lines from the old ones and the hunks.

    a: the old lines.
    b: the new lines (the hunks' added lines come from here).
    hs: the hunks.
    returns: the rebuilt lines.
    """
    var out: list[str] = []
    var pa = 0
    for h in hs:
        while pa < h.a:
            out.append(a[pa])
            pa += 1
        for i in range(h.b, h.b + h.b_len):
            out.append(b[i])
        pa = h.a + h.a_len
    while pa < len(a):
        out.append(a[pa])
        pa += 1
    return out

def test_hunks():
    """Changes, insertions and removals become the right hunks."""
    var a = ["a", "b", "c", "d", "e", "f"]
    var b = ["a", "B", "c", "d", "x", "y", "e"]
    var hs = diff_lines(a, b)
    assert __apply(a, b, hs) == b
    assert len(hs) == 3
    assert hs[0].a == 1 and hs[0].a_len == 1 and hs[0].b_len == 1
    assert hs[1].a == 4 and hs[1].a_len == 0 and hs[1].b == 4 and hs[1].b_len == 2
    assert hs[2].a == 5 and hs[2].a_len == 1 and hs[2].b_len == 0
    assert len(diff_lines(a, a)) == 0
    var e: list[str] = []
    assert __apply(e, b, diff_lines(e, b)) == b
    var m = line_marks(hs, len(b))
    assert m == [0, 2, 0, 0, 1, 1, 3]

def test_many():
    """A longer pseudo-random edit rebuilds exactly."""
    var a: list[str] = []
    var b: list[str] = []
    for i in range(500):
        a.append(f"l{i % 37}")
        if i % 7 != 3:
            b.append(f"l{i % 37}")
        if i % 11 == 5:
            b.append(f"new{i}")
    var hs = diff_lines(a, b)
    assert __apply(a, b, hs) == b

def test_unified():
    """A unified diff shows context, removed and added lines."""
    var a = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "10"]
    var b = ["1", "2", "3", "4", "five", "6", "7", "8", "9", "10"]
    var u = unified(a, b, diff_lines(a, b), 2)
    assert u == ["@@ -3,5 +3,5 @@", " 3", " 4", "-5", "+five", " 6", " 7"]
