"""Soft wrap: rows cut after blanks at the pane's width, continuation
rows at the line's indentation with a mark in the gutter; Up/Down by
screen row, Home/End by row then line, clicks on continuation rows,
selection and search across rows; Alt+Z and its state."""

from std.fs import read_file
from patty.term import headless, Terminal
from patty.width import text_width
from patedit.app import App
from patedit.doc import Pos
from patedit.wrap import breaks, indent_width
from util import scratch, editor, frames, state_of

def test_breaks():
    """Rows end after the last blank that fits; a word longer than a row
    is cut; continuation rows are narrower by the indentation."""
    assert breaks("short", 10) == [0]
    assert breaks("aaa bbb ccc", 8) == [0, 8]
    assert breaks("abcdefghij", 4) == [0, 4, 8]
    var s = "    one two three four"
    assert indent_width(s, 12) == 4
    var bs = breaks(s, 12)
    print(bs)
    assert bs == [0, 12, 18]
    # a tab indentation counts to its stop
    assert indent_width("\tx", 20) == 4

def __open(text: str, w: int) -> (App, Terminal):
    """An editor showing a file in a pane of a given width, sidebar and
    terminals hidden.

    text: the file's text.
    w: the screen's width.
    returns: the editor and its terminal.
    """
    var root = scratch([("a.txt", text)])
    var a = editor(root)
    var t = headless(w, 12)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("a.txt")
    a.focus = "main"
    frames(a, t)
    return (a, t)

def test_wrapped_rows_and_moves():
    """A long line shows on three rows (the continuations indented, marked
    ↪ in the gutter); Down and Up go row by row; End goes to the row's end,
    then the line's; Home to the row's start, then the line's
    indentation; a click on a continuation row lands there."""
    var line = "  alpha beta gamma delta epsilon zeta eta theta iota kappa"
    var a, t = __open(line + "\nnext\n", 30)
    var s = t.screen()
    print(s)
    var rows = s.split("\n")
    # gutter 3 columns, text 27
    assert rows[1].starts_with(" 1   alpha beta gamma delta")
    assert rows[2].contains("↪")
    assert rows[2].contains("   epsilon")
    assert rows[4].starts_with(" 2 next")
    var d0 = a.docs[0].rows(0)
    assert len(d0) == 3
    t.send("down")
    frames(a, t)
    assert a.docs[0].cur.line == 0
    assert a.docs[0].cur.col == d0[1]
    t.send("down")
    t.send("down")
    frames(a, t)
    assert a.docs[0].cur.line == 1
    t.send("up")
    frames(a, t)
    assert a.docs[0].cur.line == 0
    assert a.docs[0].cursor_row() == 2
    # End: the row's end (shown on that row), then the line's end
    a.docs[0].move_to(Pos(0, d0[1] + 2))
    t.send("end")
    frames(a, t)
    assert a.docs[0].cur.col == d0[2]
    assert a.docs[0].cursor_row() == 1
    t.send("end")
    frames(a, t)
    assert a.docs[0].cur.col == line.byte_len()
    # Home: the row's start, then the indentation
    t.send("home")
    frames(a, t)
    assert a.docs[0].cur.col == d0[2]
    t.send("home")
    frames(a, t)
    assert a.docs[0].cur.col == 2
    # a click on the second row's word "epsilon"
    var y = 2
    var x = text_width(rows[2].byte_slice(0, rows[2].find("epsilon")))
    t.send_mouse("press", "left", x + 2, y + 0)
    t.send_mouse("release", "left", x + 2, y + 0)
    frames(a, t)
    assert a.docs[0].cur.line == 0
    assert a.docs[0].cur.col == line.find("epsilon") + 2

def test_selection_and_search_across_rows():
    """A selection and a search match crossing a row break are drawn on
    both rows."""
    var line = "aaaa bbbb cccc dddd eeee ffff gggg hhhh"
    var a, t = __open(line + "\n", 24)
    a.docs[0].move_to(Pos(0, 15))
    a.docs[0].move_to(Pos(0, 25), true)
    frames(a, t)
    var rows = t.screen().split("\n")
    print(t.screen())
    var y1 = 1
    var y2 = 2
    assert (
        t.style_at(text_width(rows[y1].byte_slice(0, rows[y1].find("dddd"))), y1).bg
        == a.theme.sel
    )
    assert (
        t.style_at(text_width(rows[y2].byte_slice(0, rows[y2].find("eeee"))), y2).bg
        == a.theme.sel
    )
    a.find_query = "gggg"
    a.find_open = true
    frames(a, t)
    rows = t.screen().split("\n")
    var gy = -1
    for k in range(len(rows)):
        if rows[k].contains("gggg") and gy < 0:
            gy = k
    assert gy >= 2
    assert (
        t.style_at(text_width(rows[gy].byte_slice(0, rows[gy].find("gggg"))), gy).bg
        == a.theme.match_bg()
    )

def test_cursor_kept_in_view_by_rows():
    """Moving down through many wrapped lines scrolls by screen rows: the
    cursor's row stays on screen."""
    var lines: list[str] = []
    for i in range(40):
        lines.append(f"line {i} " + "word " * 12)
    var a, t = __open("\n".join(lines) + "\n", 30)
    for i in range(60):
        t.send("down")
    frames(a, t)
    var d = a.docs[0]
    print(t.screen())
    assert t.screen().contains(f"line {d.cur.line} ") or d.cursor_row() > 0
    assert t.cursor_y >= 1 and t.cursor_y < 12

def test_alt_z_toggles_and_is_saved() throws ValueError:
    """Alt+Z turns wrap off for the file (one row, scrolled sideways), the
    choice is saved with the project's state and restored.

    throws ValueError: the state file is not JSON.
    """
    var line = "x " * 40
    var a, t = __open(line + "\n", 30)
    assert len(a.docs[0].rows(0)) > 1
    t.send("alt+z")
    frames(a, t)
    assert not a.docs[0].wrap
    assert len(a.docs[0].rows(0)) == 1
    assert not t.screen().contains("↪")
    a.save_state()
    var st = read_file(state_of(a.root) + "/state.json").unwrap_or("")
    assert st.contains("nowrap")
    var b = editor(a.root)
    b.load_state()
    var i = b.open_file("a.txt")
    assert not b.docs[i].wrap
    t.send("alt+z")
    frames(a, t)
    assert a.docs[0].wrap
