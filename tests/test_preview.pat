"""The preview: Ctrl+Shift+V (or Alt+V) opens a rendered, read-only tab
(headings, reflowed paragraphs, emphasis, code with highlighting, lists
and tasks, quotes, tables, rules, links as OSC 8 hyperlinks, images);
it follows the buffer as it is edited and the disk when the file is
closed, keeping its scroll; tables shrink on a narrow pane. A CSV or
TSV file previews as a table."""

from std.fs import write_file
from patty.term import headless, Terminal
from patty.style import BOLD, ITALIC, UNDERLINE, STRIKE
from patty.width import text_width
from patedit.app import App
from patedit.watcher import watch_scan
from patedit.mdrender import records
from util import scratch, editor, frames

private DOC = "# The Title\n\nA paragraph long enough to be reflowed over several rows of the narrow pane, with *soft*, **loud**, ~~gone~~ and `inline code`, and [a link](https://example.com/page).\n\n## Lists\n\n- first item\n- second item\n  - nested item\n- [ ] todo\n- [x] done\n\n1. one\n2. two\n\n> quoted words\n\n| Name | Value |\n|------|------:|\n| alpha | 1 |\n| beta | 22 |\n\n---\n\n![logo](logo.png)\n\n```rust\nfn main() {}\n```\n"

def __row_of(t: var Terminal, text: str) -> (int, int):
    """Where a text first shows on the screen.

    t: the terminal.
    text: the text.
    returns: its column and row (-1, -1 when absent).
    """
    var rows = t.screen().split("\n")
    for y in range(len(rows)):
        var i = rows[y].find(text)
        if i >= 0:
            return (text_width(rows[y].byte_slice(0, i)), y)
    return (-1, -1)

def __open(w: int, h: int = 60) -> (App, Terminal):
    """An editor showing README.md's preview, the sidebar and terminals
    hidden.

    w: the screen's width.
    h: its height.
    returns: the editor and the terminal.
    """
    var root = scratch([("README.md", DOC), ("notes.txt", "x\n")])
    var a = editor(root)
    var t = headless(w, h)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("README.md")
    a.focus = "main"
    frames(a, t)
    t.send("ctrl+shift+v")
    frames(a, t)
    print(t.screen())
    return (a, t)

def test_preview_renders():
    """The preview's blocks and inline styles, in the theme's colors."""
    var a, t = __open(70)
    var th = a.theme.clone()
    var s = t.screen()
    assert s.contains("Preview README.md")
    assert a.docs[a.active].name == "preview:README.md"
    var p = __row_of(t, "The Title")
    assert t.style_at(p[0], p[1]).fg == th.accent
    assert t.style_at(p[0], p[1]).attrs & BOLD != 0
    assert s.contains("═══")
    # reflowed: no row past the pane, the paragraph on several rows
    for row in s.split("\n"):
        assert text_width(row) <= 70
    assert __row_of(t, "A paragraph")[1] < __row_of(t, "inline code")[1]
    var q = __row_of(t, "soft")
    assert t.style_at(q[0], q[1]).attrs & ITALIC != 0
    q = __row_of(t, "loud")
    assert t.style_at(q[0], q[1]).attrs & BOLD != 0
    q = __row_of(t, "gone")
    assert t.style_at(q[0], q[1]).attrs & STRIKE != 0
    q = __row_of(t, "inline code")
    assert t.style_at(q[0], q[1]).bg == th.line
    q = __row_of(t, "a link")
    assert t.style_at(q[0], q[1]).attrs & UNDERLINE != 0
    assert s.contains("  • first item")
    assert s.contains("    ◦ nested item")
    assert s.contains("☐ todo")
    assert s.contains("☑ done")
    assert s.contains("1. one")
    assert s.contains("▎ quoted words")
    assert s.contains("┌───────┬───────┐")
    assert s.contains("│ alpha │     1 │")
    assert s.contains("[image: logo]")
    q = __row_of(t, "fn main")
    assert t.style_at(q[0], q[1]).fg == th.syntax[0]
    assert t.style_at(q[0], q[1]).bg == th.line
    # the link as an OSC 8 hyperlink
    t.flush()
    assert t.take_output().contains("\x1b]8;;https://example.com/page\x1b\\")
    # read-only, Ctrl+Shift+V goes back to the file
    t.send_text("zzz")
    frames(a, t)
    t.send("ctrl+shift+v")
    frames(a, t)
    assert a.docs[a.active].name == "README.md"
    assert not a.docs[a.active].text().contains("zzz")

def test_preview_follows_edits_and_disk():
    """Typing in the file shows in the preview; with the file closed, a
    change on disk does; the scroll stays."""
    var a, t = __open(70, 20)
    t.send("down")
    t.send("down")
    frames(a, t)
    assert a.docs[a.active].scroll_y == 2
    # edit the source
    a.set_active(0, true)
    a.docs[0].move_to(a.docs[0].clamp(a.docs[0].cur))
    a.docs[0].doc_end()
    a.docs[0].insert("\nAn added line.\n")
    a.set_active(1, true)
    frames(a, t)
    var all: list[str] = []
    for r in a.md["preview:README.md"].rows:
        for sg in r.segs:
            all.append(sg.text)
    assert "".join(all).contains("An added line.")
    assert a.docs[1].scroll_y == 2
    # close the source: the disk drives the preview
    a.close_doc(0, true)
    frames(a, t)
    write_file(a.root + "/README.md", "# Changed on disk\n\nnew text\n")
    watch_scan()
    frames(a, t)
    assert t.screen().contains("Changed on disk")
    # not Markdown: says so
    a.open_file("notes.txt")
    frames(a, t)
    a.run("md_preview", t)
    assert a.message.contains("Markdown")

def test_table_on_a_narrow_pane():
    """On a narrow pane the table's columns shrink and their cells wrap:
    every row fits."""
    var root = scratch([("t.md", "| Column one | Column two with a long header |\n|---|---|\n| a fairly long cell of text | short |\n")])
    var a = editor(root)
    var t = headless(30, 20)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("t.md")
    a.focus = "main"
    frames(a, t)
    a.run("md_preview", t)
    frames(a, t)
    var s = t.screen()
    print(s)
    for row in s.split("\n"):
        assert text_width(row) <= 30
    assert s.contains("┌")
    assert s.contains("┘")

def test_select_and_copy():
    """A mouse drag selects the rendered text (shown reversed); Ctrl+C
    copies it, its lines' trailing spaces dropped; Ctrl+A selects all."""
    var a, t = __open(70)
    var p = __row_of(t, "first item")
    var q = __row_of(t, "second item")
    assert p[1] >= 0 and q[1] == p[1] + 1
    t.send_mouse("press", "left", p[0], p[1])
    t.send_mouse("drag", "left", q[0] + 6, q[1])
    t.send_mouse("release", "left", q[0] + 6, q[1])
    frames(a, t)
    t.send("ctrl+c")
    frames(a, t)
    assert a.clipboard == "first item\n  • second", a.clipboard
    t.send("ctrl+a")
    t.send("ctrl+c")
    frames(a, t)
    assert a.clipboard.starts_with("The Title")
    assert a.clipboard.contains("quoted words")
    assert not a.clipboard.contains("](")

def test_csv_preview_is_a_table():
    """Alt+V on a CSV file shows a table: the header bold, a column of
    numbers aligned right, a quoted field over two lines in one cell; Alt+V
    goes back to the file."""
    var csv = "name,count,note\nalpha,1,plain\nbeta,22,\"two\nlines\"\n\ngamma,333,\"a, comma\"\n"
    var root = scratch([("data.csv", csv)])
    var a = editor(root)
    var t = headless(60, 20)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("data.csv")
    a.focus = "main"
    frames(a, t)
    t.send("alt+v")
    frames(a, t)
    var s = t.screen()
    print(s)
    assert a.docs[a.active].name == "preview:data.csv"
    assert s.contains("┌───────┬───────┬──────────┐")
    assert s.contains("│ name  │ count │ note     │")
    assert s.contains("│ alpha │     1 │ plain    │")
    assert s.contains("│ beta  │    22 │ two      │")
    assert s.contains("│       │       │ lines    │")
    assert s.contains("│ gamma │   333 │ a, comma │")
    var q = __row_of(t, "name")
    assert t.style_at(q[0], q[1]).attrs & BOLD != 0
    t.send("alt+v")
    frames(a, t)
    assert a.docs[a.active].name == "data.csv"

def test_tsv_preview_and_the_row_cap():
    """A TSV file previews by tabs; past 1000 data rows the rest are
    counted under the table."""
    var lines: list[str] = ["id\tvalue"]
    for i in range(1205):
        lines.append(f"{i}\tv{i}")
    var root = scratch([("big.tsv", "\n".join(lines) + "\n")])
    var a = editor(root)
    var t = headless(50, 20)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("big.tsv")
    a.focus = "main"
    frames(a, t)
    a.run("md_preview", t)
    frames(a, t)
    var s = t.screen()
    # ids to 999 shown: the numeric column is 3 wide, its header right too
    assert s.contains("│  id │ value │")
    assert s.contains("│   0 │ v0    │")
    var rows = a.md["preview:big.tsv"].rows
    var last: list[str] = []
    for sg in rows[len(rows) - 1].segs:
        last.append(sg.text)
    assert "".join(last) == "… 205 more rows (the preview shows the first 1000)", "".join(last)

def test_records_follow_read_csv():
    """records() splits as read_csv does: blank lines skipped, CRLF ends,
    a quoted field over lines, doubled quotes."""
    var got = records("a,b\r\n\r\n\"x\ny\",\"q \"\"z\"\"\"\r\nlast,1", ',', 10)
    assert got[1] == 3
    assert got[0][0] == ["a", "b"]
    assert got[0][1] == ["x\ny", "q \"z\""]
    assert got[0][2] == ["last", "1"]
    var few = records("1\n2\n3\n", ',', 2)
    assert len(few[0]) == 2 and few[1] == 3

def test_wide_table_scrolls_sideways():
    """A CSV wider than the pane keeps its columns (each up to 40 wide)
    and scrolls sideways with Left/Right; the tag says which columns
    show."""
    var head: list[str] = []
    var row: list[str] = []
    for c in range(12):
        head.append(f"column_{c}")
        row.append(f"value_{c}")
    var root = scratch([("wide.csv", ",".join(head) + "\n" + ",".join(row) + "\n")])
    var a = editor(root)
    var t = headless(50, 12)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("wide.csv")
    a.focus = "main"
    frames(a, t)
    t.send("alt+v")
    frames(a, t)
    var s = t.screen()
    # not narrowed: whole names, the table cut at the pane's edge
    assert s.contains("│ column_0 │ column_1 │ column_2")
    assert not s.contains("column_5")
    # 10 names of 8, 2 of 9, the borders and paddings: 135 columns
    assert s.contains("← cols 1-48 of 135 →")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    t.send("right")
    frames(a, t)
    s = t.screen()
    # as far right as the table goes (135 - 48)
    assert a.docs[a.active].scroll_x == 87
    assert s.contains("column_11 │")
    assert not s.contains("column_0 ")
    assert s.contains("← cols 88-135 of 135 →")
    t.send("left")
    frames(a, t)
    assert a.docs[a.active].scroll_x == 79
