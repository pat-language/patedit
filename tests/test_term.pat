"""Embedded terminals: a shell's echo round trip, resizing, key routing
(reserved keys stay with patedit, the rest reach the program), mouse
reports, the key encodings."""

from std.time import perf_counter
from patty.term import headless, Terminal
from patedit.app import App
from patty.input import Event, Parser, key_event, SHIFT, ALT, CTRL
from patedit.termtab import encode_key, encode_mouse
from patedit.proto import (
    MODE_APP_CURSOR,
    MODE_SGR_MOUSE,
    MODE_MOUSE_CLICK,
    MODE_MOUSE_DRAG,
    MODE_KITTY_DISAMBIGUATE,
)
from util import scratch, editor, frames, wait_screen, sleep_ms

def test_shell_echo_round_trip():
    """Keys typed in the focused terminal reach the shell; its output
    shows in the pane."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo round-$((40+2))-trip")
    t.send("enter")
    assert wait_screen(a, t, "round-42-trip")
    assert t.screen().contains("echo round-$((40+2))-trip")
    a.close_terms()

def test_resize_reaches_the_program():
    """The emulator and the pty take the pane's size: `stty size` in the
    shell answers it, and again after the screen is resized."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    a.side_visible = false
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t, 2)
    var rows = a.term_rect.h
    t.send_text("stty size")
    t.send("enter")
    assert wait_screen(a, t, f"{rows} 100")
    t.resize(90, 30)
    frames(a, t, 2)
    t.send_text("clear; stty size")
    t.send("enter")
    assert wait_screen(a, t, f"{a.term_rect.h} 90")
    a.close_terms()

def test_key_routing():
    """While a terminal has the focus, Ctrl+S, Ctrl+P, letters and arrows
    go to the program, a Cmd key does not; Alt+2 (reserved) moves the
    focus to the editor, whose keys then edit the file (a Cmd key types
    nothing there either)."""
    var root = scratch([("a.txt", "abc\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.open_file("a.txt")
    a.docs[0].insert("edited ")
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    # od shows the bytes the program gets
    # flow control off, as Linux's pty has it on: Ctrl+S then reaches
    # the program instead of pausing the output
    t.send_text("stty -ixon; od -c")
    t.send("enter")
    frames(a, t)
    sleep_ms(200)
    t.send("ctrl+s")
    t.send("ctrl+p")
    # a Cmd key is the Mac's command: the program gets nothing (it got
    # "x" when the pane dropped the Cmd)
    t.send("super+x")
    t.send("x")
    t.send("up")
    t.send("enter")
    t.send("ctrl+d")
    assert wait_screen(a, t, "023 020   x 033   [   A")
    assert a.docs[0].dirty()
    t.send("alt+2")
    frames(a, t)
    assert a.focus == "main"
    t.send("x")
    t.send("super+x")
    frames(a, t)
    assert a.docs[0].line(0) == "edited xabc"
    t.send("alt+3")
    frames(a, t)
    assert a.focus == "term"
    t.send("alt+x")
    frames(a, t)
    assert a.palette.open
    assert t.screen().contains("Commands")
    t.send("esc")
    frames(a, t)
    assert not a.palette.open
    a.close_terms()

def test_azerty_digit_row_focuses_the_panes():
    """On a French keyboard Option+1/2/3 (Option as Alt) sends ESC & / ESC é
    / ESC ": the same panes as Alt+1/2/3."""
    var root = scratch([("a.txt", "abc\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.open_file("a.txt")
    t.send_bytes("\x1b&")
    frames(a, t)
    assert a.focus == "side"
    t.send_bytes("\x1bé")
    frames(a, t)
    assert a.focus == "main"
    t.send_bytes("\x1b\"")
    frames(a, t)
    assert a.focus == "term"

def test_mouse_reports_to_the_program():
    """A program that turns on SGR mouse reports gets clicks in its own
    coordinates."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    a.side_visible = false
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("printf '\\033[?1000h\\033[?1006h'; od -c")
    t.send("enter")
    frames(a, t)
    sleep_ms(300)
    frames(a, t)
    var r = a.term_rect
    t.send_mouse("press", "left", r.x + 4, r.y + 2)
    t.send_mouse("release", "left", r.x + 4, r.y + 2)
    frames(a, t)
    t.send("enter")
    t.send("ctrl+d")
    assert wait_screen(a, t, "[   <   0   ;   5   ;   3   M")
    a.close_terms()

def test_encodings():
    """Keys and mouse events as a legacy terminal sends them."""
    assert encode_key(key_event("a", 0, "a"), 0) == "a"
    assert encode_key(key_event("c", CTRL), 0) == "\x03"
    assert encode_key(key_event("x", ALT), 0) == "\x1bx"
    assert encode_key(key_event("up"), 0) == "\x1b[A"
    assert encode_key(key_event("up"), MODE_APP_CURSOR) == "\x1bOA"
    assert encode_key(key_event("left", CTRL), 0) == "\x1b[1;5D"
    assert encode_key(key_event("tab", SHIFT), 0) == "\x1b[Z"
    assert encode_key(key_event("backspace"), 0) == ""
    assert encode_key(key_event("f5"), 0) == "\x1b[15~"
    assert encode_key(key_event("delete", SHIFT), 0) == "\x1b[3;2~"
    assert encode_key(key_event("space", CTRL), 0) == "<NUL>"
    assert encode_key(key_event("enter", SHIFT), 0) == "\x1b\r"
    var m = Event("mouse", x = 0, y = 0, button = "left", action = "press")
    assert encode_mouse(m, 4, 2, MODE_MOUSE_CLICK | MODE_SGR_MOUSE) == "\x1b[<0;5;3M"
    var rel = Event("mouse", button = "left", action = "release")
    assert encode_mouse(rel, 4, 2, MODE_MOUSE_CLICK | MODE_SGR_MOUSE) == "\x1b[<0;5;3m"
    var drag = Event("mouse", button = "left", action = "drag")
    assert encode_mouse(drag, 1, 1, MODE_MOUSE_CLICK | MODE_SGR_MOUSE) == ""
    assert encode_mouse(drag, 1, 1, MODE_MOUSE_DRAG | MODE_SGR_MOUSE) == "\x1b[<32;2;2M"
    assert encode_mouse(m, 0, 0, MODE_MOUSE_CLICK) == "\x1b[M !!"

def __until_asked(a: var App, t: var Terminal) -> bool:
    """Run frames until a program's copy is asked about (30 s at most: a
    loaded machine runs the shell late).

    a: the editor.
    t: the terminal.
    returns: whether it was.
    """
    var start = perf_counter()
    while a.clip_ask[0] < 0 and perf_counter() - start < 30.0:
        frames(a, t)
        sleep_ms(20)
    return a.clip_ask[0] >= 0

def test_clipboard_and_scrollback():
    """What the program puts on the clipboard (OSC 52) is asked about in
    the status bar: Esc refuses it, Enter puts it on patedit's and the
    outer terminal's clipboard; a copy over 64 KiB is refused unasked. The
    wheel scrolls the history back, typing returns to the live screen."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    a.side_visible = false
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    # refused: the clipboard stays, the Esc never reaches the shell
    a.clipboard = "before"
    t.send_text("printf '\\033]52;c;aGVsbG8=\\a'")
    t.send("enter")
    assert __until_asked(a, t)
    assert a.clip_ask[1] == "hello"
    frames(a, t)
    var bar = t.screen().split("\n")[29]
    assert bar.contains("copies \"hello\" (5 bytes, 1 line): Enter puts it on the clipboard, Esc refuses"), bar
    t.send("esc")
    frames(a, t)
    assert a.clip_ask[0] < 0
    assert a.clipboard == "before"
    assert a.message.contains("refused")
    t.flush()
    assert not t.take_output().contains("\x1b]52;c;")
    # accepted
    t.send_text("printf '\\033]52;c;aGVsbG8=\\a'; seq 1 200; echo E\"\"ND")
    t.send("enter")
    assert wait_screen(a, t, "END", 30000)
    assert __until_asked(a, t)
    t.send("enter")
    frames(a, t)
    assert a.clipboard == "hello"
    t.flush()
    assert t.take_output().contains("\x1b]52;c;aGVsbG8=")
    # over 64 KiB: refused without a question (90000 base64 digits decode
    # to 67500 bytes)
    t.send_text("printf '\\033]52;c;'; head -c 90000 /dev/zero | tr '\\0' A; printf '\\a'; echo D\"\"ONE")
    t.send("enter")
    assert wait_screen(a, t, "DONE", 30000)
    var start = perf_counter()
    while not a.message.contains("over 64 KiB") and perf_counter() - start < 30.0:
        frames(a, t)
        sleep_ms(20)
    assert a.message.contains("a program's copy refused: 67500 bytes, over 64 KiB"), a.message
    assert a.clip_ask[0] < 0
    assert a.clipboard == "hello"
    var r = a.term_rect
    t.send_mouse("press", "wheel_up", r.x + 5, r.y + 3)
    t.send_mouse("press", "wheel_up", r.x + 5, r.y + 3)
    frames(a, t)
    assert a.terms[1].scrolled == 6
    assert t.screen().contains("history -6")
    t.send("space")
    frames(a, t)
    assert a.terms[1].scrolled == 0
    a.close_terms()

def test_selection_keeps_both_ends_either_way():
    """A drag selects every cell between its ends, right to left as well
    as left to right, and a drag past the pane's left edge reaches column
    0."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("clear; echo ABC''DEFG")
    t.send("enter")
    assert wait_screen(a, t, "ABCDEFG")
    var r = a.term_rect
    var lines = t.screen().split("\n")
    var y = 0
    for i in range(len(lines)):
        if lines[i].contains("ABCDEFG"):
            y = i
    # the output starts at the terminal's column 0
    var x0 = r.x
    # right to left, past the pane's left edge (a frame per event, as a
    # real drag arrives)
    t.send_mouse("press", "left", x0 + 6, y)
    frames(a, t)
    t.send_mouse("drag", "left", x0 + 2, y)
    frames(a, t)
    t.send_mouse("drag", "left", r.x - 3, y)
    frames(a, t)
    t.send_mouse("release", "left", r.x - 3, y)
    frames(a, t)
    assert a.clipboard == "ABCDEFG"
    # left to right
    t.send_mouse("press", "left", x0, y)
    frames(a, t)
    t.send_mouse("drag", "left", x0 + 6, y)
    frames(a, t)
    t.send_mouse("release", "left", x0 + 6, y)
    frames(a, t)
    assert a.clipboard == "ABCDEFG"
    a.close_terms()

def test_kitty_encoding():
    """A program that pushed the kitty protocol's disambiguation gets Esc
    and modified keys as `CSI code ; mods u`, plain keys as before."""
    var k = MODE_KITTY_DISAMBIGUATE
    assert encode_key(key_event("esc"), k) == "\x1b[27u"
    assert encode_key(key_event("enter", SHIFT), k) == "\x1b[13;2u"
    assert encode_key(key_event("enter"), k) == "\r"
    assert encode_key(key_event("c", CTRL), k) == "\x1b[99;5u"
    assert encode_key(key_event("i", CTRL), k) == "\x1b[105;5u"
    assert encode_key(key_event("x", ALT), k) == "\x1b[120;3u"
    assert encode_key(key_event("a", 0, "a"), k) == "a"
    assert encode_key(key_event("A", SHIFT, "A"), k) == "A"
    assert encode_key(key_event("up", CTRL), k) == "\x1b[1;5A"
    assert encode_key(key_event("tab", SHIFT), k) == "\x1b[Z"
    assert encode_key(key_event("backspace", ALT), k) == "\x1b[127;3u"

def __forwarded(raw: str, mode: int) -> str:
    """What a program gets for bytes the user's terminal sent.

    raw: the bytes.
    mode: the program's terminal modes.
    returns: the bytes forwarded.
    """
    var p = Parser()
    p.feed_str(raw)
    var out = ""
    for e in p.parse(true):
        out = out + encode_key(e, mode)
    return out

def test_legacy_keys_forward_as_sent():
    """Through a terminal without the kitty protocol (mosh, tmux), a key
    comes as legacy bytes and reaches a program that pushed the protocol
    as those same bytes: Shift+Enter as Esc Enter or a line feed works as
    it does outside patedit. A key that came in the kitty or xterm form
    still goes on in the kitty form."""
    var k = MODE_KITTY_DISAMBIGUATE
    assert __forwarded("\n", k) == "\n"
    assert __forwarded("\x1b\r", k) == "\x1b\r"
    assert __forwarded("\r", k) == "\r"
    assert __forwarded("\x1bb", k) == "\x1bb"
    assert __forwarded("\x1b[13;2u", k) == "\x1b[13;2u"
    assert __forwarded("\x1b[27;2;13~", k) == "\x1b[13;2u"
    assert __forwarded("\x1b[106;5u", k) == "\x1b[106;5u"

def test_kitty_negotiation():
    """A program asking for the kitty protocol gets it: the terminal
    answers its query, and keys come encoded after its push."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    a.side_visible = false
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("printf '\\033[>1u'; od -c")
    t.send("enter")
    frames(a, t)
    sleep_ms(300)
    frames(a, t)
    assert a.terms[1].mode() & MODE_KITTY_DISAMBIGUATE != 0
    t.send("enter", "press")
    frames(a, t)
    t.send("ctrl+d")
    frames(a, t)
    # Ctrl+D itself is now CSI 100;5u: end od with a plain EOT after
    a.terms[1].send("\x04\x04")
    assert wait_screen(a, t, "033   [   1   0   0   ;   5   u")
    a.close_terms()
