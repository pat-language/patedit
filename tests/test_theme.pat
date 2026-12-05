"""Themes: the table, the default derived from the project's path, the
palette's live preview (Enter keeps, Esc goes back), the theme kept in
the project's state, the colors reaching the screen; the project's name
in the status bar."""

from std.fs import read_file
from patty.term import headless
from patedit.theme import all_themes, default_theme, theme_named
from patedit.themes import theme_rows
from util import scratch, editor, frames, state_of

def test_theme_table():
    """Every row of the table parses: more than 30 themes, distinct names,
    dark and light ones."""
    var ts = all_themes()
    assert len(ts) == len(theme_rows())
    assert len(ts) >= 30
    var names: set[str] = set()
    var dark = 0
    for th in ts:
        assert not names.contains(th.name)
        names.add(th.name)
        assert len(th.syntax) == 10
        assert len(th.ansi) == 16
        assert len(th.scheme()) == 18
        if th.dark:
            dark += 1
    assert dark >= 15
    assert len(ts) - dark >= 10
    assert theme_named("Dracula").is_some()
    assert theme_named("Solarized Light").is_some()
    assert theme_named("no such theme").is_none()

def test_default_theme_from_path():
    """A project without a chosen theme gets a dark one picked by a hash of
    its path: the same path the same theme, different paths spread over
    the themes."""
    var seen: set[str] = set()
    for i in range(40):
        var p = f"/home/someone/projects/p{i}"
        var th = default_theme(p)
        assert th.dark
        assert default_theme(p).name == th.name
        seen.add(th.name)
    print(f"{len(seen)} themes for 40 paths")
    assert len(seen) >= 10

def test_status_bar_project_name():
    """The status bar starts with the project's name on the theme's accent."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    var t = headless(80, 20)
    frames(a, t)
    var parts = root.split("/")
    var name = parts[len(parts) - 1]
    var last = t.screen().split("\n")[19]
    print(last)
    assert last.starts_with(" " + name + " ")
    assert t.style_at(1, 19).bg == a.theme.accent
    assert a.theme.name == default_theme(root).name
    # the name stays when the window is narrow
    t.resize(30, 20)
    frames(a, t)
    assert t.screen().split("\n")[19].starts_with(" " + name.byte_slice(0, 20))

def test_choose_theme_preview_keep_revert() throws ValueError:
    """Alt+X > Color theme lists the themes; moving through the list shows
    each at once; Esc goes back to the theme before; Enter keeps the one
    selected, saved with the project's state and restored on reopening.
    The screen's colors, the highlighting and the terminal scheme follow."""
    var root = scratch([("a.pat", "def f():\n    return 1\n")])
    var a = editor(root)
    var t = headless(100, 30)
    frames(a, t)
    a.open_file("a.pat")
    a.focus = "main"
    frames(a, t)
    var first = a.theme.name
    assert t.colors == a.theme.scheme()
    t.send("alt+x")
    t.send_text("color theme")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    assert a.palette.open
    assert a.palette.mode == "themes"
    assert t.screen().contains("Color theme")
    assert a.palette.selected() == first
    # down or up: the theme next to the first
    var key = "up" if a.palette.sel == len(a.palette.values) - 1 else "down"
    t.send(key)
    frames(a, t)
    var second = a.theme.name
    assert second != first
    assert t.colors == a.theme.scheme()
    t.send("esc")
    frames(a, t)
    assert not a.palette.open
    assert a.theme.name == first
    assert t.colors == a.theme.scheme()
    # choose Dracula by typing, Enter keeps it
    a.run("choose_theme", t)
    frames(a, t)
    t.send_text("dracula")
    frames(a, t)
    assert a.theme.name == "Dracula"
    t.send("enter")
    frames(a, t)
    assert not a.palette.open
    assert a.theme.name == "Dracula"
    assert a.theme_chosen
    var st = read_file(state_of(root) + "/state.json").unwrap_or("")
    assert st.contains("\"theme\": \"Dracula\"")
    # the keyword `def` in Dracula's pink, the background Dracula's
    var r = a.main_rect
    frames(a, t)
    assert t.style_at(r.x + 3, r.y).fg == a.theme.syntax[0]
    assert t.colors[1] == a.theme.bg
    # reopened: the chosen theme comes back
    var b = editor(root)
    b.load_state()
    assert b.theme.name == "Dracula"
    var c = editor(root)
    c.load_theme()
    assert c.theme.name == "Dracula"
