"""Themes: the table, the default derived from the project's path, the
palette's live preview (Enter keeps, Esc goes back), the theme kept in
the project's state, the colors reaching the screen; the project's name
in the status bar."""

from std.fs import read_file, write_file
from patty.term import headless
from patedit.theme import (
    all_themes,
    default_theme,
    theme_named,
    parse_theme,
    parse_user_themes,
    merge_themes,
    themes_file,
    theme_row,
    load_themes,
)
from patedit.files import mkdir_p
from patedit.themes import theme_rows
from patty.style import rgb
from util import scratch, editor, frames, state_of, sandbox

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

def test_every_row_has_40_colors():
    """Every built-in row parses into 7 interface, 10 syntax and 16
    terminal colors, its group is dark, light or dim, and writing it back
    gives the row; each group has themes."""
    var groups: dict[str, int] = {}
    for r in theme_rows():
        var th = parse_theme(r).unwrap()
        assert th.group == "dark" or th.group == "light" or th.group == "dim"
        assert th.dark == (th.group == "dark")
        assert len(th.syntax) + len(th.ansi) == 26
        assert len(r.split("|")[2].trim().split(" ")) == 7
        assert theme_row(th) == r
        groups[th.group] = groups.get(th.group).unwrap_or(0) + 1
    print(groups)
    assert groups["dark"] >= 30
    assert groups["light"] >= 15
    assert groups["dim"] >= 4

def test_user_theme_rows():
    """A user's file: a comment and blank lines skipped, a malformed row
    reported with its line number, a row of a built-in's name replacing
    it in place, a new one added after the built-in ones; both marked."""
    var drac = theme_row(theme_named("Dracula").unwrap()).replace("282a36", "101010")
    var mine = theme_row(theme_named("Nord").unwrap()).replace("Nord|", "Mine|")
    var text = (
        "# my themes\n\n"
        + drac
        + "\nBroken|dark|000000\n"
        + mine
        + "\n"
        + mine.replace("Mine|dark|", "Bad|grey|")
        + "\n"
    )
    var got = parse_user_themes(text)
    assert got[1] == [4, 6]
    assert len(got[0]) == 2
    var ts = merge_themes(all_themes(), got[0])
    assert len(ts) == len(all_themes()) + 1
    assert ts[0].name == "Dracula" and ts[0].user and ts[0].bg == rgb(16, 16, 16)
    assert ts[len(ts) - 1].name == "Mine" and ts[len(ts) - 1].user
    assert not ts[1].user

def test_user_theme_file_in_editor():
    """The file under $XDG_CONFIG_HOME is read at start: a malformed line
    is said once in the status bar, the editor starts; the palette marks
    the user's themes with `*` and the file is read again when it opens."""
    var root = scratch([("a.txt", "x\n")])
    sandbox()
    var path = themes_file()
    assert path.ends_with("/config/patedit/themes")
    var parts = path.split("/")
    mkdir_p("/".join(parts[0:len(parts) - 1]))
    var mine = theme_row(theme_named("Nord").unwrap()).replace("Nord|", "Mine|")
    write_file(path, "# mine\n" + mine + "\nnot a row\n")
    var a = editor(root)
    var t = headless(120, 20)
    frames(a, t)
    var last = t.screen().split("\n")[19]
    print(last)
    assert last.contains("line 3 skipped")
    assert a.set_theme("Mine", false)
    a.run("choose_theme", t)
    frames(a, t)
    assert t.screen().contains("Mine *")
    # added while running: listed when the palette opens again
    write_file(path, mine + "\n" + mine.replace("Mine|", "Other|") + "\n")
    t.send("esc")
    frames(a, t)
    a.run("choose_theme", t)
    frames(a, t)
    t.send_text("other")
    frames(a, t)
    assert t.screen().contains("Other *")
    assert a.theme.name == "Other"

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

def test_default_theme_is_stable():
    """A project keeps the default theme it had before themes were added:
    these paths gave these themes with the 22 dark themes of the first
    table, and still do."""
    var want = [
        ("/home/someone/projects/p0", "GitHub Dark"),
        ("/home/someone/projects/p1", "Material"),
        ("/Users/me/devel/pat", "Ayu Dark"),
        ("/srv/work/app", "Tokyo Night Moon"),
        ("", "Catppuccin Frappe"),
    ]
    for w in want:
        assert default_theme(w[0]).name == w[1], w[0]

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
