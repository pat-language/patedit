"""patedit.help: the help screen (F1): every key, grouped by where it
works, read from the key table (keys.pat) the editor dispatches on, so
it cannot drift; the lines that are not bindings (the mouse, what a
terminal does with keys) come from the table's notes. Type to filter;
two columns when the screen is wide."""

from patty.term import Terminal
from patty.style import Style, BOLD, ITALIC
from patty.layout import Rect
from patty.width import truncate, text_width
from theme import Theme
from keys import bindings, help_title, help_contexts, help_notes, key_label

@clone
class HelpLine:
    """A line of the help.

    context: its group.
    key: the keys (empty on a group's title).
    text: what they do, or the group's title.
    """
    context: str
    key: str
    text: str

def help_lines() -> list[HelpLine]:
    """Every line of the help: per group, its title, then each command's
    keys (in the table's order) and the notes.

    returns: the lines.
    """
    var out: list[HelpLine] = []
    var bs = bindings()
    for ctx in help_contexts():
        var group: list[HelpLine] = []
        var done: list[str] = []
        for b in bs:
            if b.context != ctx[0] or done.contains(b.command):
                continue
            done.append(b.command)
            var keys: list[str] = []
            for c in bs:
                if c.context == ctx[0] and c.command == b.command:
                    keys.append(key_label(c.key))
            group.append(HelpLine(ctx[0], " / ".join(keys), help_title(b.command)))
        for n in help_notes():
            if n[0] == ctx[0]:
                group.append(HelpLine(n[0], n[1], n[2]))
        if len(group) > 0:
            out.append(HelpLine(ctx[0], "", ctx[1]))
            for g in move group:
                out.append(move g)
    return out

class Help:
    """The help screen's state.

    open: whether it shows.
    query: the filter typed.
    scroll: the first row shown.
    lines: every line.
    """
    open: bool = false
    query: str = ""
    scroll: int = 0
    lines: list[HelpLine] = []

    def show(var self):
        """Open the help."""
        self.open = true
        self.query = ""
        self.scroll = 0
        if len(self.lines) == 0:
            self.lines = help_lines()

    def shown(self) -> list[HelpLine]:
        """The lines the filter keeps (a group's title with its kept
        lines).

        returns: the lines.
        """
        var q = self.query.trim().lower()
        if q == "":
            return self.lines.clone()
        var out: list[HelpLine] = []
        var title = HelpLine("", "", "")
        var title_out = false
        for l in self.lines:
            if l.key == "":
                title = l.clone()
                title_out = false
                continue
            if (l.key + " " + l.text + " " + title.text).lower().contains(q):
                if not title_out:
                    out.append(title.clone())
                    title_out = true
                out.append(l.clone())
        return out

    def draw(var self, t: var Terminal, th: Theme, page_keys: list[(str, str)]) -> bool:
        """Draw the help over the screen and read its keys.

        t: the terminal.
        th: the theme.
        page_keys: the help's own keys and commands (keys.pat).
        returns: whether it closed.
        """
        var sw = t.size()[0]
        var sh = t.size()[1]
        var r = Rect(1, 1, max(20, sw - 2), max(6, sh - 3))
        with a = t.at(r):
            t.fill(Style(-1, th.panel, 0))
        var closed = false
        with b = t.block("Keyboard shortcuts: type to filter, Esc or F1 closes", rect = r, focused = true):
            t.set_focus("help.input")
            var before = self.query
            self.query = t.input("help.input", self.query, placeholder = "filter")
            if self.query != before:
                self.scroll = 0
            var lines = self.shown()
            var inner = t.region()
            var top = inner.y + 1
            var h = max(1, inner.h - 1)
            var two = inner.w >= 110
            var cols = 2 if two else 1
            var cw = inner.w / cols
            var per = h * cols
            var n = len(lines)
            for pk in page_keys:
                if t.key(pk[0]):
                    match pk[1]:
                        case "help_close":
                            closed = true
                        case "help_up":
                            self.scroll -= 1
                        case "help_down":
                            self.scroll += 1
                        case "help_page_up":
                            self.scroll -= h
                        case "help_page_down":
                            self.scroll += h
                        case _:
                            pass
            for e in t.take_events("mouse", inner):
                if e.button == "wheel_up":
                    self.scroll -= 3
                elif e.button == "wheel_down":
                    self.scroll += 3
            # in two columns the rows scroll together: a column's height at
            # a time
            self.scroll = max(0, min(self.scroll, max(0, n - per)))
            var kw = 0
            for l in lines:
                if l.key != "":
                    kw = max(kw, text_width(l.key))
            kw = min(kw, max(8, cw / 2 - 2))
            for i in range(per):
                var k = self.scroll + i
                if k >= n:
                    break
                var col = i / h
                var y = top + i % h
                var x = inner.x + col * cw
                var l = lines[k].clone()
                with row = t.at(Rect(x, y, max(1, cw - 1), 1)):
                    if l.key == "":
                        t.put(0, 0, truncate(l.text, max(1, cw - 2)), Style(th.accent, th.panel, BOLD))
                    else:
                        t.put(1, 0, truncate(l.key, kw), Style(th.syntax[4], th.panel, 0))
                        t.put(kw + 3, 0, truncate(l.text, max(1, cw - kw - 5)), Style(th.fg, th.panel, 0))
            if n == 0:
                t.put(1, 1, "no match", Style(th.muted, -1, ITALIC))
        if closed:
            self.open = false
        return closed
