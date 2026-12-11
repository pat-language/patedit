"""patedit.native: the embedded terminals (patty's emulator over std.pty:
a pool task reads each program's output, the loop feeds it to the
emulator when it next looks at the terminal), the wake descriptor, and
the highlighting's C functions (native/hl.c over tree-sitter)."""

from std.pty import start_pty, Pty
from std.process import env_var, unset_env
from patty.vt import Vt, new_vt

extern "C":
    fn pe_hl_parse(doc: int, lang: str, src: str) -> int
    fn pe_hl_drop(doc: int)
    fn pe_hl_lines(doc: int, first: int, last: int) -> str
    fn __c_write(fd: int32, buf: ptr[uint8], n: int) -> int

# the terminal modes (the emulator's bits, alacritty's)
MODE_SHOW_CURSOR = 1
MODE_APP_CURSOR = 2
MODE_APP_KEYPAD = 4
MODE_MOUSE_CLICK = 8
MODE_BRACKETED_PASTE = 16
MODE_SGR_MOUSE = 32
MODE_MOUSE_MOTION = 64
MODE_FOCUS = 2048
MODE_ALT_SCREEN = 4096
MODE_MOUSE_DRAG = 8192
MODE_UTF8_MOUSE = 16384
MODE_ALT_SCROLL = 32768
MODE_KITTY_DISAMBIGUATE = 262144
MODE_KITTY_ALL_KEYS = 2097152
MODE_MOUSE_ANY = 8 | 64 | 8192

# the lines of history a terminal keeps
HISTORY = 20000

class TermEntry:
    """A terminal: its emulator, its program's pty, what the reading task
    left for the loop.

    id: its id.
    vt: the emulator.
    pty: the program's pty (shared with the reading task).
    inbox: the output read and not yet fed to the emulator.
    done: set by the reading task once the program ended and was
        reaped.
    status: the program's exit status once seen (-1 while it runs).
    cols: the width.
    rows: the height.
    """
    id: int
    vt: Vt
    pty: Arc[Pty]
    inbox: Arc[Mutex[list[uint8]]]
    done: Atomic
    status: int = -1
    cols: int = 80
    rows: int = 24

var __terms: list[TermEntry] = []
var __next_id = Atomic(1)
var __wake_fd = Atomic(-1)
var __theme: list[int] = []
var __last_error: list[str] = [""]

def __wake_on(fd: int):
    """Write a byte to a wake descriptor (a full pipe already wakes).

    fd: the descriptor (-1 none).
    """
    if fd < 0:
        return
    unsafe:
        var b: ptr[uint8] = alloc(1)
        b[0] = uint8(1)
        __c_write(int32(fd), b, 1)
        b.free()

def wake():
    """Wake the loop (patty's wake pipe): a background task is done."""
    __wake_on(__wake_fd.load())

def set_wake_fd(fd: int):
    """Where to write when a terminal has output or the watcher saw a
    change.

    fd: the descriptor (patty's wake pipe), -1 for none.
    """
    __wake_fd.store(fd)

def set_term_colors(colors: list[int]):
    """The colors the terminals' programs are told when they ask (OSC 10,
    11 and 4: a program picks its light or dark look from the
    background).

    colors: patty colors (true colors): the default text, the default
    background, then the 16 palette entries.
    """
    var c: list[int] = []
    for x in colors:
        c.append(x & 16777215)
    __theme.clear()
    __theme.extend(c.clone())
    for i in range(len(__terms)):
        __terms[i].vt.set_theme(c)

def last_error() -> str:
    """Why the last terminal failed to start.

    returns: the message.
    """
    return __last_error[0]

async def __pump(p: Arc[Pty], inbox: Arc[Mutex[list[uint8]]], wake_fd: Atomic) throws IoError:
    """Read a program's output until it closes its terminal.

    p: its pty.
    inbox: where the bytes go.
    wake_fd: the loop's wake descriptor.
    throws IoError: a read failed.
    """
    while true:
        var b = await p.read_bytes(65536)
        if len(b) == 0:
            return
        if true:
            var g = inbox.lock()
            g.extend(move b)
        __wake_on(wake_fd.load())

def __reader(p: Arc[Pty], inbox: Arc[Mutex[list[uint8]]], done: Atomic, wake_fd: Atomic):
    """A terminal's reading task: its output to the end, then its exit
    status (the program reaped).

    p: its pty.
    inbox: where the bytes go.
    done: set once the program ended.
    wake_fd: the loop's wake descriptor.
    """
    try:
        block_on(__pump(p, inbox, wake_fd))
    except IoError:
        pass
    p.wait()
    done.store(1)
    __wake_on(wake_fd.load())

def __find(id: int) -> int:
    """Where a terminal is in the list.

    id: its id.
    returns: its index, -1 when it is not there.
    """
    for i in range(len(__terms)):
        if __terms[i].id == id:
            return i
    return -1

def __service(i: int):
    """Feed a terminal's emulator what its program wrote, and write back
    the reports the program asked for.

    i: the terminal's index.
    """
    var data: list[uint8] = []
    if true:
        var g = __terms[i].inbox.lock()
        if len(g) > 0:
            data = g.clone()
            g.clear()
    if len(data) > 0:
        __terms[i].vt.feed(data)
    __terms[i].vt.tick()
    var r = __terms[i].vt.take_replies()
    if r != "":
        try:
            block_on(__terms[i].pty.write(r))
        except IoError:
            pass
    if __terms[i].status < 0 and __terms[i].done.load() == 1:
        # the output read after the program's end is fed first
        var rest: list[uint8] = []
        if true:
            var g = __terms[i].inbox.lock()
            rest = g.clone()
            g.clear()
        if len(rest) > 0:
            __terms[i].vt.feed(rest)
        match __terms[i].pty.poll():
            case Some(st):
                __terms[i].status = st
            case None:
                pass

def term_syncing() -> bool:
    """Whether a terminal holds a synchronized update (the loop then
    looks again within 150 ms, when it is applied anyway).

    returns: whether one does.
    """
    for i in range(len(__terms)):
        if __terms[i].vt.syncing():
            return true
    return false

def term_spawn(cmd: str, cwd: str, cols: int, rows: int, prelude: str) -> int:
    """Start a terminal running a command.

    cmd: the command line (run by /bin/sh -c; "" for the user's shell).
    cwd: its directory.
    cols: its width.
    rows: its height.
    prelude: bytes shown first (a saved history).
    returns: the terminal's id, 0 when it cannot start (`last_error`).
    """
    var c = min(max(cols, 2), 1000)
    var r = min(max(rows, 1), 1000)
    # the inner programs run in patedit's terminal, not in the outer tmux
    # or Ghostty
    for k in [
        "TMUX",
        "TMUX_PANE",
        "TERM_PROGRAM_VERSION",
        "KITTY_WINDOW_ID",
        "GHOSTTY_RESOURCES_DIR",
    ]:
        unset_env(k)
    var argv: list[str] = []
    if cmd.trim() == "":
        argv.append(env_var("SHELL").unwrap_or("/bin/sh"))
    else:
        argv = ["/bin/sh", "-c", cmd]
    # Claude Code emits synchronized output (DEC mode 2026, which the
    # emulator honours) only in the terminals it knows by name: without
    # it its redraws of the input box show half done
    var env = {
        "TERM": "xterm-256color",
        "COLORTERM": "truecolor",
        "TERM_PROGRAM": "patedit",
        "CLAUDE_CODE_FORCE_SYNC_OUTPUT": "1",
    }
    var vt = new_vt(c, r, HISTORY)
    vt.set_theme(__theme.clone())
    if prelude != "":
        vt.feed_text(prelude)
    match start_pty(argv, c, r, cwd, env):
        case Ok(p):
            var id = __next_id.add(1)
            var pty = Arc(move p)
            var inbox: Arc[Mutex[list[uint8]]] = Arc(Mutex([]))
            var done = Atomic(0)
            (spawn __reader(pty.clone(), inbox.clone(), done.clone(), __wake_fd.clone())).detach()
            __terms.append(TermEntry(id, move vt, move pty, move inbox, move done, -1, c, r))
            return id
        case Err(e):
            __last_error[0] = e.message()
            return 0

def term_write(id: int, s: str):
    """Send input to a terminal's program.

    id: the terminal.
    s: the bytes.
    """
    var i = __find(id)
    if i < 0 or s == "":
        return
    try:
        block_on(__terms[i].pty.write(s))
    except IoError:
        pass

def term_write_byte(id: int, b: int):
    """Send one byte (a NUL) to a terminal's program.

    id: the terminal.
    b: the byte.
    """
    var i = __find(id)
    if i < 0:
        return
    var one: list[uint8] = [uint8(b)]
    try:
        block_on(__terms[i].pty.write_bytes(one))
    except IoError:
        pass

def term_feed(id: int, s: str):
    """Show bytes in a terminal as if its program wrote them.

    id: the terminal.
    s: the bytes.
    """
    var i = __find(id)
    if i >= 0:
        __terms[i].vt.feed_text(s)

def term_resize(id: int, cols: int, rows: int):
    """Resize a terminal.

    id: the terminal.
    cols: the width.
    rows: the height.
    """
    var i = __find(id)
    if i < 0:
        return
    var c = min(max(cols, 2), 1000)
    var r = min(max(rows, 1), 1000)
    if c == __terms[i].cols and r == __terms[i].rows:
        return
    __service(i)
    __terms[i].cols = c
    __terms[i].rows = r
    __terms[i].vt.resize(c, r)
    __terms[i].pty.resize(c, r)

def term_size(id: int) -> int:
    """A terminal's size.

    id: the terminal.
    returns: cols * 65536 + rows (0 for none).
    """
    var i = __find(id)
    if i < 0:
        return 0
    return __terms[i].cols * 65536 + __terms[i].rows

def term_render(id: int) -> str:
    """A terminal's visible cells as styled runs (patty.vt's render).

    id: the terminal.
    returns: the runs, a line per row.
    """
    var i = __find(id)
    if i < 0:
        return ""
    __service(i)
    return __terms[i].vt.render()

def term_cursor(id: int) -> int:
    """A terminal's cursor.

    id: the terminal.
    returns: row * 65536 + col, -1 when hidden.
    """
    var i = __find(id)
    if i < 0:
        return -1
    return __terms[i].vt.cursor()

def term_mode(id: int) -> int:
    """A terminal's modes (the MODE_ bits).

    id: the terminal.
    returns: the bits.
    """
    var i = __find(id)
    if i < 0:
        return 0
    __service(i)
    return __terms[i].vt.mode

def term_scroll(id: int, delta: int, bottom: bool = false) -> int:
    """Scroll a terminal's view through its history.

    id: the terminal.
    delta: lines up (negative: down).
    bottom: back to the live screen instead.
    returns: the lines scrolled back after it.
    """
    var i = __find(id)
    if i < 0:
        return 0
    return __terms[i].vt.scroll(delta, bottom)

def term_history_size(id: int) -> int:
    """The lines of a terminal's history above its screen.

    id: the terminal.
    returns: their count.
    """
    var i = __find(id)
    if i < 0:
        return 0
    return __terms[i].vt.history_size()

def term_select(id: int, action: int, col: int, row: int):
    """Select in a terminal: 0 start, 1 extend, 2 clear, 3 a word, 4 a
    line.

    id: the terminal.
    action: the action.
    col: the visible cell's column.
    row: its row.
    """
    var i = __find(id)
    if i >= 0:
        __terms[i].vt.select(action, col, row)

def term_selection(id: int) -> str:
    """A terminal's selected text.

    id: the terminal.
    returns: the text ("" for none).
    """
    var i = __find(id)
    if i < 0:
        return ""
    return __terms[i].vt.selection()

def term_clipboard(id: int) -> str:
    """What a terminal's program put on the clipboard since the last call.

    id: the terminal.
    returns: the text ("" for none).
    """
    var i = __find(id)
    if i < 0:
        return ""
    __service(i)
    return __terms[i].vt.take_clipboard()

def term_title(id: int) -> str:
    """The title a terminal's program set.

    id: the terminal.
    returns: the title.
    """
    var i = __find(id)
    if i < 0:
        return ""
    return __terms[i].vt.title

def term_status(id: int) -> int:
    """Whether a terminal's program ended.

    id: the terminal.
    returns: -1 while it runs, else its exit status (128 + the signal
        that ended it).
    """
    var i = __find(id)
    if i < 0:
        return 255
    __service(i)
    return __terms[i].status

def term_pid(id: int) -> int:
    """The process id of a terminal's program.

    id: the terminal.
    returns: it (0 for none).
    """
    var i = __find(id)
    if i < 0:
        return 0
    return __terms[i].pty.pid

def term_history(id: int) -> str:
    """A terminal's history and screen as text with colors.

    id: the terminal.
    returns: the text, CR LF line breaks.
    """
    var i = __find(id)
    if i < 0:
        return ""
    __service(i)
    return __terms[i].vt.history()

def term_close(id: int):
    """End a terminal: its program gets SIGHUP, the emulator is dropped
    (the reading task ends with the program).

    id: the terminal.
    """
    var i = __find(id)
    if i < 0:
        return
    if __terms[i].status < 0 and __terms[i].done.load() == 0:
        __terms[i].pty.hangup()
    __terms.pop(i)

def hl_parse(doc: int, lang: str, src: str) -> bool:
    """Parse a document for highlighting.

    doc: the document's id.
    lang: "rust" or "python".
    src: its text.
    returns: whether the language has a parser.
    """
    var r = 0
    unsafe:
        r = pe_hl_parse(doc, lang, src)
    return r == 1

def hl_drop(doc: int):
    """Drop a document's parse.

    doc: the document's id.
    """
    unsafe:
        pe_hl_drop(doc)

def hl_lines(doc: int, first: int, last: int) -> list[str]:
    """The highlight spans of some lines.

    doc: the document's id.
    first: the first line.
    last: the line after the last.
    returns: a text per line: spans `start,end,class` separated by
    spaces.
    """
    var s = ""
    unsafe:
        s = pe_hl_lines(doc, first, last)
    return s.split("\n")
