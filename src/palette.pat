"""patedit.palette: the command palette and the file finder: a text
field over a list filtered as one types (the letters in order, closer
together and in the file's name ranking higher)."""

from patty.term import Terminal
from patty.style import Style, rgb, BOLD, ITALIC
from theme import Theme
from keys import Binding, bindings

# the palette's moving keys (keys.pat; Enter and Esc are the editor's)
private PALETTE_KEYS = __palette_keys()
from patty.layout import Rect
from patty.width import truncate, text_width

class Palette:
    """The palette's state.

    open: whether it shows.
    mode: "files", "commands", "themes", "terminals", or a prompt (no
        list): "goto" (a line number), "new_file" or "new_folder" (a path),
        "tune_name" (the name of a tuned theme).
    query: the text typed.
    sel: the selected item.
    scroll: the first item shown.
    labels: the items shown, filtered.
    values: what each item stands for (a path, a command's name).
    hints: a text shown at each item's right (a command's key).
    rect: where it was drawn (the mouse reads it).
    clicked: whether an item was clicked this frame (it runs).
    """
    open: bool = false
    mode: str = "files"
    query: str = ""
    sel: int = 0
    scroll: int = 0
    labels: list[str] = []
    values: list[str] = []
    hints: list[str] = []
    rect: Rect = Rect(0, 0, 0, 0)
    clicked: bool = false

    def show(var self, mode: str):
        """Open the palette.

        mode: "files", "commands", "themes", "terminals" or "goto".
        """
        self.open = true
        self.clicked = false
        self.mode = mode
        self.query = ""
        self.sel = 0
        self.scroll = 0

    def prompt(self) -> bool:
        """Whether the palette is a prompt: a field and no list.

        returns: true for "goto", "new_file", "new_folder" and "tune_name".
        """
        return (
            self.mode == "goto"
            or self.mode == "new_file"
            or self.mode == "new_folder"
            or self.mode == "tune_name"
        )

    def close(var self):
        """Close the palette."""
        self.open = false
        self.query = ""

    def filter(var self, names: list[str], values: list[str], hints: list[str]):
        """Keep the items the query matches, best first.

        names: every item's text.
        values: what each stands for.
        hints: each one's hint.
        """
        var scored: list[(int, int)] = []
        var q = self.query.lower()
        for i in range(len(names)):
            var sc = fuzzy(names[i], q)
            if sc >= 0:
                scored.append((-sc, i))
        if q != "":
            scored = sorted(scored)
        self.labels = []
        self.values = []
        self.hints = []
        for p in scored:
            if len(self.labels) >= 500:
                break
            self.labels.append(names[p[1]])
            self.values.append(values[p[1]])
            self.hints.append(hints[p[1]])
        self.sel = max(0, min(self.sel, len(self.labels) - 1))

    def selected(self) -> str:
        """The selected item's value.

        returns: the value, "" for none.
        """
        if self.sel < 0 or self.sel >= len(self.values):
            return ""
        return self.values[self.sel]

    def draw(var self, t: var Terminal, th: Theme) -> bool:
        """Draw the palette over the screen's top: its field (which takes
        the typing) and its items; up, down, page keys and the mouse move
        the selection.

        t: the terminal.
        th: the theme.
        returns: whether the query changed (the caller filters again).
        """
        var sw = t.size()[0]
        var sh = t.size()[1]
        var w = min(90, max(20, sw - 4))
        var rows = min(14, max(3, sh - 6))
        var h = rows + 3 if not self.prompt() else 3
        var r = Rect(max(0, (sw - w) / 2), 1, w, h)
        self.rect = r
        var before = self.query
        var title = "Go to line"
        match self.mode:
            case "files":
                title = "Go to file"
            case "commands":
                title = "Commands"
            case "themes":
                title = "Color theme: Enter keeps, Esc goes back"
            case "terminals":
                title = "New terminal: a shell, an agent, or type a command"
            case "new_file":
                title = "New file: its path in the project, Enter makes it"
            case "new_folder":
                title = "New folder: its path in the project, Enter makes it"
            case "tune_name":
                title = "Tuned theme: its name, Enter saves it, Esc goes on tuning"
            case _:
                pass
        with a = t.at(r):
            t.fill(Style(-1, th.panel, 0))
        with b = t.block(title, rect = r, focused = true):
            t.set_focus("palette.input")
            var ph = "type to filter" if not self.prompt() else ("line number" if self.mode == "goto" else ("name" if self.mode == "tune_name" else "path"))
            self.query = t.input("palette.input", self.query, placeholder = ph)
            if self.prompt():
                return self.query != before
            var inner = t.region()
            var list_top = inner.y + 1
            var n = len(self.labels)
            for e in t.take_events("mouse", Rect(inner.x, list_top, inner.w, rows)):
                if e.button == "wheel_up":
                    self.scroll = max(0, self.scroll - 3)
                elif e.button == "wheel_down":
                    self.scroll = max(0, min(self.scroll + 3, n - rows))
                elif e.action == "press" and e.button == "left":
                    var k = self.scroll + e.y - list_top
                    if k < n:
                        self.sel = k
                        self.clicked = true
            for kb in PALETTE_KEYS:
                if t.key(kb.key):
                    match kb.command:
                        case "palette_down":
                            self.sel = min(n - 1, self.sel + 1)
                        case "palette_up":
                            self.sel = max(0, self.sel - 1)
                        case "palette_page_down":
                            self.sel = min(n - 1, self.sel + rows)
                        case "palette_page_up":
                            self.sel = max(0, self.sel - rows)
                        case _:
                            pass
            self.sel = max(0, min(self.sel, n - 1))
            if self.sel < self.scroll:
                self.scroll = self.sel
            if self.sel >= self.scroll + rows:
                self.scroll = self.sel - rows + 1
            self.scroll = max(0, self.scroll)
            for i in range(rows):
                var k = self.scroll + i
                if k >= n:
                    break
                var st = Style(-1, th.sel, BOLD) if k == self.sel else Style(-1, th.panel, 0)
                var hint = self.hints[k]
                var room = inner.w - 2 - (text_width(hint) + 1 if hint != "" else 0)
                var label = truncate(self.labels[k], max(1, room))
                with row = t.at(Rect(inner.x, list_top + i, inner.w, 1)):
                    t.fill(st)
                    t.put(1, 0, label, st)
                    if hint != "":
                        t.put(
                            inner.w - text_width(hint) - 1,
                            0,
                            hint,
                            Style(th.muted, st.bg, ITALIC),
                        )
            if n == 0:
                t.put(1, 1, "no match", Style(th.muted, -1, ITALIC))
        return self.query != before

def __palette_keys() -> list[Binding]:
    """The palette's moving keys.

    returns: their bindings.
    """
    var out: list[Binding] = []
    for b in bindings():
        if b.context == "palette" and b.command != "palette_run" and b.command != "palette_close":
            out.append(b.clone())
    return out

def fuzzy(name: str, q: str) -> int:
    """How well a query matches a name: its letters in order, scored up
    for letters next to each other, at a word's start, and inside the
    last path component.

    name: the name.
    q: the query, in lower case ("" matches everything, score 0).
    returns: the score, -1 when it does not match.
    """
    if q == "":
        return 0
    var s = name.lower()
    var n = s.byte_len()
    var m = q.byte_len()
    var base = s.find("/") >= 0
    var last_slash = -1
    var i = 0
    while i < n:
        if s.byte(i) == 47:
            last_slash = i
        i += 1
    var score = 0
    var j = 0
    var prev = -2
    i = 0
    while i < n and j < m:
        if s.byte(i) == q.byte(j):
            score += 1
            if prev == i - 1:
                score += 5
            if i == 0 or s.byte(i - 1) == 47 or s.byte(i - 1) == 95 or s.byte(i - 1) == 46 or s.byte(i - 1) == 45 or s.byte(i - 1) == 32:
                score += 3
            if i > last_slash:
                score += 2
            prev = i
            j += 1
        i += 1
    if j < m:
        return -1
    var sub = s.find(q)
    if sub >= 0:
        score += 10
        if sub > last_slash:
            score += 10
    if base:
        score -= min(10, n / 10)
    return score
