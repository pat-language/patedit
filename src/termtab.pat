"""patedit.termtab: an embedded terminal in a tab of the bottom pane.

The emulator (alacritty_terminal) and its pty live in the native
library; this module starts the program, draws the emulator's cells
through patty, and turns patty's events back into the bytes the inner
program asked for: legacy xterm keys (application cursor keys when it
set them), SGR or X10 mouse reports in the modes it turned on,
bracketed paste, focus reports.
"""

from patty.term import Terminal
from patty.style import Style, DIM, ITALIC, GRAY, BOLD
from patty.layout import Rect
from patty.input import Event, SHIFT, ALT, CTRL
from agents import interactive
from native import (
    term_spawn,
    term_write,
    term_write_byte,
    term_resize,
    term_render,
    term_cursor,
    term_mode,
    term_scroll,
    term_select,
    term_selection,
    term_status,
    term_close,
    term_history,
    term_title,
    term_clipboard,
)
from proto import (
    MODE_APP_CURSOR,
    MODE_BRACKETED_PASTE,
    MODE_SGR_MOUSE,
    MODE_MOUSE_CLICK,
    MODE_MOUSE_DRAG,
    MODE_MOUSE_MOTION,
    MODE_MOUSE_ANY,
    MODE_ALT_SCREEN,
    MODE_ALT_SCROLL,
    MODE_FOCUS,
    MODE_UTF8_MOUSE,
    MODE_KITTY_DISAMBIGUATE,
)

class TermTab:
    """A terminal tab.

    name: its title in the tab bar.
    kind: "agent" (the coding agent), "shell" or "cmd".
    command: the command it runs ("" for the user's shell).
    resume: the command that resumes it when the project is reopened
    ("" to run `command` again).
    cwd: its directory.
    id: the native terminal (0 before it starts).
    cols: its width.
    rows: its height.
    scrolled: the lines scrolled back into the history.
    selecting: whether a mouse selection is being dragged.
    sel_from: where the selection started (row * 65536 + col).
    focused_sent: the focus state last reported to the program.
    exit_code: the program's exit code once it ended (-1 while it runs).
    shell: the shell the command runs in, interactively, so its rc file's
    aliases and functions are found ("" to run it by /bin/sh; agents get
    the user's `$SHELL`).
    """
    name: str
    kind: str
    command: str
    resume: str = ""
    cwd: str = ""
    id: int = 0
    cols: int = 80
    rows: int = 24
    scrolled: int = 0
    selecting: bool = false
    sel_from: int = 0
    focused_sent: int = -1
    exit_code: int = -1
    shell: str = ""

    def start(var self, cols: int, rows: int, prelude: str, resuming: bool = false) -> bool:
        """Start the program.

        cols: the terminal's width.
        rows: its height.
        prelude: what to show first (a saved history).
        resuming: run the resume command when there is one.
        returns: whether it started.
        """
        self.cols = max(2, cols)
        self.rows = max(1, rows)
        var cmd = self.resume if resuming and self.resume != "" else self.command
        if self.shell != "":
            cmd = interactive(cmd, self.shell)
        self.id = term_spawn(cmd, self.cwd, self.cols, self.rows, prelude)
        self.exit_code = -1
        self.scrolled = 0
        return self.id != 0

    def running(self) -> bool:
        """Whether the program runs.

        returns: true while it runs.
        """
        return self.id != 0 and term_status(self.id) < 0

    def poll(var self) -> bool:
        """Notice the program's end.

        returns: whether it ended since the last call.
        """
        if self.id == 0 or self.exit_code >= 0:
            return false
        var s = term_status(self.id)
        if s >= 0:
            self.exit_code = s
            return true
        return false

    def close(var self):
        """End the program and the emulator."""
        if self.id != 0:
            term_close(self.id)
            self.id = 0

    def history(self) -> str:
        """The terminal's history and screen, with colors (to save).

        returns: the text.
        """
        if self.id == 0:
            return ""
        return term_history(self.id)

    def title(self) -> str:
        """The tab's title: its name, the title the program set, its end.

        returns: the title.
        """
        var t = self.name
        if self.id != 0:
            var pt = term_title(self.id)
            if pt != "" and self.kind != "agent":
                t = t + ": " + pt
        if self.exit_code >= 0:
            t = t + f" (exit {self.exit_code})"
        return t

    def take_clipboard(self) -> str:
        """What the program put on the clipboard (OSC 52).

        returns: the text ("" for none).
        """
        if self.id == 0:
            return ""
        return term_clipboard(self.id)

    def mode(self) -> int:
        """The program's terminal modes.

        returns: the MODE_ bits.
        """
        if self.id == 0:
            return 0
        return term_mode(self.id)

    def fit(var self, cols: int, rows: int):
        """Resize the terminal to its pane.

        cols: the width.
        rows: the height.
        """
        if cols < 2 or rows < 1:
            return
        if cols != self.cols or rows != self.rows:
            self.cols = cols
            self.rows = rows
            if self.id != 0:
                term_resize(self.id, cols, rows)

    def draw(var self, t: var Terminal, r: Rect, focused: bool):
        """Draw the emulator's cells in a rectangle; the cursor shows there
        when the terminal has the focus.

        t: the terminal patedit draws on.
        r: the rectangle (the emulator is resized to it).
        focused: whether the pane has the focus.
        """
        self.fit(r.w, r.h)
        if self.id == 0:
            with a = t.at(r):
                t.put(0, 0, "(not started)", Style(GRAY, -1, ITALIC))
            return
        var text = term_render(self.id)
        with a = t.at(r):
            var y = 0
            for line in text.split("\n"):
                if y >= r.h:
                    break
                for run in line.split("\x01"):
                    if run == "":
                        continue
                    var sep = run.find("\x02")
                    if sep < 0:
                        continue
                    var head = run.byte_slice(0, sep).split(",")
                    if len(head) < 4:
                        continue
                    var x = head[0].parse_int().unwrap_or(0)
                    var st = Style(
                        head[1].parse_int().unwrap_or(-1),
                        head[2].parse_int().unwrap_or(-1),
                        head[3].parse_int().unwrap_or(0),
                    )
                    t.put(x, y, run.byte_slice(sep + 1, run.byte_len()), st)
                y += 1
            if self.exit_code >= 0 and r.h > 0:
                var msg = f" process exited ({self.exit_code}): Enter restarts "
                t.put(max(0, r.w - len(msg)), r.h - 1, msg, Style(0, 3, BOLD))
            if self.scrolled > 0:
                var msg = f" history -{self.scrolled} "
                t.put(max(0, r.w - len(msg)), 0, msg, Style(0, 6, BOLD))
            if focused and self.scrolled == 0:
                var c = term_cursor(self.id)
                if c >= 0:
                    t.set_cursor(c % 65536, c / 65536)

    # ---- input ----------------------------------------------------------

    def send(self, s: str):
        """Send bytes to the program (a NUL apart: a pat string cannot
        hold one).

        s: the bytes; `\\x00` written as the text "<NUL>".
        """
        if self.id == 0:
            return
        if s == "<NUL>":
            term_write_byte(self.id, 0)
        elif s != "":
            term_write(self.id, s)

    def key(var self, e: Event):
        """Forward a key in the encoding the program asked for; the view
        returns to the live screen.

        e: the key.
        """
        if self.id == 0:
            return
        if self.scrolled > 0:
            self.scrolled = term_scroll(self.id, 0, true)
        term_select(self.id, 2, 0, 0)
        self.send(encode_key(e, self.mode()))

    def paste(var self, text: str):
        """Forward a paste (bracketed when the program asked for it).

        text: the text.
        """
        if self.id == 0:
            return
        if self.scrolled > 0:
            self.scrolled = term_scroll(self.id, 0, true)
        var body = text.replace("\r\n", "\r").replace("\n", "\r")
        if self.mode() & MODE_BRACKETED_PASTE != 0:
            body = "\x1b[200~" + body.replace("\x1b[201~", "") + "\x1b[201~"
        term_write(self.id, body)

    def focus(var self, on: bool):
        """Report the pane's focus to the program when it asked for it.

        on: whether the terminal has the focus.
        """
        var v = 1 if on else 0
        if self.id == 0 or v == self.focused_sent:
            return
        self.focused_sent = v
        if self.mode() & MODE_FOCUS != 0:
            term_write(self.id, "\x1b[I" if on else "\x1b[O")

    def scroll(var self, lines: int):
        """Scroll the view through the history.

        lines: up (negative: down).
        """
        if self.id != 0:
            self.scrolled = term_scroll(self.id, lines)

    def mouse(var self, e: Event, r: Rect) -> str:
        """Handle a mouse event inside the terminal: reported to the
        program when it turned the mouse on (unless shift is held: then,
        and otherwise, the wheel scrolls the history and a drag selects).

        e: the event (screen cells).
        r: the terminal's rectangle.
        returns: a selection finished by this event, to copy ("" for
        none).
        """
        if self.id == 0:
            return ""
        var col = max(0, min(e.x - r.x, r.w - 1))
        var row = max(0, min(e.y - r.y, r.h - 1))
        var m = self.mode()
        if m & MODE_MOUSE_ANY != 0 and e.mods & SHIFT == 0 and not self.selecting:
            var s = encode_mouse(e, col, row, m)
            if s != "":
                term_write(self.id, s)
            return ""
        if e.button == "wheel_up" or e.button == "wheel_down":
            var up = e.button == "wheel_up"
            if m & MODE_ALT_SCREEN != 0 and m & MODE_ALT_SCROLL != 0:
                # a full-screen program without the mouse: arrows
                var k = "\x1bOA" if up else "\x1bOB"
                if m & MODE_APP_CURSOR == 0:
                    k = "\x1b[A" if up else "\x1b[B"
                term_write(self.id, k + k + k)
            else:
                self.scrolled = term_scroll(self.id, 3 if up else -3)
            return ""
        if e.button == "left" and e.action == "press":
            term_select(self.id, 0, col, row)
            self.selecting = true
            self.sel_from = row * 65536 + col
            return ""
        if self.selecting and (e.action == "drag" or e.action == "move"):
            term_select(self.id, 1, col, row)
            return ""
        if self.selecting and e.action == "release":
            self.selecting = false
            if row * 65536 + col == self.sel_from:
                term_select(self.id, 2, 0, 0)
                return ""
            term_select(self.id, 1, col, row)
            return term_selection(self.id)
        return ""

def __mods_param(mods: int) -> int:
    """xterm's modifier parameter.

    mods: patty's modifiers.
    returns: 1 + shift + 2 alt + 4 ctrl.
    """
    var p = 1
    if mods & SHIFT != 0:
        p += 1
    if mods & ALT != 0:
        p += 2
    if mods & CTRL != 0:
        p += 4
    return p

def __ctrl_byte(k: str) -> int:
    """The control byte Ctrl and a key make in a legacy terminal.

    k: the key's character.
    returns: the byte, -1 when Ctrl does not change the key.
    """
    if len(k) != 1:
        return -1
    var c = int(k.lower()[0])
    if c >= 97 and c <= 122:
        return c - 96
    match k:
        case "@":
            return 0
        case "2":
            return 0
        case "[":
            return 27
        case "3":
            return 27
        case "\\":
            return 28
        case "4":
            return 28
        case "]":
            return 29
        case "5":
            return 29
        case "^":
            return 30
        case "6":
            return 30
        case "_":
            return 31
        case "-":
            return 31
        case "7":
            return 31
        case "/":
            return 31
        case "?":
            return 127
        case "8":
            return 127
        case _:
            return -1

def __kitty_key(e: Event, mods: int) -> str:
    """A key as the kitty keyboard protocol's first level (disambiguate)
    sends it, for a program that asked: Esc, and the keys a modifier
    makes ambiguous in the legacy encoding (Ctrl or Alt with a
    character, Enter, Tab, Backspace and Space with a modifier), as `CSI
    code ; mods u`; other keys as in the legacy encoding.

    e: the key.
    mods: its Shift, Alt and Ctrl.
    returns: the bytes, "" for a key the legacy encoding sends.
    """
    var m = __mods_param(mods)
    var code = -1
    match e.key:
        case "esc":
            code = 27
        case "enter":
            code = 13
        case "tab":
            code = 9
        case "backspace":
            code = 127
        case "space":
            code = 32
        case _:
            if len(e.key) == 1:
                code = int(e.key.lower()[0])
    if code < 0:
        return ""
    if code == 27:
        return "\x1b[27u" if m == 1 else f"\x1b[27;{m}u"
    if code == 13 or code == 9 or code == 127 or code == 32:
        if mods == 0:
            return ""
        if code == 9 and mods == SHIFT:
            return ""
        return f"\x1b[{code};{m}u"
    if mods & (CTRL | ALT) == 0:
        return ""
    return f"\x1b[{code};{m}u"

def encode_key(e: Event, mode: int) -> str:
    """A key as a legacy (xterm) terminal sends it, or with the kitty
    keyboard protocol's disambiguation when the program pushed it and the
    key did not come as legacy bytes (then the program gets the bytes it
    would get outside patedit).

    e: the key.
    mode: the inner program's terminal modes (application cursor keys,
    the kitty protocol's flags).
    returns: the bytes ("<NUL>" for a NUL byte, "" for none).
    """
    var mods = e.mods & (SHIFT | ALT | CTRL)
    # a key that came as legacy bytes goes on as those bytes: through a
    # terminal without the kitty protocol (mosh, tmux), Shift+Enter arrives
    # as the program would get it outside patedit (Esc Enter, a line feed)
    if mode & MODE_KITTY_DISAMBIGUATE != 0 and e.via != "legacy":
        var k = __kitty_key(e, mods)
        if k != "":
            return k
    var esc = "\x1b" if mods & ALT != 0 else ""
    var m = __mods_param(mods)
    var app = mode & MODE_APP_CURSOR != 0
    var k = e.key
    match k:
        case "enter":
            if mods & SHIFT != 0 and mods & (ALT | CTRL) == 0:
                return "\x1b\r"
            return esc + "\r"
        case "tab":
            if mods & SHIFT != 0:
                return "\x1b[Z"
            return esc + "\t"
        case "backspace":
            if mods & CTRL != 0:
                return esc + "\x08"
            return esc + ""
        case "esc":
            return esc + "\x1b"
        case "space":
            if mods & CTRL != 0:
                return "<NUL>"
            return esc + " "
        case "up":
            return __cursor_key("A", m, app)
        case "down":
            return __cursor_key("B", m, app)
        case "right":
            return __cursor_key("C", m, app)
        case "left":
            return __cursor_key("D", m, app)
        case "home":
            return __cursor_key("H", m, app)
        case "end":
            return __cursor_key("F", m, app)
        case "insert":
            return __tilde(2, m)
        case "delete":
            return __tilde(3, m)
        case "pageup":
            return __tilde(5, m)
        case "pagedown":
            return __tilde(6, m)
        case "f1":
            return __ss3("P", m)
        case "f2":
            return __ss3("Q", m)
        case "f3":
            return __ss3("R", m)
        case "f4":
            return __ss3("S", m)
        case "f5":
            return __tilde(15, m)
        case "f6":
            return __tilde(17, m)
        case "f7":
            return __tilde(18, m)
        case "f8":
            return __tilde(19, m)
        case "f9":
            return __tilde(20, m)
        case "f10":
            return __tilde(21, m)
        case "f11":
            return __tilde(23, m)
        case "f12":
            return __tilde(24, m)
        case _:
            pass
    if mods & CTRL != 0:
        var b = __ctrl_byte(k)
        if b == 0:
            return "<NUL>" if esc == "" else esc
        if b > 0:
            return esc + str(char(b))
    if e.text != "":
        return esc + e.text
    if len(k) >= 1 and k.byte_len() <= 4 and len(k) <= 2:
        # a key without its text (alt+x in a legacy terminal)
        return esc + (k.upper() if mods & SHIFT != 0 else k)
    return ""

def __cursor_key(c: str, m: int, app: bool) -> str:
    """An arrow, home or end key.

    c: its final letter.
    m: xterm's modifier parameter.
    app: application cursor keys.
    returns: the bytes.
    """
    if m > 1:
        return f"\x1b[1;{m}{c}"
    if app:
        return "\x1bO" + c
    return "\x1b[" + c

def __tilde(n: int, m: int) -> str:
    """A `CSI n ~` key.

    n: its number.
    m: xterm's modifier parameter.
    returns: the bytes.
    """
    if m > 1:
        return f"\x1b[{n};{m}~"
    return f"\x1b[{n}~"

def __ss3(c: str, m: int) -> str:
    """F1 to F4.

    c: the final letter.
    m: xterm's modifier parameter.
    returns: the bytes.
    """
    if m > 1:
        return f"\x1b[1;{m}{c}"
    return "\x1bO" + c

def encode_mouse(e: Event, col: int, row: int, mode: int) -> str:
    """A mouse event as the program asked for it: SGR (mode 1006) or X10
    reports, in the tracking mode it turned on (presses, drags, motion).

    e: the event.
    col: its column in the terminal.
    row: its row.
    mode: the program's terminal modes.
    returns: the bytes ("" when the program does not want this event).
    """
    var b = 0
    match e.button:
        case "left":
            b = 0
        case "middle":
            b = 1
        case "right":
            b = 2
        case "wheel_up":
            b = 64
        case "wheel_down":
            b = 65
        case "wheel_left":
            b = 66
        case "wheel_right":
            b = 67
        case _:
            b = 3
    var motion = e.action == "drag" or e.action == "move"
    if motion:
        if e.button == "none" or b == 3:
            if mode & MODE_MOUSE_MOTION == 0:
                return ""
            b = 3
        elif mode & (MODE_MOUSE_DRAG | MODE_MOUSE_MOTION) == 0:
            return ""
        b += 32
    if e.mods & SHIFT != 0:
        b += 4
    if e.mods & ALT != 0:
        b += 8
    if e.mods & CTRL != 0:
        b += 16
    var release = e.action == "release"
    if mode & MODE_SGR_MOUSE != 0:
        return f"\x1b[<{b};{col + 1};{row + 1}" + ("m" if release else "M")
    if release:
        b = 3 + (b & 28)
    if b >= 64 and release:
        return ""
    var cx = col + 33
    var cy = row + 33
    if mode & MODE_UTF8_MOUSE == 0 and (cx > 255 or cy > 255):
        return ""
    return "\x1b[M" + str(char(32 + b)) + str(char(cx)) + str(char(cy))
