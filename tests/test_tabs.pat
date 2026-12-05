"""Tabs moved by dragging their titles: the main pane's files and the
bottom pane's terminals reorder, the shown tab and the pinned and preview
tabs keep who they are, and the state file keeps the new order."""

from std.fs import read_file
from patty.term import headless, Terminal
from patty.width import text_width
from patedit.app import App
from patedit.termtab import TermTab
from patedit.json import parse, jfield, jitems, jstr_or
from util import scratch, editor, frames, state_of

def __at(t: var Terminal, row_has: str, text: str) -> (int, int):
    """Where a text shows on the first row that also has another.

    t: the terminal.
    row_has: a text the row has.
    text: the text looked for.
    returns: its column and row (-1, -1 when absent).
    """
    var rows = t.screen().split("\n")
    for y in range(len(rows)):
        if rows[y].contains(row_has):
            var i = rows[y].find(text)
            if i >= 0:
                return (text_width(rows[y].byte_slice(0, i)), y)
    return (-1, -1)

def __names(a: var App) -> list[str]:
    """The open documents' names, in tab order.

    a: the editor.
    returns: the names.
    """
    var out: list[str] = []
    for d in a.docs:
        out.append(d.name)
    return out

def test_drag_main_tab() throws ValueError:
    """A file's tab dragged by its title onto another tab moves there and
    stays shown; the pinned tab keeps its pin, the preview tab its mark;
    a tab moved while another is shown leaves that one shown; a click
    still only selects; the state file restores the new order.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "a\n"), ("b.txt", "b\n"), ("c.txt", "c\n"), ("d.txt", "d\n")])
    var a = editor(root)
    var t = headless(100, 20)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("a.txt")
    a.open_file("b.txt")
    a.open_file("c.txt")
    a.open_file("d.txt", true, false)
    a.docs[1].pinned = true
    a.focus = "main"
    frames(a, t)
    assert __names(a) == ["a.txt", "b.txt", "c.txt", "d.txt"]
    assert a.active == 3 and a.docs[3].preview
    # a.txt dragged onto c.txt: not moved while the button is held
    var pa = __at(t, "📌b.txt", "a.txt")
    var pc = __at(t, "📌b.txt", "c.txt")
    t.send_mouse("press", "left", pa[0], pa[1])
    t.send_mouse("drag", "left", pc[0] + 1, pc[1])
    frames(a, t)
    assert __names(a) == ["a.txt", "b.txt", "c.txt", "d.txt"]
    assert a.active == 0
    assert t.screen().split("\n")[pa[1]].contains("┃")
    t.send_mouse("release", "left", pc[0] + 1, pc[1])
    frames(a, t)
    assert __names(a) == ["b.txt", "c.txt", "a.txt", "d.txt"]
    assert a.docs[a.active].name == "a.txt"
    assert a.docs[0].pinned and not a.docs[2].pinned
    assert a.docs[3].preview
    var row = t.screen().split("\n")[pa[1]]
    assert row.find("📌b.txt") < row.find("c.txt") and row.find("c.txt") < row.find("a.txt")
    assert not row.contains("┃")
    # a click on a tab only selects it
    var pb = __at(t, "📌b.txt", "b.txt")
    t.send_mouse("press", "left", pb[0], pb[1])
    t.send_mouse("release", "left", pb[0], pb[1])
    frames(a, t)
    assert __names(a) == ["b.txt", "c.txt", "a.txt", "d.txt"]
    assert a.docs[a.active].name == "b.txt" and a.docs[a.active].pinned
    # a tab moved while another is shown: the shown one stays shown
    a.set_active(1, true)
    a.move_doc(2, 0)
    assert __names(a) == ["a.txt", "b.txt", "c.txt", "d.txt"]
    assert a.docs[a.active].name == "c.txt"
    a.move_doc(3, 1)
    assert __names(a) == ["a.txt", "d.txt", "b.txt", "c.txt"]
    assert a.docs[a.active].name == "c.txt" and a.docs[2].pinned and a.docs[1].preview
    # the state file keeps the order, the pin and the shown tab
    a.save_state()
    var b = editor(root)
    var hist = b.load_state()
    assert __names(b) == ["a.txt", "d.txt", "b.txt", "c.txt"]
    assert b.docs[2].pinned and not b.docs[0].pinned
    assert b.docs[b.active].name == "c.txt"

def __term_names(a: var App) -> list[str]:
    """The terminal tabs' names, in tab order.

    a: the editor.
    returns: the names.
    """
    var out: list[str] = []
    for tt in a.terms:
        out.append(tt.name)
    return out

def test_drag_terminal_tab() throws ValueError:
    """A terminal tab dragged by its title moves and stays shown; a tab
    moved while another is shown leaves that one shown; the state file
    lists the terminals in the new order.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "a\n")])
    var a = editor(root, true)
    a.terms.append(TermTab("logs", "shell", "sh", "", root))
    var t = headless(100, 30)
    a.side_visible = false
    a.term_visible = true
    frames(a, t)
    assert __term_names(a) == ["agent", "shell", "logs"]
    var pa = __at(t, "logs", "agent")
    var pl = __at(t, "logs", "logs")
    assert pa[1] >= 0 and pa[1] == pl[1]
    t.send_mouse("press", "left", pa[0], pa[1])
    t.send_mouse("drag", "left", pl[0], pl[1])
    frames(a, t)
    assert __term_names(a) == ["agent", "shell", "logs"]
    t.send_mouse("release", "left", pl[0] + 2, pl[1])
    frames(a, t)
    assert __term_names(a) == ["shell", "logs", "agent"]
    assert a.term_active == 2 and a.focus == "term"
    # moved while another is shown
    a.move_term(0, 2)
    assert __term_names(a) == ["logs", "agent", "shell"]
    assert a.terms[a.term_active].name == "agent"
    a.save_state()
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    var names: list[str] = []
    for tj in jitems(jfield(st, "terms")):
        names.append(jstr_or(jfield(tj, "name"), ""))
    assert names == ["logs", "agent", "shell"]
    var b = editor(root)
    var hist = b.load_state()
    assert __term_names(b) == ["logs", "agent", "shell"]
    assert b.terms[b.term_active].name == "agent"
