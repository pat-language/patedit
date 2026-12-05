"""Follow mode, change marks, and a dirty buffer's file changing on
disk."""

from std.fs import read_file, write_file
from patty.term import headless
from patedit.doc import Pos
from patedit.watcher import watch_scan
from patty.width import text_width
from util import scratch, editor, frames, sleep_ms

def __lines(n: int, prefix: str) -> str:
    """Some numbered lines.

    n: how many.
    prefix: their start.
    returns: the text.
    """
    var out: list[str] = []
    for i in range(n):
        out.append(f"{prefix} {i}")
    return "\n".join(out) + "\n"

def __touch_later():
    """Wait so a rewrite gets another mtime than the last."""
    sleep_ms(20)

def test_follow_reveals_and_marks():
    """A file the agent rewrites opens as a preview, scrolled to its first
    change; its changed lines are marked; it is listed as changed; leaving
    it after a look clears the marks."""
    var root = scratch([("a.txt", __lines(80, "a")), ("b.txt", __lines(10, "b"))])
    var a = editor(root)
    var t = headless(80, 30)
    a.term_visible = false
    # the sidebar wide enough for its tabs' titles
    a.side_frac = 0.41
    frames(a, t)
    __touch_later()
    var text = __lines(80, "a").replace("a 50\n", "a 50 changed\n").replace(
        "a 52\n",
        "a 52\nnew line\n",
    )
    write_file(root + "/a.txt", text)
    watch_scan()
    frames(a, t)
    assert a.active == 0
    assert a.docs[0].name == "a.txt"
    assert a.docs[0].preview
    assert a.docs[0].cur.line == 50
    assert a.docs[0].scroll_y > 30
    assert a.changed == ["a.txt"]
    assert a.docs[0].marks[50] == 2
    assert a.docs[0].marks[53] == 1
    assert a.docs[0].marks[49] == 0
    var s = t.screen()
    assert s.contains("Changed 1")
    assert s.contains("~a.txt")
    assert s.contains("▎51 a 50 changed")
    assert s.contains("▎54 new line")
    # a second file changes: follow moves to it; a.txt stays changed
    __touch_later()
    write_file(root + "/b.txt", __lines(10, "b").replace("b 3\n", "b three\n"))
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].name == "b.txt"
    assert a.changed == ["b.txt", "a.txt"]
    # the user opens a.txt, looks a second, leaves: a.txt is seen
    a.open_file("a.txt")
    a.docs[a.doc_index("a.txt")].shown_at = a.docs[a.doc_index("a.txt")].shown_at - 2.0
    a.open_file("b.txt")
    frames(a, t)
    assert a.changed == ["b.txt"]
    a.open_file("a.txt")
    frames(a, t)
    assert a.docs[a.active].marks[50] == 0
    assert not t.screen().contains("▎51")

def test_follow_off_and_busy():
    """With follow off, a change reloads the clean buffer but does not
    switch the shown file."""
    var root = scratch([("a.txt", "one\n"), ("b.txt", "two\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("b.txt")
    a.open_file("a.txt")
    t.send("alt+w")
    frames(a, t)
    assert not a.follow
    __touch_later()
    write_file(root + "/b.txt", "two changed\n")
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].name == "a.txt"
    assert a.docs[a.doc_index("b.txt")].line(0) == "two changed"
    assert not a.docs[a.doc_index("b.txt")].dirty()

def test_pinned_tab_stays_shown():
    """A pinned tab stays shown when another file changes (it is reloaded,
    listed as changed, and named in the status bar); its own changes
    reload without moving its view; unpinned, follow moves again."""
    var root = scratch([("a.txt", __lines(80, "a")), ("b.txt", "two\n")])
    var a = editor(root)
    var t = headless(100, 24)
    a.term_visible = false
    frames(a, t)
    a.open_file("a.txt")
    a.docs[a.active].cur = Pos(40, 0)
    a.docs[a.active].anchor = Pos(40, 0)
    frames(a, t)
    var view = a.docs[a.active].scroll_y
    assert view > 0
    a.focus = "main"
    t.send("alt+p")
    frames(a, t)
    assert a.docs[a.active].pinned
    assert t.screen().contains("📌a.txt")
    __touch_later()
    write_file(root + "/b.txt", "two changed\n")
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].name == "a.txt"
    assert a.changed.contains("b.txt")
    assert t.screen().contains("b.txt changed (tab pinned)")
    __touch_later()
    write_file(root + "/a.txt", __lines(80, "a").replace("a 60\n", "a sixty\n"))
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].name == "a.txt"
    assert a.docs[a.active].line(60) == "a sixty"
    assert a.docs[a.active].scroll_y == view
    assert a.docs[a.active].cur.line == 40
    t.send("alt+p")
    frames(a, t)
    assert not a.docs[a.active].pinned
    # a double click on the tab's title pins it too, and unpins it
    var tx = 0
    var rows = t.screen().split("\n")
    tx = text_width(rows[0].byte_slice(0, rows[0].find("a.txt")))
    for k in range(2):
        t.send_mouse("press", "left", tx, 0)
        t.send_mouse("release", "left", tx, 0)
        frames(a, t)
    assert a.docs[a.active].pinned
    for k in range(2):
        t.send_mouse("press", "left", tx + 1, 0)
        t.send_mouse("release", "left", tx + 1, 0)
        frames(a, t)
    assert not a.docs[a.active].pinned
    __touch_later()
    write_file(root + "/b.txt", "two again\n")
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].name == "b.txt"

def test_dirty_buffer_conflict_take_theirs():
    """A buffer with unsaved edits whose file changes shows the diff; t
    takes the disk's text (undo brings the edits back)."""
    var root = scratch([("c.txt", "alpha\nbeta\ngamma\n")])
    var a = editor(root)
    var t = headless(80, 24)
    a.term_visible = false
    frames(a, t)
    a.open_file("c.txt")
    a.focus = "main"
    t.send("end")
    t.send_text("!")
    frames(a, t)
    assert a.docs[0].dirty()
    __touch_later()
    write_file(root + "/c.txt", "alpha\nBETA\ngamma\n")
    watch_scan()
    frames(a, t)
    assert a.docs[0].conflict
    var s = t.screen()
    assert s.contains("Changed on disk while you have unsaved edits")
    assert s.contains("-alpha!")
    assert s.contains("+alpha")
    assert s.contains("-beta")
    assert s.contains("+BETA")
    assert s.contains("[ k: keep mine ]")
    t.send("t")
    frames(a, t)
    assert not a.docs[0].conflict
    assert a.docs[0].text() == "alpha\nBETA\ngamma\n"
    assert not a.docs[0].dirty()
    t.send("ctrl+z")
    frames(a, t)
    assert a.docs[0].text() == "alpha!\nbeta\ngamma\n"

def test_dirty_buffer_conflict_keep_mine():
    """k keeps the edits; saving then writes them over the disk's text."""
    var root = scratch([("c.txt", "alpha\nbeta\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("c.txt")
    a.focus = "main"
    t.send("end")
    t.send_text("!")
    frames(a, t)
    __touch_later()
    write_file(root + "/c.txt", "other\n")
    watch_scan()
    frames(a, t)
    assert a.docs[0].conflict
    # the keep button, clicked
    var r = a.main_rect
    t.send_mouse("press", "left", r.x + 2, r.y + 1)
    frames(a, t)
    assert not a.docs[0].conflict
    assert a.docs[0].text() == "alpha!\nbeta\n"
    t.send("ctrl+s")
    frames(a, t)
    assert read_file(root + "/c.txt").unwrap_or("") == "alpha!\nbeta\n"

def test_clean_buffer_reloads_silently():
    """A clean buffer takes the disk's text without asking, its cursor
    kept."""
    var root = scratch([("d.txt", "1\n2\n3\n4\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("d.txt")
    a.docs[0].move_to(Pos(2, 1))
    a.follow = false
    __touch_later()
    write_file(root + "/d.txt", "1\n2\n3 three\n4\n")
    watch_scan()
    frames(a, t)
    assert not a.docs[0].conflict
    assert a.docs[0].line(2) == "3 three"
    assert a.docs[0].cur.same(Pos(2, 1))
