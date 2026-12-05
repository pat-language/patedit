"""The panes' sizes as fractions of the screen: a window shrunk and
enlarged back shows them as set, a drag sets the fraction, the state
file keeps the fractions (an old one's sizes in cells read too)."""

from std.fs import read_file, write_file
from patty.term import headless
from patty.width import graphemes
from patedit.app import pane_cells
from patedit.files import mkdir_p
from patedit.json import parse, jfield, jfloat_or, jint_or
from util import scratch, editor, frames, state_of

def __border_col(s: str, y: int) -> int:
    """The column of the sidebar's border on a screen row.

    s: the screen.
    y: the row.
    returns: the column (-1: none).
    """
    var row = s.split("\n")[y]
    var c = 0
    for g in graphemes(row):
        if g == "│":
            return c
        c += 1
    return -1

def test_pane_cells():
    """A fraction of the room, rounded; the least size kept; the other
    pane's least size wins on a small room."""
    assert pane_cells(0.25, 120, 12, 20) == 30
    assert pane_cells(0.25, 121, 12, 20) == 30
    assert pane_cells(0.05, 120, 12, 20) == 12
    assert pane_cells(0.9, 120, 12, 20) == 100
    assert pane_cells(0.25, 29, 12, 20) == 9
    assert pane_cells(0.25, 10, 12, 20) == 0
    assert pane_cells(0.5, -1, 12, 20) == 0

def test_resize_and_back():
    """Sizes set by dragging the borders; the window shrunk: the panes
    keep their fractions (the least sizes on a tiny one); enlarged back:
    the sizes as set."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    a.default_terms()
    var t = headless(121, 42)
    frames(a, t)
    t.send_mouse("press", "left", a.side_w, 5)
    t.send_mouse("release", "left", 40, 5)
    frames(a, t)
    assert a.side_w == 40
    var border = 40 - a.term_h
    t.send_mouse("press", "left", 80, border)
    t.send_mouse("release", "left", 80, 40 - 12)
    frames(a, t)
    assert a.term_h == 12
    assert __border_col(t.screen(), 5) == 40
    var sf = a.side_frac
    var tf = a.term_frac
    assert sf == 40.0 / 120.0
    assert tf == 12.0 / 40.0
    # half the size: half the cells
    t.resize(61, 22)
    frames(a, t)
    assert a.side_w == 20
    assert a.term_h == 6
    assert __border_col(t.screen(), 5) == 20
    # tiny: the least sizes, the main pane's first
    t.resize(30, 10)
    frames(a, t)
    assert a.side_w == 9
    assert a.term_h == 4
    t.resize(12, 5)
    frames(a, t)
    assert a.side_w == 0
    assert a.side_visible and a.term_visible
    assert a.side_frac == sf and a.term_frac == tf
    # back: the sizes as set
    t.resize(121, 42)
    frames(a, t)
    assert a.side_w == 40
    assert a.term_h == 12
    assert __border_col(t.screen(), 5) == 40
    assert a.side_frac == sf and a.term_frac == tf

def test_drag_on_a_small_window():
    """A border dragged on a small window sets the fraction: the window
    enlarged, the pane grows with it."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    a.default_terms()
    var t = headless(61, 22)
    frames(a, t)
    t.send_mouse("press", "left", a.side_w, 5)
    t.send_mouse("release", "left", 30, 5)
    frames(a, t)
    assert a.side_w == 30
    var top = 20 - a.term_h
    t.send_mouse("press", "left", 45, top)
    t.send_mouse("release", "left", 45, 15)
    frames(a, t)
    assert a.term_h == 5
    t.resize(121, 42)
    frames(a, t)
    assert a.side_w == 60
    assert a.term_h == 10

def test_hidden_panes_keep_their_fractions():
    """Alt+S and Alt+J hide and show the panes; the window resized while
    they are hidden, they come back at their fractions of the new size."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    a.default_terms()
    var t = headless(121, 42)
    a.side_frac = 0.3
    a.term_frac = 0.25
    frames(a, t)
    assert a.side_w == 36
    assert a.term_h == 10
    t.send("alt+s")
    t.send("alt+j")
    frames(a, t, 2)
    assert not a.side_visible and not a.term_visible
    t.resize(61, 22)
    frames(a, t)
    t.send("alt+s")
    t.send("alt+j")
    frames(a, t, 2)
    assert a.side_visible and a.term_visible
    assert a.side_w == 18
    assert a.term_h == 5
    assert __border_col(t.screen(), 5) == 18
    t.resize(121, 42)
    frames(a, t)
    assert a.side_w == 36
    assert a.term_h == 10

def test_state_keeps_fractions() throws ValueError:
    """The state file keeps the fractions: a new session on another
    window size shows the same proportions.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    var t = headless(121, 42)
    frames(a, t)
    t.send_mouse("press", "left", a.side_w, 5)
    t.send_mouse("release", "left", 48, 5)
    frames(a, t)
    a.save_state()
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    assert jfloat_or(jfield(st, "side_frac"), 0.0) == 0.4
    assert jint_or(jfield(st, "side_w"), -1) == -1
    var b = editor(root)
    b.load_state()
    assert b.side_frac == 0.4
    assert b.term_frac == a.term_frac
    var u = headless(61, 22)
    frames(b, u)
    assert b.side_w == 24
    u.resize(121, 42)
    frames(b, u)
    assert b.side_w == 48
    assert b.term_h == a.term_h

def test_old_state_file_in_cells() throws ValueError:
    """An old state file's sizes in cells are made fractions of the
    window at the first layout; saved before any layout, they stay in
    cells.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "x\n")])
    mkdir_p(state_of(root))
    var old = "{\"version\": 1, \"root\": \"" + root + "\", \"side_w\": 30, \"term_h\": 10, \"side_visible\": true, \"term_visible\": true}\n"
    write_file(state_of(root) + "/state.json", old)
    var a = editor(root)
    a.load_state()
    a.save_state()
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    assert jint_or(jfield(st, "side_w"), -1) == 30
    assert jint_or(jfield(st, "term_h"), -1) == 10
    var b = editor(root)
    b.load_state()
    var t = headless(121, 42)
    frames(b, t)
    assert b.side_w == 30
    assert b.term_h == 10
    assert b.side_frac == 0.25
    assert b.term_frac == 0.25
    t.resize(61, 22)
    frames(b, t)
    assert b.side_w == 15
    assert b.term_h == 5
    t.resize(121, 42)
    frames(b, t)
    assert b.side_w == 30
    assert b.term_h == 10
    b.save_state()
    st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    assert jfloat_or(jfield(st, "side_frac"), 0.0) == 0.25
    assert jfloat_or(jfield(st, "term_frac"), 0.0) == 0.25
    assert jint_or(jfield(st, "side_w"), -1) == -1
