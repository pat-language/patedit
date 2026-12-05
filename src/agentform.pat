"""patedit.agentform: the *New agent* form, over the screen's top like
the palette: a name, the command starting the agent and the one resuming
it (`{session}` in them: the tab's session id). Tab, Shift+Tab, Up and
Down move between the fields; Enter saves, Esc cancels."""

from patty.term import Terminal
from patty.style import Style, BOLD, ITALIC
from patty.layout import Rect
from theme import Theme

# the fields' widget ids, in order
private FIELDS = ["agentform.name", "agentform.start", "agentform.resume"]

class AgentForm:
    """The form's state.

    open: whether it shows.
    name: the agent's name.
    start: its starting command.
    resume: its resuming command.
    field: the focused field (0 name, 1 start, 2 resume).
    error: why the last Enter did not save ("" for none).
    rect: where it was drawn.
    """
    open: bool = false
    name: str = ""
    start: str = ""
    resume: str = ""
    field: int = 0
    error: str = ""
    rect: Rect = Rect(0, 0, 0, 0)

    def show(var self):
        """Open the form, its commands prefilled for Claude Code."""
        self.open = true
        self.name = ""
        self.start = "claude --session-id {session}"
        self.resume = "claude --resume {session}"
        self.field = 0
        self.error = ""

    def close(var self):
        """Close the form."""
        self.open = false
        self.error = ""

    def draw(var self, t: var Terminal, th: Theme) -> str:
        """Draw the form and take its keys.

        t: the terminal.
        th: the theme.
        returns: "save" (Enter), "cancel" (Esc) or "".
        """
        var act = ""
        var sw = t.size()[0]
        var w = min(90, max(30, sw - 4))
        var r = Rect(max(0, (sw - w) / 2), 1, w, 8)
        self.rect = r
        with a = t.at(r):
            t.fill(Style(-1, th.panel, 0))
        with b = t.block("New agent: Enter saves, Esc cancels", rect = r, focused = true):
            t.set_focus(FIELDS[self.field])
            with r1 = t.row(1):
                t.label("Name   ", Style(th.muted, -1, 0))
                self.name = t.input(FIELDS[0], self.name, placeholder = "e.g. Claude Work")
            with r2 = t.row(1):
                t.label("Start  ", Style(th.muted, -1, 0))
                self.start = t.input(FIELDS[1], self.start)
            with r3 = t.row(1):
                t.label("Resume ", Style(th.muted, -1, 0))
                self.resume = t.input(FIELDS[2], self.resume, placeholder = "none: start afresh")
            for k in range(3):
                if t.focused(FIELDS[k]):
                    self.field = k
            # after the fields: the text typed before a Tab or an Enter in
            # this frame went to the field it was typed in
            if t.key("esc"):
                act = "cancel"
            elif t.key("enter"):
                act = "save"
            if t.key("tab") or t.key("down"):
                self.field = (self.field + 1) % 3
            if t.key("shift+tab") or t.key("up"):
                self.field = (self.field + 2) % 3
            t.space()
            if self.error != "":
                t.label("needs " + self.error, Style(th.accent, -1, BOLD))
            else:
                t.label(
                    "{session}: the tab's own session id, the same in both commands",
                    Style(th.muted, -1, ITALIC),
                )
        return act
