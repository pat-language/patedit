"""patedit.termproc: a terminal's process side, on the server: the
program and its pty, the emulator (patty.vt through native.pat), and the
screen as the rows the client is sent.

The client (termtab.pat) encodes keys and mouse reports from the modes
it is sent, and sends bytes; it draws the rows it is sent.
"""

from std.process import env_var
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
    term_gen,
    term_syncing,
)

class TermProc:
    """A terminal tab's program.

    tid: the tab's number (the client's).
    name: the tab's title.
    kind: "agent", "shell" or "cmd".
    command: the command it runs ("" for the user's shell).
    resume: the command resuming it when the project reopens.
    cwd: its directory.
    shell: the shell the command runs in, interactively ("" for /bin/sh,
        "$SHELL" for this machine's: a remote client's own is not).
    id: the native terminal (0 before it starts, after it is closed).
    cols: its width.
    rows: its height.
    scrolled: the lines scrolled back into the history.
    exit_code: the program's exit code once it ended (-1 while it runs).
    gen: the native change counter the screen was last rendered at.
    """
    tid: int
    name: str
    kind: str
    command: str
    resume: str = ""
    cwd: str = ""
    shell: str = ""
    id: int = 0
    cols: int = 80
    rows: int = 24
    scrolled: int = 0
    exit_code: int = -1
    gen: int = -1

    def start(var self, cols: int, rows: int, prelude: str, resuming: bool) -> bool:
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
        var sh = self.shell
        if sh == "$SHELL":
            # a remote client names the server's own shell
            sh = env_var("SHELL").unwrap_or("")
        if sh != "":
            cmd = interactive(cmd, sh)
        self.id = term_spawn(cmd, self.cwd, self.cols, self.rows, prelude)
        self.exit_code = -1
        self.scrolled = 0
        self.gen = -1
        return self.id != 0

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
        """The title the program set.

        returns: it ("" for none).
        """
        if self.id == 0:
            return ""
        return term_title(self.id)

    def take_clipboard(self) -> str:
        """What the program put on the clipboard (OSC 52).

        returns: the text ("" for none).
        """
        if self.id == 0:
            return ""
        return term_clipboard(self.id)

    def write(self, s: str):
        """Send bytes to the program.

        s: the bytes.
        """
        if self.id != 0 and s != "":
            term_write(self.id, s)

    def write_nul(self):
        """Send a NUL byte to the program."""
        if self.id != 0:
            term_write_byte(self.id, 0)

    def fit(var self, cols: int, rows: int):
        """Resize the terminal.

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

    def scroll(var self, lines: int, bottom: bool):
        """Scroll the view through the history.

        lines: up (negative: down).
        bottom: back to the live screen instead.
        """
        if self.id != 0:
            self.scrolled = term_scroll(self.id, lines, bottom)

    def select(self, action: int, col: int, row: int):
        """Select in the screen: 0 start, 1 extend, 2 clear.

        action: the action.
        col: the cell's column.
        row: its row.
        """
        if self.id != 0:
            term_select(self.id, action, col, row)

    def selection(self) -> str:
        """The selected text.

        returns: it ("" for none).
        """
        if self.id == 0:
            return ""
        return term_selection(self.id)

    def changed(var self) -> bool:
        """Whether the screen may have changed since it was last rendered
        (the program's output fed first).

        returns: whether it may.
        """
        if self.id == 0:
            return false
        var g = term_gen(self.id)
        if g == self.gen:
            return false
        self.gen = g
        return true

    def screen(self) -> (list[str], int, int):
        """The screen: its rows as styled runs, the cursor, the modes.

        returns: the rows (`\\x01x,fg,bg,attrs\\x02text` runs), the cursor
            (row * 65536 + col, -1 hidden), the modes.
        """
        if self.id == 0:
            return ([], -1, 0)
        var rows = term_render(self.id).split("\n")
        return (rows, term_cursor(self.id), term_mode(self.id))

def any_syncing() -> bool:
    """Whether a terminal holds a synchronized update (it is applied
    within 150 ms: the loop looks again soon).

    returns: whether one does.
    """
    return term_syncing()
