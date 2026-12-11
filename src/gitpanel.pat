"""patedit.gitpanel: the sidebar's Git tab, as VS Code's Source Control:
the branch (ahead and behind its upstream), a commit message and the
commit button, then the files by section (merge conflicts, staged
changes, changes, untracked) with their status letters; a file's row
ends in its own + / - (stage / unstage) and, for an unstaged one, a
discard button before it; a section's title ends in the global ones
(every file of the section at once; D discards every unstaged file).

The panel draws and reads the keys and the mouse; what they ask for
comes back as an action ("open", "stage", "commit", ...) that the editor
carries out (`App.git_action`).
"""

from patty.term import Terminal
from patty.style import Style, BOLD, ITALIC
from patty.layout import Rect
from patty.input import Event, CTRL, ALT, SUPER
from patty.width import truncate, text_width
from theme import Theme
from proto import GitStatus, GitFile
from keys import lookup

private TITLES = [
    ("conflicts", "MERGE CONFLICTS"),
    ("staged", "STAGED CHANGES"),
    ("changes", "CHANGES"),
    ("untracked", "UNTRACKED"),
    ("unseen", "CHANGED SINCE LAST LOOK"),
]

class GitPanel:
    """The Git tab's state.

    st: the repository's status, as last read.
    busy: what a push, pull or fetch in progress says ("" when none).
    all: the files listed: the status's, then the files changed since the
    last look that git does not list (section "unseen").
    unseen: the files changed since the user last looked at them (a dot
    marks their rows).
    sel: the selected file (an index into `all`).
    scroll: the first list row shown.
    message: the commit message being written.
    editing: whether the message field takes the keys.
    confirm: the file whose discarding awaits a `y` (-1: none).
    confirm_sec: the section whose files' discarding awaits a `y`
    ("changes", "untracked" or "all" for both; "" when none).
    confirm_dirty: how many of those files are open in a tab with unsaved
    edits (the confirmation says so).
    dirty: whether the status must be read again (the watcher saw a
    change).
    refreshed_at: when it was last read.
    checked_at: when the git directory was last looked at.
    gdir: the repository's git directory ("" before it is known).
    stamp: its index's and HEAD's state when last read (a commit or a
    `git add` made outside patedit changes it).
    list_y: the screen row of the list's first row in the last frame.
    rows: the list's rows in the last frame: a file's index, or -1 for
    a section's title.
    """
    st: GitStatus = GitStatus()
    busy: str = ""
    all: list[GitFile] = []
    unseen: set[str] = set()
    sel: int = 0
    scroll: int = 0
    message: str = ""
    editing: bool = false
    confirm: int = -1
    confirm_sec: str = ""
    confirm_dirty: int = 0
    dirty: bool = true
    refreshed_at: float = -100.0
    checked_at: float = -100.0
    gdir: str = ""
    stamp: str = ""
    list_y: int = 0
    rows: list[int] = []

    def selected(self) -> Option[GitFile]:
        """The selected file.

        returns: the file, None when the list is empty.
        """
        if self.sel >= 0 and self.sel < len(self.all):
            return Some(self.all[self.sel].clone())
        return None

    def sync(var self, changed: list[str]):
        """Take the files changed since the last look: their rows get the
        dot, and those git does not list get a section of their own.

        changed: the files.
        """
        self.unseen = set()
        var listed: set[str] = set()
        for f in self.st.files:
            listed.add(f.path)
        self.all = self.st.files.clone()
        for c in changed:
            self.unseen.add(c)
            if not listed.contains(c):
                self.all.append(GitFile(c, "", "•", "unseen"))

    def count(self, section: str) -> int:
        """How many rows a section has.

        section: the section.
        returns: the count.
        """
        var n = 0
        for f in self.all:
            if f.section == section:
                n += 1
        return n

    def build_rows(var self):
        """The list's rows: each non-empty section's title, then its files."""
        self.rows = []
        for sec in TITLES:
            var first = true
            for i in range(len(self.all)):
                if self.all[i].section == sec[0]:
                    if first:
                        self.rows.append(-1)
                        first = false
                    self.rows.append(i)

    def discardable(self, sec: str) -> list[int]:
        """The files a discard of a section covers.

        sec: "changes", "untracked", or "all" (both).
        returns: their indexes in `all`.
        """
        var out: list[int] = []
        for i in range(len(self.all)):
            var s = self.all[i].section
            if s == "changes" or s == "untracked":
                if sec == "all" or sec == s:
                    out.append(i)
        return out

    def confirming(self) -> bool:
        """Whether a discard awaits its `y`.

        returns: true while it does.
        """
        return self.confirm >= 0 or self.confirm_sec != ""

    def cancel_confirm(var self):
        """Drop the discard that awaited its `y`."""
        self.confirm = -1
        self.confirm_sec = ""
        self.confirm_dirty = 0

    def confirm_lines(self) -> list[str]:
        """What the confirmation says: what is discarded or deleted, that
        it cannot be undone, and the open tabs with unsaved edits.

        returns: the lines (the keys' line excluded).
        """
        var out: list[str] = []
        if self.confirm_sec != "":
            var nc = 0
            var nu = 0
            for i in self.discardable(self.confirm_sec):
                if self.all[i].section == "untracked":
                    nu += 1
                else:
                    nc += 1
            if nc > 0:
                out.append(f"Discard {nc} changed file" + ("s" if nc > 1 else "") + "?")
            if nu > 0:
                out.append(f"Delete {nu} untracked file" + ("s" if nu > 1 else "") + "?")
        elif self.confirm >= 0 and self.confirm < len(self.all):
            var f = self.all[self.confirm].clone()
            var what = "Delete untracked " if f.section == "untracked" else "Discard changes to "
            out.append(what + f.path + "?")
        out.append("This cannot be undone.")
        if self.confirm_dirty > 0:
            out.append("A tab has unsaved edits:")
            out.append("k keeps yours, t disk's")
        return out

    def clamp(var self):
        """Keep the selection inside the list."""
        self.sel = max(0, min(self.sel, len(self.all) - 1))
        if self.confirm >= len(self.all):
            self.confirm = -1

    def branch_line(self) -> str:
        """The branch, and how far it is from its upstream.

        returns: the text.
        """
        var b = "⎇ " + self.st.branch
        if self.st.oid == "":
            b = b + " (no commit yet)"
        if self.st.upstream != "":
            b = b + f"  ↑{self.st.ahead} ↓{self.st.behind}"
        return b

    def key(var self, e: Event) -> str:
        """A key while the panel has the focus (not the message field).

        e: the key.
        returns: the action ("" for none).
        """
        var spec = e.spec()
        var text = e.text if e.mods & (CTRL | ALT | SUPER) == 0 else ""
        if self.confirming():
            var yes = text == "y" or text == "Y"
            if not yes:
                self.cancel_confirm()
                return "cancel"
            return "discard_yes"
        var n = len(self.all)
        var cmd = lookup("git", text) if text != "" else ""
        if cmd == "":
            cmd = lookup("git", spec)
        match cmd:
            case "git_up":
                self.sel = max(0, self.sel - 1)
                return "move"
            case "git_down":
                self.sel = min(n - 1, self.sel + 1)
                return "move"
            case "git_page_up":
                self.sel = max(0, self.sel - 10)
                return "move"
            case "git_page_down":
                self.sel = min(n - 1, self.sel + 10)
                return "move"
            case "git_first":
                self.sel = 0
                return "move"
            case "git_last":
                self.sel = n - 1
                return "move"
            case "git_message":
                self.editing = true
                return "edit"
            case "":
                return ""
            case _:
                # the editor's action: the command without its "git_"
                return cmd.byte_slice(4, cmd.byte_len())

    def draw(var self, t: var Terminal, r: Rect, th: Theme, focused: bool) -> str:
        """Draw the panel and read its mouse (and the message field's keys
        while it is edited).

        t: the terminal.
        r: the panel's rectangle.
        th: the theme.
        focused: whether the sidebar has the focus.
        returns: the action the mouse or the field asked for ("" for
        none).
        """
        var action = ""
        if r.h < 1 or r.w < 4:
            return action
        if not self.st.repo:
            with a = t.at(r):
                if self.st.error != "":
                    t.put(1, 0, truncate(self.st.error, max(1, r.w - 2)), Style(th.red(), -1, 0))
                else:
                    t.put(1, 0, "not a git repository", Style(th.muted, -1, ITALIC))
                    t.put(1, 1, "(the project's directory", Style(th.muted, -1, ITALIC))
                    t.put(1, 2, "is not in one)", Style(th.muted, -1, ITALIC))
            return action
        # the branch, and push and pull (or what runs)
        var right = self.busy if self.busy != "" else "↑Push ↓Pull"
        var rw = text_width(right)
        with a = t.at(Rect(r.x, r.y, r.w, 1)):
            t.put(
                1,
                0,
                truncate(self.branch_line(), max(1, r.w - rw - 3)),
                Style(th.accent, -1, BOLD),
            )
            if self.busy != "":
                t.put(max(1, r.w - rw - 1), 0, right, Style(th.yellow(), -1, ITALIC))
            else:
                t.put(r.w - rw - 1, 0, "↑Push", Style(th.fg, th.line, 0))
                t.put(r.w - 6, 0, "↓Pull", Style(th.fg, th.line, 0))
        if self.busy == "":
            if t.clicked(Rect(r.x + r.w - rw - 1, r.y, 5, 1)):
                action = "push"
            elif t.clicked(Rect(r.x + r.w - 6, r.y, 5, 1)):
                action = "pull"
        # the message field
        if r.h >= 2:
            with m = t.at(Rect(r.x + 1, r.y + 1, max(1, r.w - 2), 1)):
                if self.editing and focused:
                    t.set_focus("git.msg")
                var ph = "message: c, then Enter commits" if not self.editing else "commit message"
                self.message = t.input("git.msg", self.message, placeholder = ph)
            if self.editing and focused:
                if t.key("enter") or t.key("ctrl+enter"):
                    action = "commit"
                elif t.key("esc"):
                    self.editing = false
            elif t.focused("git.msg") and not self.editing:
                # a click in the field starts editing
                self.editing = true
        # the commit button and the keys
        var btn = Rect(r.x + 1, r.y + 2, min(r.w - 1, 10), 1)
        if r.h >= 3:
            var nst = self.st.count("staged")
            with b = t.at(Rect(r.x, r.y + 2, r.w, 1)):
                var bst = Style(th.on_accent(), th.accent, BOLD) if nst > 0 else Style(th.muted, th.line, 0)
                t.put(1, 0, " ✓ Commit ", bst)
                t.put(12, 0, "s/u stage S/U all d/D discard", Style(th.muted, -1, 0))
            if t.clicked(btn):
                action = "commit"
        # the list
        var top = r.y + 4
        var h = r.h - 4
        var cl = self.confirm_lines() if self.confirming() else []
        if self.confirming():
            h -= len(cl) + 1
        self.list_y = top
        self.build_rows()
        self.clamp()
        var nrows = len(self.rows)
        # the selected file's row in view
        var srow = 0
        for k in range(nrows):
            if self.rows[k] == self.sel:
                srow = k
        if srow < self.scroll + 1:
            self.scroll = max(0, srow - 1)
        if srow >= self.scroll + h:
            self.scroll = srow - h + 1
        self.scroll = max(0, min(self.scroll, max(0, nrows - h)))
        var lr = Rect(r.x, top, r.w, max(0, h))
        for e in t.take_events("mouse", lr):
            if e.button == "wheel_up":
                self.scroll = max(0, self.scroll - 3)
            elif e.button == "wheel_down":
                self.scroll = max(0, min(self.scroll + 3, nrows - h))
            elif e.action == "press" and e.button == "left":
                var k = self.scroll + e.y - top
                if k < nrows and self.rows[k] >= 0:
                    self.sel = self.rows[k]
                    var f = self.all[self.sel].clone()
                    if e.x >= r.x + r.w - 2 and f.section != "unseen":
                        action = "unstage" if f.section == "staged" else "stage"
                    elif (
                        e.x >= r.x + r.w - 4
                        and e.x < r.x + r.w - 2
                        and (f.section == "changes" or f.section == "untracked")
                    ):
                        # the discard button (asks first)
                        action = "discard"
                    else:
                        action = "open"
                elif 0 <= k and k < nrows and self.rows[k] == -1 and e.x >= r.x + r.w - 4:
                    # a section title's buttons: every file of the section
                    # at once (the title is followed by its files)
                    var sec = self.all[self.rows[k + 1]].section
                    if e.x >= r.x + r.w - 2:
                        if sec == "staged":
                            action = "unstage_all"
                        elif sec != "unseen":
                            action = "stage_all"
                    elif sec == "changes" or sec == "untracked":
                        action = "discard_sec:" + sec
        if nrows == 0:
            with a = t.at(Rect(r.x, top, r.w, 1)):
                t.put(1, 0, "no changes", Style(th.muted, -1, ITALIC))
        with a = t.at(lr):
            for y in range(max(0, h)):
                var k = self.scroll + y
                if k >= nrows:
                    break
                var fi = self.rows[k]
                if fi < 0:
                    # a section's title: the section of the next row
                    var sec = self.all[self.rows[k + 1]].section
                    var title = ""
                    for tt in TITLES:
                        if tt[0] == sec:
                            title = tt[1]
                    t.put(0, y, f"{title} ({self.count(sec)})", Style(th.muted, -1, BOLD))
                    if sec == "changes" or sec == "untracked":
                        # the section's global discard
                        t.put(r.w - 4, y, "↶", Style(th.muted, -1, BOLD))
                    if sec != "unseen":
                        # the section's global + / - (stage / unstage all)
                        t.put(
                            r.w - 2,
                            y,
                            "−" if sec == "staged" else "+",
                            Style(th.muted, -1, BOLD),
                        )
                    continue
                var f = self.all[fi].clone()
                var bg = -1
                if fi == self.sel:
                    bg = th.sel if focused else th.line
                    with line = t.at(Rect(r.x, top + y, r.w, 1)):
                        t.fill(Style(-1, bg, 0))
                var lc = th.yellow()
                match f.letter:
                    case "A":
                        lc = th.green()
                    case "U":
                        lc = th.green()
                    case "D":
                        lc = th.red()
                    case "R":
                        lc = th.accent
                    case _:
                        pass
                if f.section == "conflicts":
                    lc = th.red()
                if f.section == "unseen":
                    lc = th.accent
                if self.unseen.contains(f.path):
                    t.put(0, y, "●", Style(th.accent, bg, 0))
                var lw = text_width(f.letter)
                t.put(1, y, f.letter, Style(lc, bg, BOLD))
                var name = f.path
                if f.orig != "":
                    name = f.orig + " → " + f.path
                var unstaged = f.section == "changes" or f.section == "untracked"
                t.put(
                    2 + lw,
                    y,
                    truncate(name, max(1, r.w - (7 if unstaged else 5) - lw)),
                    Style(-1, bg, 0),
                )
                if unstaged:
                    t.put(r.w - 4, y, "↶", Style(th.muted, bg, BOLD))
                if f.section != "unseen":
                    t.put(
                        r.w - 2,
                        y,
                        "−" if f.section == "staged" else "+",
                        Style(th.muted, bg, BOLD),
                    )
        if self.confirming():
            var n = len(cl) + 1
            with a = t.at(Rect(r.x, r.y + r.h - n, r.w, n)):
                t.fill(Style(-1, th.panel, 0))
                for j in range(len(cl)):
                    t.put(
                        1,
                        j,
                        truncate(cl[j], max(1, r.w - 2)),
                        Style(th.red(), th.panel, BOLD) if j == 0 else Style(th.fg, th.panel, 0),
                    )
                t.put(1, n - 1, "y: yes   any other key: no", Style(th.fg, th.panel, 0))
        return action
