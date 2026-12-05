"""The state file: pane sizes and visibility, open tabs, cursors and
scroll, terminal tabs with their commands and histories, restored."""

from std.fs import read_file, write_file, exists
from patedit.watcher import watch_scan
from patty.term import headless
from patedit.doc import Pos
from patedit.json import parse, jfield, jitems, jkeys, jstr_or, jint_or, jfloat_or, jbool_or
from util import scratch, editor, frames, wait_screen, state_of, sleep_ms

def test_save_and_restore() throws ValueError:
    """A session saved, then a new editor over the same project: the same
    panes, files, cursors, terminal tabs; each terminal shows its saved
    history above the new session.

    throws ValueError: the state file is not JSON.
    """
    var lines: list[str] = []
    for i in range(200):
        lines.append(f"row {i}")
    var root = scratch([("a.txt", "\n".join(lines)), ("src/b.pat", "def f():\n    pass\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.side_frac = 0.25
    a.term_frac = 0.3
    a.term_visible = true
    a.side_tab = 1
    a.follow = false
    a.open_file("src/b.pat")
    a.open_file("a.txt")
    a.docs[1].move_to(Pos(150, 3))
    frames(a, t)
    a.reveal_in_tree("src/b.pat")
    sleep_ms(20)
    # a file changes on disk: it stays marked across the restart
    write_file(root + "/src/b.pat", "def f():\n    return 2\n")
    watch_scan()
    frames(a, t)
    assert a.changed == ["src/b.pat"]
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo saved-$((6*7))")
    t.send("enter")
    assert wait_screen(a, t, "saved-42")
    a.save_state()
    a.close_terms()
    assert exists(state_of(root) + "/state.json")
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    assert jfloat_or(jfield(st, "side_frac"), 0.0) == 0.25
    assert len(jitems(jfield(st, "terms"))) == 2
    assert read_file(state_of(root) + "/term-1.log").unwrap_or("").contains("saved-42")
    # a new session over the project
    var b = editor(root)
    var hist = b.load_state()
    assert b.side_frac == 0.25
    assert b.term_frac == 0.3
    assert b.side_tab == 1
    assert not b.follow
    assert b.focus == "term"
    assert len(b.docs) == 2
    assert b.docs[0].name == "src/b.pat"
    assert b.docs[1].name == "a.txt"
    assert b.active == 1
    assert b.docs[1].cur.same(Pos(150, 3))
    assert b.docs[1].scroll_y > 100
    assert b.expanded.contains("src")
    assert b.changed == ["src/b.pat"]
    b.set_active(0, false)
    b.marks_for(0)
    assert b.docs[0].marks[1] == 2
    assert len(b.terms) == 2
    assert b.terms[0].kind == "agent"
    assert b.terms[0].command == "sh"
    assert b.terms[1].kind == "shell"
    assert b.term_active == 1
    var t2 = headless(100, 30)
    frames(b, t2)
    b.start_terms(t2, hist, true)
    assert wait_screen(b, t2, "restored session")
    assert t2.screen().contains("saved-42")
    t2.send_text("echo after-$((1+1))")
    t2.send("enter")
    assert wait_screen(b, t2, "after-2")
    var s = t2.screen()
    assert s.find("saved-42") < s.find("restored session")
    assert s.find("restored session") < s.find("after-2")
    b.close_terms()

def test_active_tab_after_a_preview_tab() throws ValueError:
    """A Markdown preview tab is kept: after a restart it is back in its
    place, at its scroll, pinned if it was, and shown when it was.

    throws ValueError: the state file is not JSON.
    """
    var lines: list[str] = []
    for i in range(200):
        lines.append(f"para {i}\n")
    var root = scratch([("a.md", "# A\n\n" + "\n".join(lines)), ("b.txt", "b\n"), ("c.txt", "c\n")])
    var a = editor(root)
    var t = headless(100, 30)
    frames(a, t)
    a.open_file("a.md")
    a.open_preview()
    frames(a, t)
    assert a.docs[1].name == "preview:a.md"
    a.docs[1].scroll_y = 40
    a.docs[1].pinned = true
    a.open_file("b.txt")
    a.open_file("c.txt")
    a.set_active(2, false)
    assert a.docs[a.active].name == "b.txt"
    a.save_state()
    var b = editor(root)
    b.load_state()
    assert len(b.docs) == 4
    assert b.docs[1].name == "preview:a.md"
    assert b.docs[1].pinned
    assert b.docs[1].scroll_y == 40
    assert b.docs[b.active].name == "b.txt"
    var u = headless(100, 30)
    frames(b, u)
    # the preview shown: shown again, rendered from its file
    a.set_active(1, false)
    a.save_state()
    var c = editor(root)
    c.load_state()
    assert c.docs[c.active].name == "preview:a.md"
    var v = headless(100, 30)
    frames(c, v)
    assert v.screen().contains("para 2")
    assert not v.screen().contains("para 0\n")
    assert c.docs[c.active].scroll_y == 40
