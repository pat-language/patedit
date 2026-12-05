"""The sidebar's Search tab: a search across the files the tree lists
(ignore rules, binary and large files left out) on a task of the pool,
its matching lines grouped by file; Enter or a click opens one at its
match, marked as the find bar marks them; a new query drops the search
in progress; the list's cap; a result whose file changed since; the
keys; the tab and the query in the state file."""

from std.fs import read_file, write_file
from patty.term import Terminal, headless
from patedit.app import App
from patedit.doc import Pos
from patedit.matcher import matcher
from patedit.search import search_text, search_start, search_poll, HITS_MAX, LINE_MAX
from patedit.watcher import watch_scan
from patedit.json import parse, jfield, jint_or, jbool_or, jstr_or
from util import scratch, editor, frames, sleep_ms, state_of

def __done(a: var App, t: var Terminal) -> bool:
    """Run frames until the search in progress ends (5 s at most).

    a: the editor.
    t: the headless terminal.
    returns: whether it ended.
    """
    var waited = 0
    while waited < 5000:
        frames(a, t)
        if a.search_ran == a.search_query and a.search_prog.done:
            frames(a, t)
            return true
        sleep_ms(10)
        waited += 10
    return false

def __row_of(t: var Terminal, text: str) -> int:
    """The screen row that shows a text.

    t: the terminal.
    text: the text.
    returns: the row, -1 when none does.
    """
    var rows = t.screen().split("\n")
    for k in range(len(rows)):
        if rows[k].contains(text):
            return k
    return -1

def __cell(t: var Terminal, text: str, x0: int) -> (int, int):
    """Where a text shows on the screen, at or right of a column.

    t: the terminal.
    text: the text.
    x0: the leftmost column.
    returns: its first cell's column and row, (-1, -1) when it does not
        show.
    """
    var rows = t.screen().split("\n")
    for y in range(len(rows)):
        var cells = list(rows[y])
        var n = len(list(text))
        for x in range(x0, len(cells) - n + 1):
            if "".join([str(c) for c in cells[x:x + n]]) == text:
                return (x, y)
    return (-1, -1)

def test_search_text_lines():
    """A text's matching lines: their indexes, the matches' offsets, the
    count of a line's matches, the case rule, a CR LF line, a long line
    cut."""
    var text = "one Needle\r\nno\n\tneedle needle NEEDLE\n" + "x" * 500 + " needle\nlast needle"
    var hs = search_text("f.txt", text, matcher("needle"), 100)
    assert len(hs) == 4, str(len(hs))
    assert hs[0].line == 0 and hs[0].text == "one Needle" and hs[0].spans == [(4, 10)]
    assert hs[1].line == 2 and hs[1].count == 3
    # a tab shows as a space, the offsets kept
    assert hs[1].text == " needle needle NEEDLE"
    assert hs[1].spans == [(1, 7), (8, 14), (15, 21)]
    # the match beyond the cut is counted, not marked
    assert hs[2].line == 3 and hs[2].count == 1 and len(hs[2].spans) == 0
    assert hs[2].text.byte_len() == LINE_MAX
    assert hs[3].line == 4 and hs[3].spans == [(5, 11)]
    # a capital: the case kept
    var cs = search_text("f.txt", text, matcher("NEEDLE"), 100)
    assert len(cs) == 1 and cs[0].line == 2 and cs[0].spans == [(15, 21)]
    assert len(search_text("f.txt", text, matcher("needle"), 2)) == 2
    assert len(search_text("f.txt", text, matcher("absent"), 100)) == 0

def test_search_tab_lists_and_opens():
    """Alt+F from the tree shows the Search tab; typing searches the
    listed files (not an ignored one, a binary one or one over 2 MB); the
    lines show under their files; Enter opens the selected one at its
    match, selected and marked; Esc clears the marks."""
    var big = "needle\n" + "y" * 2100000 + "\n"
    var root = scratch(
        [
            (".gitignore", "ignored.txt\n"),
            ("src/a.pat", "def f():\n    return needle_one\n\ndef g():\n    needle_two = 2\n"),
            ("b.txt", "nothing here\nNeedle in b\n"),
            ("ignored.txt", "needle hidden\n"),
            ("big.log", big),
            ("img.bin", "needle\0\x01\x02"),
        ],
    )
    var a = editor(root)
    var t = headless(120, 30)
    a.term_visible = false
    a.side_frac = 0.4
    a.focus = "side"
    frames(a, t)
    t.send("alt+f")
    frames(a, t)
    assert a.side_tab == 3
    assert a.focus == "side"
    assert t.screen().contains("Search")
    t.send_text("needle")
    assert __done(a, t)
    var s = t.screen()
    print(s)
    assert len(a.search_hits) == 3, str(len(a.search_hits))
    assert a.search_prog.skipped == 2, str(a.search_prog.skipped)
    assert s.contains("3 match(es) in 2 file(s)")
    assert s.contains("b.txt 1")
    assert s.contains("src/a.pat 2")
    assert s.contains("    2 Needle in b")
    assert s.contains("    2 return needle_one")
    assert s.contains("    5 needle_two = 2")
    assert not s.contains("hidden")
    # the files in the tree's order; rows: header, line, header, line, line
    assert a.search_hits[0].path == "b.txt"
    assert a.search_rows == [-1, 0, -2, 1, 2]
    # the match marked in the list
    var c = __cell(t, "needle_two", 0)
    assert c[1] >= 0
    assert t.style_at(c[0], c[1]).bg == a.theme.match_bg()
    # Down to the second line of src/a.pat, Enter opens it
    t.send("down")
    t.send("down")
    t.send("down")
    t.send("down")
    frames(a, t)
    assert a.search_sel == 4
    t.send("enter")
    frames(a, t)
    assert a.focus == "main"
    assert a.docs[a.active].name == "src/a.pat"
    assert not a.docs[a.active].preview
    var sr = a.docs[a.active].sel_range()
    assert sr[0].same(Pos(4, 4)) and sr[1].same(Pos(4, 10))
    assert a.find_marks and a.find_query == "needle"
    # every match of the file marked as the find bar marks them
    var e = __cell(t, "needle_one", a.main_rect.x)
    assert e[1] >= 0
    assert t.style_at(e[0], e[1]).bg == a.theme.match_bg()
    t.send("esc")
    frames(a, t)
    assert not a.find_marks
    assert t.style_at(e[0], e[1]).bg != a.theme.match_bg()

def test_search_click_new_query_and_cap():
    """A click opens a line, as a click in the tree; a new query drops the
    search in progress (no line of the old one stays); past the cap the
    search stops and the list says so."""
    var many: list[str] = []
    for i in range(HITS_MAX + 500):
        many.append(f"row {i} target")
    var root = scratch([("m.txt", "\n".join(many) + "\n"), ("n.txt", "one target\nother\n")])
    var a = editor(root)
    var t = headless(120, 30)
    a.term_visible = false
    a.side_frac = 0.4
    frames(a, t)
    a.run("search", t)
    t.send_text("target")
    assert __done(a, t)
    assert a.search_prog.capped
    assert len(a.search_hits) == HITS_MAX
    var s = t.screen()
    assert s.contains("capped")
    # the note after the last row
    a.search_sel = len(a.search_rows) - 1
    frames(a, t)
    assert t.screen().contains(f"stopped at {HITS_MAX} lines")
    # a new query: only its lines
    t.send("home")
    t.send_text("7 ")
    assert __done(a, t)
    assert a.search_ran == "7 target"
    assert len(a.search_hits) == 250, str(len(a.search_hits))
    for h in a.search_hits:
        assert h.text.contains("7 target"), h.text
    # a search started, then replaced at once: the first one's lines are dropped
    var g1 = search_start(root, ["m.txt", "n.txt"], "row")
    var g2 = search_start(root, ["n.txt"], "other")
    var waited = 0
    while not search_poll(g2, 0).done and waited < 5000:
        sleep_ms(10)
        waited += 10
    assert len(search_poll(g1, 0).hits) == 0
    var p = search_poll(g2, 0)
    assert p.gen == g2 and p.done and len(p.hits) == 1 and p.hits[0].text == "other"
    # a click on a line: a preview tab at its match
    t.send("end")
    t.send("ctrl+u")
    t.send_text("other")
    assert __done(a, t)
    var y = __row_of(t, "    2 other")
    assert y >= 0
    t.send_mouse("press", "left", 3, y)
    t.send_mouse("release", "left", 3, y)
    frames(a, t)
    assert a.docs[a.active].name == "n.txt"
    assert a.docs[a.active].selected_text() == "other"
    # as in the tree, a click leaves the focus in the sidebar
    assert a.focus == "side"

def test_search_result_of_a_changed_file():
    """A file rewritten after the search: a line that is gone lands on
    the file's last line, a match that moved in its line is found again,
    neither crashes."""
    var root = scratch([("c.txt", "a\nb\nc\nd\ne key\nkey f\n")])
    var a = editor(root)
    var t = headless(120, 30)
    a.term_visible = false
    a.side_frac = 0.4
    frames(a, t)
    a.run("search", t)
    t.send_text("key")
    assert __done(a, t)
    assert a.search_rows == [-1, 0, 1]
    # the file shrinks: line 5 and 6 are gone
    write_file(root + "/c.txt", "key\nb\n")
    watch_scan()
    frames(a, t)
    assert a.search_open(2, false)
    assert a.docs[a.active].name == "c.txt"
    assert a.docs[a.active].cur.line == a.docs[a.active].line_count() - 1
    assert a.message == "c.txt changed since the search: no match on line 6", a.message
    # the match moved in its line
    sleep_ms(20)
    write_file(root + "/c.txt", "a\nb\nc\nd\nmoved: e key\n")
    watch_scan()
    frames(a, t)
    assert a.docs[a.active].text() == "a\nb\nc\nd\nmoved: e key\n"
    a.focus = "side"
    assert a.search_open(1, false)
    assert a.docs[a.active].sel_range()[0].same(Pos(4, 9))
    assert a.docs[a.active].selected_text() == "key"

def test_search_keys():
    """Ctrl+Shift+F in the editor opens the Search tab with the selected
    word; Alt+F there stays the word move (Option+Right), and in a
    terminal tab it is the program's; the palette's entry; Alt+L cycles
    the sidebar's three tabs."""
    var root = scratch([("a.txt", "one two three\n")])
    var a = editor(root)
    var t = headless(120, 30)
    a.term_visible = false
    frames(a, t)
    a.open_file("a.txt")
    a.focus = "main"
    frames(a, t)
    a.docs[0].move_to(Pos(0, 4))
    a.docs[0].move_to(Pos(0, 7), true)
    t.send("ctrl+shift+f")
    frames(a, t)
    assert a.side_tab == 3 and a.focus == "side"
    assert a.search_query == "two"
    assert __done(a, t)
    assert len(a.search_hits) == 1
    # Alt+F in the editor: a word to the right
    a.focus = "main"
    a.side_tab = 0
    a.docs[0].move_to(Pos(0, 0))
    frames(a, t)
    t.send_bytes("\x1bf")
    frames(a, t)
    assert a.side_tab == 0
    assert a.docs[0].cur.col > 0
    # in a terminal tab: not the search
    a.focus = "term"
    frames(a, t)
    t.send("alt+f")
    frames(a, t)
    assert a.side_tab == 0
    # the palette
    a.focus = "main"
    t.send("alt+x")
    frames(a, t)
    t.send_text("search the project")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    assert a.side_tab == 3
    # Alt+L and Alt+H go round Files, Changed (no repository) and Search
    t.send("alt+l")
    frames(a, t)
    assert a.side_tab == 0
    t.send("alt+l")
    frames(a, t)
    assert a.side_tab == 1
    t.send("alt+h")
    frames(a, t)
    t.send("alt+h")
    frames(a, t)
    assert a.side_tab == 3

def test_search_tab_saved() throws ValueError:
    """The Search tab and its query are kept in the state file, its tab
    saved as the Files tab for a patedit without it; a state file
    without them reads as before.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "alpha\n")])
    var a = editor(root)
    var t = headless(100, 30)
    frames(a, t)
    a.run("search", t)
    t.send_text("alp")
    assert __done(a, t)
    a.save_state()
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    assert jint_or(jfield(st, "side_tab"), -1) == 0
    assert jbool_or(jfield(st, "search"), false)
    assert jstr_or(jfield(st, "search_query"), "") == "alp"
    var b = editor(root)
    b.load_state()
    assert b.side_tab == 3
    assert b.search_query == "alp"
    var t2 = headless(100, 30)
    assert __done(b, t2)
    assert len(b.search_hits) == 1
    # a state file of a patedit without the Search tab
    write_file(state_of(root) + "/state.json", "{\"version\": 1, \"side_tab\": 1}\n")
    var c = editor(root)
    c.load_state()
    assert c.side_tab == 1
    assert c.search_query == ""
