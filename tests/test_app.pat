"""The editor headless: panes and tabs, editing and saving, the mouse."""

from std.fs import read_file, write_file
from std.process import run_process, set_env
from std.time import perf_counter
from patty.term import headless
from patedit.doc import Pos
from patedit.watcher import watch_scan
from patedit.opener import open_serve
from patedit.files import mkdir_p
from util import scratch, editor, frames

def test_three_panes_with_tabs():
    """The sidebar's tree, the main pane's tabs, the bottom pane's tabs
    and the status bar all show."""
    var root = scratch(
        [("a.pat", "def f():\n    return 1\n"), ("src/b.rs", "fn main() {}\n"), ("notes.txt", "hello\n")],
    )
    var a = editor(root)
    a.default_terms()
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("a.pat")
    frames(a, t)
    var s = t.screen()
    print(s)
    assert s.contains(" 1 ")
    assert s.contains("Files")
    assert s.contains("▸ src")
    assert s.contains("a.pat")
    assert s.contains("def f():")
    assert s.contains("agent")
    assert s.contains("shell")
    assert s.contains("FOLLOW")

def test_edit_keys_save_unicode():
    """Typing, Shift+arrows, Ctrl+X/V, Ctrl+Z/Y and Ctrl+S through the key
    table; a wide character and an emoji are one step each."""
    var root = scratch([("a.txt", "hello\nworld\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("a.txt")
    a.focus = "main"
    frames(a, t)
    t.send("end")
    t.send_text(" 日本🎉")
    frames(a, t)
    assert a.docs[0].line(0) == "hello 日本🎉"
    assert t.screen().contains("hello 日本🎉")
    assert t.screen().contains("a.txt ●")
    t.send("left")
    t.send("shift+left")
    frames(a, t)
    assert a.docs[0].selected_text() == "本"
    t.send("ctrl+x")
    frames(a, t)
    assert a.docs[0].line(0) == "hello 日🎉"
    t.send("down")
    t.send("end")
    t.send("ctrl+v")
    frames(a, t)
    assert a.docs[0].line(1) == "world本"
    t.send("ctrl+z")
    frames(a, t)
    assert a.docs[0].line(1) == "world"
    t.send("ctrl+y")
    frames(a, t)
    assert a.docs[0].line(1) == "world本"
    t.send("ctrl+s")
    frames(a, t)
    assert read_file(root + "/a.txt").unwrap_or("") == "hello 日🎉\nworld本\n"
    assert not a.docs[0].dirty()
    assert t.screen().contains("saved a.txt")

def test_mouse_place_and_drag_select():
    """A click places the cursor, a drag selects and its release copies
    (Ctrl+C copies again), the wheel scrolls."""
    var lines: list[str] = []
    for i in range(100):
        lines.append(f"line number {i}")
    var root = scratch([("m.txt", "\n".join(lines))])
    var a = editor(root)
    var t = headless(80, 24)
    a.term_visible = false
    frames(a, t)
    a.open_file("m.txt")
    frames(a, t)
    var r = a.main_rect
    # the gutter is 5 cells: a mark, three digits, a space
    t.send_mouse("press", "left", r.x + 5 + 5, r.y + 2)
    frames(a, t)
    assert a.docs[0].cur.same(Pos(2, 5))
    t.send_mouse("drag", "left", r.x + 5 + 11, r.y + 3)
    t.send_mouse("release", "left", r.x + 5 + 11, r.y + 3)
    frames(a, t)
    assert a.docs[0].selected_text() == "number 2\nline number"
    # the release copied it (to the outer terminal too: OSC 52)
    assert a.clipboard == "number 2\nline number"
    t.flush()
    assert t.take_output().contains("\x1b]52;c;")
    a.clipboard = ""
    t.send("ctrl+c")
    frames(a, t)
    assert a.clipboard == "number 2\nline number"
    t.send_mouse("press", "wheel_down", r.x + 10, r.y + 5)
    frames(a, t)
    assert a.docs[0].scroll_y == 3
    assert t.screen().contains(" 4 line number 3")

def test_drag_resize_and_hide():
    """The sidebar's border drags; Alt+S hides and shows it; Alt+J the
    bottom pane; the bottom border drags too."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    a.default_terms()
    var t = headless(80, 24)
    frames(a, t)
    var w0 = a.side_w
    t.send_mouse("press", "left", w0, 5)
    t.send_mouse("drag", "left", w0 + 10, 5)
    t.send_mouse("release", "left", w0 + 10, 5)
    frames(a, t)
    assert a.side_w == w0 + 10
    t.send("alt+s")
    frames(a, t, 2)
    assert not a.side_visible
    assert not t.screen().contains("Files")
    t.send("alt+s")
    frames(a, t, 2)
    assert a.side_visible
    assert t.screen().contains("Files")
    var th = a.term_h
    var border = 23 - th - 1
    t.send_mouse("press", "left", 60, border)
    t.send_mouse("release", "left", 60, border - 4)
    frames(a, t)
    assert a.term_h == th + 4
    t.send("alt+j")
    frames(a, t, 2)
    assert not a.term_visible
    assert not t.screen().contains("agent ×")
    t.send("alt+3")
    frames(a, t, 2)
    assert a.term_visible
    assert a.focus == "term"

def test_palette_and_find():
    """Ctrl+P finds a file by letters in order; Alt+X runs a command; Ctrl+F
    searches; Ctrl+G goes to a line."""
    var root = scratch([("src/alpha_beta.pat", "one\ntwo\nthree two\n"), ("zeta.txt", "z\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.focus = "main"
    t.send("ctrl+p")
    frames(a, t)
    assert a.palette.open
    t.send_text("albe")
    frames(a, t)
    assert t.screen().contains("src/alpha_beta.pat")
    assert not t.screen().contains("zeta.txt")
    t.send("enter")
    frames(a, t)
    assert not a.palette.open
    assert a.docs[a.active].name == "src/alpha_beta.pat"
    t.send("ctrl+f")
    frames(a, t)
    t.send_text("two")
    frames(a, t)
    assert a.docs[a.active].cur.same(Pos(1, 3))
    assert t.screen().contains("Find:")
    assert t.screen().contains("2 match(es)")
    t.send("enter")
    frames(a, t)
    assert a.docs[a.active].cur.same(Pos(2, 9))
    t.send("esc")
    frames(a, t)
    assert not a.find_open
    t.send("ctrl+g")
    frames(a, t)
    t.send_text("1")
    t.send("enter")
    frames(a, t)
    assert a.docs[a.active].cur.line == 0
    t.send("alt+x")
    frames(a, t)
    t.send_text("hide term")
    frames(a, t)
    assert t.screen().contains("Show/hide terminals")
    t.send("enter")
    frames(a, t)
    assert not a.term_visible

def test_highlighting():
    """Rust through tree-sitter, pat through the lexer: keywords, strings,
    comments get their colors."""
    var root = scratch(
        [("m.rs", "fn main() {\n    let s = \"hi\"; // note\n}\n"), ("p.pat", "def f():\n    \"\"\"Doc\n    more.\"\"\"\n    return 1  # c\n")],
    )
    var a = editor(root)
    var t = headless(80, 24)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file("m.rs")
    frames(a, t, 2)
    var r = a.main_rect
    var gw = 3
    assert a.docs[0].hl_native
    var kw = t.style_at(r.x + gw, r.y).fg
    var plain = t.style_at(r.x + gw + 2, r.y).fg
    assert kw != plain
    assert t.style_at(r.x + gw + 12, r.y + 1).fg != plain
    var com = t.style_at(r.x + gw + 20, r.y + 1)
    assert com.attrs != 0
    a.open_file("p.pat")
    frames(a, t, 2)
    assert not a.docs[1].hl_native
    var kw2 = t.style_at(r.x + gw, r.y).fg
    assert kw2 == kw
    # the docstring's second line is still a string
    var str_c = t.style_at(r.x + gw + 4, r.y + 2).fg
    assert str_c != plain
    assert t.style_at(r.x + gw + 4, r.y + 3).fg == kw

def test_big_file_opens_and_scrolls():
    """A 10 MB file opens, scrolls to its end and takes an edit there
    quickly."""
    var parts: list[str] = []
    for i in range(180000):
        parts.append(f"    let value_{i} = compute(value_{i - 1}, {i});")
    var text = "\n".join(parts)
    assert text.byte_len() > 9000000
    var root = scratch([("big.rs", text)])
    var a = editor(root)
    var t = headless(120, 40)
    frames(a, t)
    var t0 = perf_counter()
    a.open_file("big.rs")
    frames(a, t)
    var t1 = perf_counter()
    a.focus = "main"
    t.send("ctrl+end")
    frames(a, t)
    t.send_text("x")
    frames(a, t)
    for i in range(20):
        t.send("pageup")
        frames(a, t)
    var t2 = perf_counter()
    print(f"open {t1 - t0:.3f}s, end+edit+20 pages {t2 - t1:.3f}s")
    assert a.docs[0].line(179999).ends_with("179999);x")
    assert t.screen().contains("value_179")
    assert t1 - t0 < 5.0
    assert t2 - t1 < 5.0

def test_binary_files_open_with_the_system_application():
    """Enter or a double click on a PDF, an office file or any binary file
    hands it to the system's application; a single click shows its
    read-only preview tab and starts nothing."""
    var root = scratch([("notes.txt", "hello\n")])
    run_process(["sh", "-c", "printf '%%PDF-1.4\\000\\001' > " + root + "/slides.pdf"])
    write_file(root + "/opener.sh", "#!/bin/sh\necho \"$1\" >> " + root + "/opened.log\n")
    run_process(["chmod", "+x", root + "/opener.sh"])
    var a = editor(root)
    set_env("PATEDIT_OPENER", root + "/opener.sh")
    var t = headless(80, 24)
    frames(a, t)
    # a single click: the preview tab, nothing started
    var i = a.open_file("slides.pdf", preview = true)
    assert i >= 0
    frames(a, t)
    assert t.screen().contains("binary file")
    assert read_file(root + "/opened.log").is_err()
    # Enter or a double click: the system's application, no new tab
    var n = len(a.docs)
    assert a.open_file("slides.pdf") == -1
    assert len(a.docs) == n
    assert read_file(root + "/opened.log").unwrap() == root + "/slides.pdf\n"
    assert a.message.contains("opened slides.pdf")
    # a text file still opens in the editor
    assert a.open_file("notes.txt") >= 0
    assert read_file(root + "/opened.log").unwrap() == root + "/slides.pdf\n"
    # an opener that fails says so
    set_env("PATEDIT_OPENER", "false")
    assert a.open_file("slides.pdf") == -1
    assert a.message.contains("cannot open slides.pdf")

def test_binary_files_over_ssh_open_on_the_users_machine():
    """Over ssh, with the `--open-server` socket forwarded, a binary file
    (and a web address) goes through it and opens on the user's machine;
    a socket nobody answers on is reported."""
    var root = scratch([("notes.txt", "hello\n")])
    run_process(["sh", "-c", "printf '%%PDF-1.4\\000\\001' > " + root + "/deck.pptx"])
    write_file(root + "/opener.sh", "#!/bin/sh\necho \"$1\" >> " + root + "/opened.log\n")
    run_process(["chmod", "+x", root + "/opener.sh"])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    # the server, here, opens with the recording opener
    set_env("PATEDIT_OPENER", root + "/opener.sh")
    var sock = root + "/open.sock"
    # four connections: the probe of the second call, the file, the two
    # addresses
    assert open_serve(sock, 4) == ""
    assert open_serve(sock, 4).contains("already listens")
    set_env("PATEDIT_OPEN_SOCKET", sock)
    set_env("SSH_CONNECTION", "10.0.0.1 50000 10.0.0.2 22")
    assert a.open_file("deck.pptx") == -1
    assert a.message.contains("opened deck.pptx on your machine")
    var got = read_file(root + "/opened.log").unwrap().trim()
    assert got.contains("/patedit-open/")
    assert got.ends_with("/deck.pptx")
    assert read_file(got).unwrap_or("") == read_file(root + "/deck.pptx").unwrap_or("x")
    # a web address goes the same way; anything else is refused there
    a.open_external("https://example.org/", "https://example.org/")
    assert read_file(root + "/opened.log").unwrap().contains("https://example.org/")
    a.open_external("ftp://example.org/", "ftp://example.org/")
    assert a.message.contains("only http, https and mailto")
    # a socket left without its server
    write_file(root + "/stale.sock", "")
    set_env("PATEDIT_OPEN_SOCKET", root + "/stale.sock")
    assert a.open_file("deck.pptx") == -1
    assert a.message.contains("cannot open deck.pptx on your machine")

def test_new_file_and_folder_and_empty_folders():
    """New file and New folder prompt in the palette, under the tree's
    selected folder, make their parents and show in the tree; an empty
    folder (made here or outside) shows in the tree."""
    var root = scratch([("src/a.txt", "a\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.build_tree()
    for k in range(len(a.tree_rows)):
        if a.tree_rows[k].path == "src":
            a.tree_sel = k
    a.run("new_file", t)
    assert a.palette.open and a.palette.mode == "new_file"
    assert a.palette.query == "src/"
    a.palette.close()
    # a file with a new parent: made, opened, shown
    assert a.make_path("src/lib/b.pat", false)
    assert read_file(root + "/src/lib/b.pat").unwrap_or("x") == ""
    assert a.docs[a.active].name == "src/lib/b.pat"
    frames(a, t)
    var s = t.screen()
    print(s)
    assert s.contains("lib")
    assert s.contains("b.pat")
    # a folder: empty, shown and selected
    assert a.make_path("docs/drafts/", true)
    frames(a, t)
    assert t.screen().contains("drafts")
    assert a.tree_rows[a.tree_sel].path == "docs/drafts"
    a.run("new_folder", t)
    assert a.palette.query == "docs/drafts/"
    a.palette.close()
    # refused: outside the project, already there, nothing typed
    assert not a.make_path("../x", false)
    assert a.message.contains("not a path inside the project")
    assert not a.make_path("src/a.txt", false)
    assert a.message.contains("already exists")
    assert not a.make_path("  ", true)
    # an empty folder made outside patedit shows once the watcher sees it
    mkdir_p(root + "/outside")
    watch_scan()
    frames(a, t, 2)
    assert t.screen().contains("outside")

def test_option_arrows_move_by_word():
    """Option+Left/Right move by word in the editor, whether the terminal
    sends them as Alt+arrows or as Esc b / Esc f (macOS terminals'
    default)."""
    var root = scratch([("a.txt", "one two three\n")])
    var a = editor(root)
    var t = headless(80, 24)
    frames(a, t)
    a.open_file("a.txt")
    a.focus = "main"
    frames(a, t)
    a.docs[a.active].cur = Pos(0, 13)
    a.docs[a.active].anchor = Pos(0, 13)
    t.send_bytes("\x1bb")
    frames(a, t)
    assert a.docs[a.active].cur == Pos(0, 8)
    t.send_bytes("\x1b[1;3D")
    frames(a, t)
    assert a.docs[a.active].cur == Pos(0, 4)
    t.send_bytes("\x1bf")
    frames(a, t)
    assert a.docs[a.active].cur.col > 4
    assert a.docs[a.active].text() == "one two three\n"
