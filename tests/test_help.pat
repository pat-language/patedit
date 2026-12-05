"""The help screen: generated from the key table (every binding listed,
with a description), F1 or Alt+? or the palette opens it, typing
filters, two columns when wide, Esc closes; the status bar's F1 hint."""

from patty.term import headless
from patedit.keys import bindings, help_title, key_label
from patedit.help import help_lines
from util import scratch, editor, frames

def test_every_binding_is_listed():
    """Each binding of the table the editor dispatches on has a
    description and shows in its group with its key; the AZERTY aliases
    are there."""
    var lines = help_lines()
    for b in bindings():
        var title = help_title(b.command)
        if title == "":
            print("no description: " + b.command)
        assert title != ""
        var found = false
        for l in lines:
            if l.context == b.context and l.text == title and (" / " + l.key + " / ").contains(" / " + key_label(b.key) + " / "):
                found = true
        if not found:
            print("not listed: " + b.context + " " + b.key + " " + b.command)
        assert found
    var all = ""
    for l in lines:
        all = all + l.key + " " + l.text + "\n"
    assert all.contains("Alt+&")
    assert all.contains("Alt+é")
    assert all.contains("F1")
    assert all.contains("Ctrl+Shift+V")

def test_help_screen():
    """F1 opens the help over the screen (two columns on a wide one);
    typing filters it; Esc closes; Alt+? and the palette open it too; the
    status bar always says F1 help."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    var t = headless(140, 40)
    frames(a, t)
    assert t.screen().split("\n")[39].contains("F1 help")
    t.send("f1")
    frames(a, t)
    var s = t.screen()
    print(s)
    assert a.help.open
    assert s.contains("Keyboard shortcuts")
    assert s.contains("Anywhere (reserved")
    assert s.contains("Alt+1 / Alt+&")
    # two columns: text right of the middle
    var right = false
    for row in s.split("\n"):
        if row.contains("Focus sidebar") and row.byte_len() > 100 and row.byte_slice(75, 100).trim() != "":
            right = true
    assert right
    t.send_text("push")
    frames(a, t)
    s = t.screen()
    print(s)
    assert s.contains("Sidebar: Git")
    assert s.contains("Git: push")
    assert not s.contains("Toggle line comment")
    t.send("esc")
    frames(a, t)
    assert not a.help.open
    t.send_bytes("\x1b?")
    frames(a, t)
    assert a.help.open
    t.send("f1")
    frames(a, t)
    assert not a.help.open
    a.run("palette_commands", t)
    frames(a, t)
    t.send_text("keyboard shortcuts")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    assert a.help.open
    t.send("esc")
    frames(a, t)
    # a narrow screen keeps the hint after the project's name
    t.resize(40, 20)
    frames(a, t)
    assert t.screen().split("\n")[19].contains("F1 help")
