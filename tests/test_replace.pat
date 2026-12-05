"""Replace in the find bar: Alt+R opens it with the replace field, Tab
moves between the fields, Enter replaces the match and selects the next,
Alt+Enter (or the All button) replaces every match; each is one undo
step; the find bar's rule for case holds."""

from patty.term import headless
from patedit.doc import Pos, new_doc
from patedit.matcher import matcher
from util import scratch, editor, frames

def test_replace_matches_one_undo_step():
    """Every match of a document replaced at once, beyond ASCII too, then
    undone and redone as one step; a query with a capital keeps the
    case."""
    var d = new_doc(1, "", "t", "é two é Two\nno\ntwo two\n")
    d.move_to(Pos(1, 1))
    assert d.replace_matches(matcher("two"), "deux") == 4
    assert d.text() == "é deux é deux\nno\ndeux deux\n"
    assert d.cur.same(Pos(1, 1))
    assert d.undo()
    assert d.text() == "é two é Two\nno\ntwo two\n"
    assert d.cur.same(Pos(1, 1))
    assert d.redo()
    assert d.text() == "é deux é deux\nno\ndeux deux\n"
    assert d.undo()
    assert d.replace_matches(matcher("Two"), "2") == 1
    assert d.text() == "é two é 2\nno\ntwo two\n"
    assert d.replace_matches(matcher("zzz"), "2") == 0
    # the match grows into the replacement: each original match once
    var e = new_doc(2, "", "u", "aa a\n")
    assert e.replace_matches(matcher("a"), "aa") == 3
    assert e.text() == "aaaa aa\n"

def test_replace_in_the_find_bar():
    """Alt+R, a query, Tab, a replacement: Enter replaces the selected
    match and selects the next, Alt+Enter replaces the rest; the status
    bar counts them; Esc then Ctrl+Z undoes each in one step."""
    var root = scratch([("r.txt", "one two\ntwo three TWO\nfour two\n")])
    var a = editor(root)
    var t = headless(100, 24)
    a.term_visible = false
    frames(a, t)
    a.open_file("r.txt")
    a.focus = "main"
    frames(a, t)
    t.send("alt+r")
    frames(a, t)
    assert a.find_open and a.replace_open
    assert a.find_field == 0
    assert t.screen().contains("Replace:")
    t.send_text("two")
    frames(a, t)
    # typing selected the first match; Tab goes to the replace field
    assert a.docs[0].selected_text() == "two"
    assert a.docs[0].sel_range()[0].same(Pos(0, 4))
    assert t.screen().contains("4 match(es)")
    t.send("tab")
    frames(a, t)
    assert a.find_field == 1
    t.send_text("2")
    frames(a, t)
    assert a.replace_text == "2"
    assert a.find_query == "two"
    t.send("enter")
    frames(a, t)
    assert a.docs[0].line(0) == "one 2"
    assert a.docs[0].sel_range()[0].same(Pos(1, 0))
    assert a.docs[0].selected_text() == "two"
    t.send("enter")
    frames(a, t)
    assert a.docs[0].line(1) == "2 three TWO"
    assert a.docs[0].selected_text() == "TWO"
    # replace all: the two left
    t.send("alt+enter")
    frames(a, t)
    assert a.docs[0].text() == "one 2\n2 three 2\nfour 2\n"
    assert t.screen().contains("replaced 2 match(es)")
    assert t.screen().contains("0 match(es)")
    t.send("esc")
    frames(a, t)
    assert not a.find_open
    t.send("ctrl+z")
    frames(a, t)
    assert a.docs[0].text() == "one 2\n2 three TWO\nfour two\n"
    t.send("ctrl+z")
    frames(a, t)
    assert a.docs[0].text() == "one 2\ntwo three TWO\nfour two\n"
    t.send("ctrl+z")
    frames(a, t)
    assert a.docs[0].text() == "one two\ntwo three TWO\nfour two\n"
    t.send("ctrl+y")
    frames(a, t)
    assert a.docs[0].text() == "one 2\ntwo three TWO\nfour two\n"

def test_replace_case_tab_and_button():
    """A query with a capital replaces only that case; Alt+R with a query
    focuses the replace field, Tab and Shift+Tab move back and forth, the
    All button replaces; the palette's entry opens the bar."""
    var root = scratch([("c.txt", "Name name NAME\nName\n")])
    var a = editor(root)
    var t = headless(100, 24)
    a.term_visible = false
    frames(a, t)
    a.open_file("c.txt")
    a.focus = "main"
    frames(a, t)
    t.send("ctrl+f")
    frames(a, t)
    t.send_text("Name")
    frames(a, t)
    assert t.screen().contains("2 match(es)")
    assert not a.replace_open
    # Alt+R from the find bar: the replace field, focused
    t.send("alt+r")
    frames(a, t)
    assert a.replace_open and a.find_field == 1
    t.send("shift+tab")
    frames(a, t)
    assert a.find_field == 0
    t.send("tab")
    frames(a, t)
    t.send_text("Who")
    frames(a, t)
    assert a.replace_text == "Who"
    # the All button, on the bar's second row
    var rows = t.screen().split("\n")
    var y = -1
    var x = -1
    for k in range(len(rows)):
        var c = rows[k].find("[ All ]")
        if c >= 0:
            y = k
            x = len(rows[k].byte_slice(0, c)) + 2
    assert y >= 0
    t.send_mouse("press", "left", x, y)
    t.send_mouse("release", "left", x, y)
    frames(a, t)
    assert a.docs[0].text() == "Who name NAME\nWho\n"
    assert t.screen().contains("replaced 2 match(es)")
    t.send("esc")
    frames(a, t)
    assert not a.find_open
    # the palette's entry
    t.send("alt+x")
    frames(a, t)
    t.send_text("find and replace")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    assert a.find_open and a.replace_open
    assert a.find_field == 1
