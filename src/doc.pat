"""patedit.doc: an open file: its text, cursor and selection, undo and
redo, the edits the editor's commands make.

Positions are a line and a byte offset in it; the cursor moves by
grapheme clusters (a combining mark, an emoji with its modifiers, a
flag is one step) and up and down by display columns (wide characters
take two, a tab runs to the next multiple of `TAB`).
"""

from patty.width import graphemes, grapheme_width
from std.time import perf_counter
from textbuf import TextBuf, text_buf
from matcher import Matcher, matcher

from wrap import TAB, breaks, indent_width, row_of, row_x, row_col

@copy
class Pos:
    """A place in a text.

    line: the line, from 0.
    col: the byte offset in the line.
    """
    line: int
    col: int

    def before(self, o: Pos) -> bool:
        """Whether this place comes before another.

        o: the other place.
        returns: true when strictly before.
        """
        return self.line < o.line or (self.line == o.line and self.col < o.col)

    def same(self, o: Pos) -> bool:
        """Whether two places are the same.

        o: the other place.
        returns: true when equal.
        """
        return self.line == o.line and self.col == o.col

@clone
class Edit:
    """One change, as undo replays it.

    start: where the change starts.
    old: the text it removed.
    new: the text it put there.
    cur_before: the cursor before it.
    anchor_before: the selection's anchor before it.
    group: the undo group (undo takes back a whole group).
    """
    start: Pos
    old: str
    new: str
    cur_before: Pos
    anchor_before: Pos
    group: int

def end_of(start: Pos, text: str) -> Pos:
    """Where a text inserted at a place ends.

    start: the place.
    text: the text.
    returns: the place after its last character.
    """
    var parts = text.split("\n")
    if len(parts) == 1:
        return Pos(start.line, start.col + text.byte_len())
    return Pos(start.line + len(parts) - 1, parts[len(parts) - 1].byte_len())

def clusters(s: str) -> list[int]:
    """The byte offsets where a line's grapheme clusters start, and its
    length last.

    s: the line.
    returns: the offsets.
    """
    var out: list[int] = []
    var n = s.byte_len()
    if n == len(s):
        for i in range(n + 1):
            out.append(i)
        return out
    var off = 0
    for g in graphemes(s):
        out.append(off)
        off += g.byte_len()
    out.append(off)
    return out

def col_to_x(s: str, col: int) -> int:
    """The display column of a byte offset in a line (tabs expanded,
    wide clusters two cells).

    s: the line.
    col: the byte offset.
    returns: the column.
    """
    var n = s.byte_len()
    if n == len(s) and s.find("\t") < 0:
        return min(col, n)
    var x = 0
    var off = 0
    for g in graphemes(s):
        if off >= col:
            break
        if g == "\t":
            x = (x / TAB + 1) * TAB
        else:
            x += grapheme_width(g)
        off += g.byte_len()
    return x

def x_to_col(s: str, x: int) -> int:
    """The byte offset of the cluster at a display column (the nearest
    start, never inside a cluster).

    s: the line.
    x: the column.
    returns: the byte offset.
    """
    var n = s.byte_len()
    if n == len(s) and s.find("\t") < 0:
        return max(0, min(x, n))
    var cx = 0
    var off = 0
    for g in graphemes(s):
        var w = (cx / TAB + 1) * TAB - cx if g == "\t" else grapheme_width(g)
        if cx + w > x:
            if x - cx > w / 2 and w > 1:
                return off + g.byte_len()
            return off
        cx += w
        off += g.byte_len()
    return off

def spaces(n: int) -> str:
    """A run of spaces.

    n: how many.
    returns: the spaces.
    """
    var parts: list[str] = []
    for i in range(n):
        parts.append(" ")
    return "".join(parts)

def __is_word(c: str) -> bool:
    """Whether a cluster belongs to a word (letters, digits, `_`, and
    every character beyond ASCII).

    c: the cluster.
    returns: true for a word character.
    """
    if c.byte_len() > 1:
        return true
    if c == "":
        return false
    var ch = c[0]
    return (
        (ch >= 'a' and ch <= 'z')
        or (ch >= 'A' and ch <= 'Z')
        or (ch >= '0' and ch <= '9')
        or ch == '_'
    )

def leading_ws(s: str) -> str:
    """A line's indentation.

    s: the line.
    returns: its leading spaces and tabs.
    """
    var i = 0
    var n = s.byte_len()
    while i < n and (s.byte(i) == 32 or s.byte(i) == 9):
        i += 1
    return s.byte_slice(0, i)

@clone
class DocOp:
    """An edit as the server's working copy takes it: the text between
    two places replaced, making a version.

    version: the version it makes.
    l0: the first line replaced.
    c0: the byte where the replaced text starts in it.
    l1: the last line replaced.
    c1: the byte where it ends in that line.
    text: the new text.
    """
    version: int
    l0: int
    c0: int
    l1: int
    c1: int
    text: str

class Doc:
    """An open file.

    id: a number of its own (its highlighting parse is kept by it).
    path: its absolute path ("" for a scratch buffer).
    name: its name as shown (relative to the project).
    buf: its lines.
    crlf: whether the file's line breaks are CR LF (kept when saved).
    use_tabs: whether its indentation is tabs.
    cur: the cursor.
    anchor: the selection's other end (the cursor's place: none).
    want_x: the display column up and down keep (-1: the cursor's).
    scroll_y: the first line shown.
    scroll_x: the first display column shown.
    undos: the changes undo takes back.
    redos: the changes redo makes again.
    group: the current undo group.
    last_kind: the kind of the last change ("type", "delete", ...).
    last_time: when the last change was made.
    version: a counter bumped by every change.
    saved_version: the version last saved or loaded.
    disk_stat: the file's state on disk when last read or written
    (`pe_stat`'s text).
    preview: whether it is a preview tab (follow mode replaces it).
    pinned: whether the tab is pinned (follow mode leaves it shown).
    readonly: whether it cannot be edited (a binary or unreadable file).
    conflict: whether the file changed on disk under unsaved edits (the
    pane shows the difference until the user chooses).
    theirs: the text on disk in a conflict.
    conflict_scroll: the first line of the conflict's diff shown.
    conflict_diff: the unified diff from the buffer to the disk's text.
    reveal: whether the next draw scrolls to show the cursor.
    hl_version: the version last parsed for highlighting.
    hl_time: when it was parsed.
    hl_native: whether tree-sitter parses it.
    lex_states: the lexer's state at each line's start, valid up to
    `lex_valid`.
    lex_valid: the lines whose state is known.
    lex_version: the version the states belong to.
    marks: a change mark per line (since the user last looked).
    marks_version: the version the marks belong to (-1: to compute).
    wrap: whether long lines wrap at the pane's width (soft wrap).
    wrap_w: the text's width when last drawn (the rows' width; 0 before).
    after: whether the cursor, at the start of a wrapped row, shows at the
    end of the row before (after End).
    scroll_sub: the first screen row of the first line shown.
    shown_at: when it last became the shown tab.
    tracked: whether its edits are recorded for the server (a file the
    server holds a working copy of).
    ops: the edits recorded and not sent yet.
    """
    id: int
    path: str
    name: str
    buf: TextBuf
    crlf: bool = false
    use_tabs: bool = false
    cur: Pos = Pos(0, 0)
    anchor: Pos = Pos(0, 0)
    want_x: int = -1
    scroll_y: int = 0
    scroll_x: int = 0
    undos: list[Edit] = []
    redos: list[Edit] = []
    group: int = 0
    last_kind: str = ""
    last_time: float = 0.0
    version: int = 0
    saved_version: int = 0
    disk_stat: str = ""
    preview: bool = false
    pinned: bool = false
    readonly: bool = false
    conflict: bool = false
    theirs: str = ""
    conflict_scroll: int = 0
    conflict_diff: list[str] = []
    reveal: bool = true
    hl_version: int = -1
    hl_time: float = 0.0
    hl_native: bool = false
    lex_states: list[int] = []
    lex_valid: int = 0
    lex_version: int = -1
    marks: list[int] = []
    marks_version: int = -1
    wrap: bool = true
    wrap_w: int = 0
    after: bool = false
    scroll_sub: int = 0
    shown_at: float = 0.0
    tracked: bool = false
    ops: list[DocOp] = []
    # ---- reading ------------------------------------------------------

    def line(self, i: int) -> str:
        """A line's text.

        i: its index.
        returns: the text ("" beyond the end).
        """
        return self.buf.line(i)

    def line_count(self) -> int:
        """The number of lines.

        returns: the count.
        """
        return self.buf.line_count()

    def text(self) -> str:
        """The whole text, with line feeds.

        returns: the text.
        """
        return self.buf.text()

    def dirty(self) -> bool:
        """Whether it has changes not saved.

        returns: true when changed since the last save or load.
        """
        return self.version != self.saved_version

    def has_sel(self) -> bool:
        """Whether some text is selected.

        returns: true when the anchor is not at the cursor.
        """
        return not self.cur.same(self.anchor)

    def sel_range(self) -> (Pos, Pos):
        """The selection, its start first.

        returns: its start and end.
        """
        if self.anchor.before(self.cur):
            return (self.anchor, self.cur)
        return (self.cur, self.anchor)

    def clamp(self, p: Pos) -> Pos:
        """A place held inside the text, on a cluster's start.

        p: the place.
        returns: the place inside.
        """
        var l = max(0, min(p.line, self.line_count() - 1))
        var s = self.line(l)
        var n = s.byte_len()
        var c = max(0, min(p.col, n))
        # never inside a character's bytes
        while c > 0 and c < n and s.byte(c) & 192 == 128:
            c -= 1
        return Pos(l, c)

    def text_range(self, a: Pos, b: Pos) -> str:
        """The text between two places.

        a: the start.
        b: the end (after a).
        returns: the text, with line feeds.
        """
        if a.line == b.line:
            return self.line(a.line).byte_slice(a.col, b.col)
        var ls = self.buf.lines(a.line, b.line + 1)
        var parts: list[str] = [ls[0].byte_slice(a.col, ls[0].byte_len())]
        for i in range(1, len(ls) - 1):
            parts.append(ls[i])
        parts.append(ls[len(ls) - 1].byte_slice(0, b.col))
        return "\n".join(parts)

    def selected_text(self) -> str:
        """The selected text.

        returns: the text ("" for none).
        """
        var r = self.sel_range()
        return self.text_range(r[0], r[1])

    def cursor_x(self) -> int:
        """The cursor's display column.

        returns: the column.
        """
        return col_to_x(self.line(self.cur.line), self.cur.col)

    # ---- changing -----------------------------------------------------

    def __apply(var self, a: Pos, b: Pos, text: str) -> Pos:
        """Replace the text between two places, without undo.

        a: the start.
        b: the end.
        text: the new text.
        returns: where the new text ends.
        """
        var first = self.line(a.line)
        var last = self.line(b.line)
        var joined = first.byte_slice(0, a.col) + text + last.byte_slice(b.col, last.byte_len())
        self.buf.replace_lines(a.line, b.line + 1, joined.split("\n"))
        self.version += 1
        if self.tracked:
            self.ops.append(DocOp(self.version, a.line, a.col, b.line, b.col, text))
        self.lex_valid = min(self.lex_valid, a.line)
        self.reveal = true
        return end_of(a, text)

    def take_ops(var self) -> list[DocOp]:
        """The edits recorded since the last call, in order.

        returns: them.
        """
        var o = self.ops.clone()
        self.ops = []
        return o

    def replace(var self, a: Pos, b: Pos, text: str, kind: str = "edit") -> Pos:
        """Replace the text between two places: the change is recorded for
        undo (joined to the previous one when both are typing or deleting
        close together), the cursor goes to its end, redo is forgotten.

        a: the start.
        b: the end.
        text: the new text.
        kind: "type" and "delete" changes group with the previous change
        of their kind; any other starts a group.
        returns: where the new text ends.
        """
        var now = perf_counter()
        var join = (
            (kind == "type" or kind == "delete")
            and kind == self.last_kind
            and now - self.last_time < 1.5
            and len(self.undos) > 0
            and not self.has_sel()
        )
        if join and kind == "type" and text.contains("\n"):
            join = false
        if not join:
            self.group += 1
        var old = self.text_range(a, b)
        self.undos.append(Edit(a, old, text, self.cur, self.anchor, self.group))
        self.redos = []
        var e = self.__apply(a, b, text)
        self.cur = e
        self.anchor = e
        self.want_x = -1
        self.last_kind = kind
        self.last_time = now
        return e

    def break_group(var self):
        """End the current undo group: the next change starts one."""
        self.last_kind = ""

    def undo(var self) -> bool:
        """Take back the last group of changes.

        returns: whether there was one.
        """
        if len(self.undos) == 0:
            return false
        var g = self.undos[len(self.undos) - 1].group
        while len(self.undos) > 0 and self.undos[len(self.undos) - 1].group == g:
            match self.undos.pop():
                case Some(e):
                    self.__apply(e.start, end_of(e.start, e.new), e.old)
                    self.cur = e.cur_before
                    self.anchor = e.anchor_before
                    self.redos.append(e)
                case None:
                    pass
        self.last_kind = ""
        self.want_x = -1
        return true

    def redo(var self) -> bool:
        """Make the last group taken back again.

        returns: whether there was one.
        """
        if len(self.redos) == 0:
            return false
        var g = self.redos[len(self.redos) - 1].group
        while len(self.redos) > 0 and self.redos[len(self.redos) - 1].group == g:
            match self.redos.pop():
                case Some(e):
                    var end = self.__apply(e.start, end_of(e.start, e.old), e.new)
                    self.cur = end
                    self.anchor = end
                    self.undos.append(e)
                case None:
                    pass
        self.last_kind = ""
        self.want_x = -1
        return true

    def insert(var self, text: str, kind: str = "type"):
        """Type or paste a text: it replaces the selection, or goes at the
        cursor.

        text: the text (line feeds split lines; CR LF and CR are made line
        feeds).
        kind: the change's kind for undo grouping.
        """
        var t = text.replace("\r\n", "\n").replace("\r", "\n")
        var r = self.sel_range()
        self.replace(r[0], r[1], t, kind)

    def delete_sel(var self) -> bool:
        """Delete the selection.

        returns: whether there was one.
        """
        if not self.has_sel():
            return false
        var r = self.sel_range()
        self.replace(r[0], r[1], "", "cut")
        return true

    def backspace(var self):
        """Delete the selection, or the cluster before the cursor (joining
        the line with the previous one at its start)."""
        if self.delete_sel():
            return
        var p = self.cur
        if p.col == 0:
            if p.line == 0:
                return
            var prev = self.line(p.line - 1)
            self.replace(Pos(p.line - 1, prev.byte_len()), p, "", "delete")
            return
        var s = self.line(p.line)
        var cs = clusters(s)
        var start = 0
        for c in cs:
            if c < p.col:
                start = c
        # inside the indentation: back to the previous tab stop
        var ws = leading_ws(s)
        if not self.use_tabs and p.col <= ws.byte_len() and p.col > 0 and ws.find("\t") < 0:
            var stop = ((p.col - 1) / TAB) * TAB
            start = max(stop, 0)
        self.replace(Pos(p.line, start), p, "", "delete")

    def delete_forward(var self):
        """Delete the selection, or the cluster after the cursor (joining
        the next line at the line's end)."""
        if self.delete_sel():
            return
        var p = self.cur
        var s = self.line(p.line)
        if p.col >= s.byte_len():
            if p.line + 1 >= self.line_count():
                return
            self.replace(p, Pos(p.line + 1, 0), "", "delete")
            return
        var cs = clusters(s)
        var end = s.byte_len()
        for c in cs:
            if c > p.col and c < end:
                end = c
        self.replace(p, Pos(p.line, end), "", "delete")

    def delete_word_back(var self):
        """Delete the selection, or back to the start of the word before
        the cursor."""
        if self.delete_sel():
            return
        var c = self.cur
        var to = self.__word_left(c)
        self.replace(to, c, "", "edit")

    def delete_word_forward(var self):
        """Delete the selection, or to the end of the word after the
        cursor."""
        if self.delete_sel():
            return
        var c = self.cur
        var to = self.__word_right(c)
        self.replace(c, to, "", "edit")

    def indent_unit(self) -> str:
        """One level of indentation.

        returns: a tab, or TAB spaces.
        """
        return "\t" if self.use_tabs else spaces(TAB)

    def is_markdown(self) -> bool:
        """Whether the document is Markdown (by its name).

        returns: true for `.md` and `.markdown`.
        """
        var n = self.name.lower()
        return n.ends_with(".md") or n.ends_with(".markdown")

    def newline(var self):
        """Break the line at the cursor, the new line indented as the
        current one: in code one level more after `:`, `{`, `(` or `[`; in
        Markdown a list item, a task, a quote or a table row continues
        (`md_newline`)."""
        var r = self.sel_range()
        var md = self.is_markdown() and not self.in_fence(r[0].line)
        if md and self.md_newline():
            return
        var s = self.line(r[0].line)
        var ind = leading_ws(s)
        var before = s.byte_slice(0, r[0].col).trim()
        var opens = (
            before.ends_with(":")
            or before.ends_with("{")
            or before.ends_with("(")
            or before.ends_with("[")
        )
        if opens and not md:
            ind = ind + self.indent_unit()
        if r[0].col <= leading_ws(s).byte_len():
            ind = s.byte_slice(0, r[0].col)
        self.replace(r[0], r[1], "\n" + ind, "edit")

    def in_fence(self, line: int) -> bool:
        """Whether a line of a Markdown document is inside a fenced code
        block (an odd number of ``` or ~~~ fences above it).

        line: the line.
        returns: true inside a fence.
        """
        var open = false
        for l in range(min(line, self.line_count())):
            var t = self.line(l).trim()
            if t.starts_with("```") or t.starts_with("~~~"):
                open = not open
        return open

    def md_newline(var self) -> bool:
        """Enter in Markdown, with no selection, after a list item's marker
        (`-`, `*`, `+`, `1.`, `1)`, a task's `[ ]`), a quote's `>` or at the
        end of a table row: the next line starts the same way (the next
        number, an unchecked task, a row of empty cells). On an item, a
        quote or a row left empty, Enter ends the list instead: the line
        is cleared.

        returns: whether it handled the key (else a plain new line).
        """
        if self.has_sel():
            return false
        var c = self.cur
        var s = self.line(c.line)
        var ind = leading_ws(s)
        var rest = s.byte_slice(ind.byte_len(), s.byte_len())
        var at_end = c.col >= s.byte_len()
        # a table row
        if rest.starts_with("|"):
            var row = rest.trim()
            if not at_end or not row.ends_with("|") or row.byte_len() < 2:
                return false
            var cells = len(row.replace("\\|", "").split("|")) - 2
            var inner = row.replace("|", "").trim()
            if inner == "":
                self.replace(Pos(c.line, 0), Pos(c.line, s.byte_len()), "", "edit")
                return true
            var cont = "|" + "  |" * max(1, cells)
            self.replace(c, c, "\n" + ind + cont, "edit")
            self.cur = Pos(c.line + 1, ind.byte_len() + 2)
            self.anchor = self.cur
            self.want_x = -1
            return true
        # a list item, a task, a quote
        var marker = ""
        var next = ""
        if rest.starts_with("- ") or rest.starts_with("* ") or rest.starts_with("+ "):
            marker = rest.byte_slice(0, 2)
            next = marker
        elif rest.starts_with(">"):
            var k = 0
            while (
                k < rest.byte_len()
                and (rest.byte_slice(k, k + 1) == ">" or rest.byte_slice(k, k + 1) == " ")
            ):
                k += 1
            marker = rest.byte_slice(0, k)
            next = marker
        else:
            var k = 0
            while (
                k < rest.byte_len()
                and k < 9
                and "0123456789".contains(rest.byte_slice(k, k + 1))
            ):
                k += 1
            if k == 0 or k + 2 > rest.byte_len():
                return false
            var delim = rest.byte_slice(k, k + 2)
            if delim != ". " and delim != ") ":
                return false
            marker = rest.byte_slice(0, k + 2)
            next = str(rest.byte_slice(0, k).parse_int().unwrap_or(0) + 1) + delim
        var after = rest.byte_slice(marker.byte_len(), rest.byte_len())
        if after.starts_with("[ ] ") or after.starts_with("[x] ") or after.starts_with("[X] "):
            marker = marker + after.byte_slice(0, 4)
            next = next + "[ ] "
        var full = ind.byte_len() + marker.byte_len()
        if c.col < full:
            return false
        if at_end and s.byte_slice(full, s.byte_len()).trim() == "":
            self.replace(Pos(c.line, 0), Pos(c.line, s.byte_len()), "", "edit")
            return true
        self.replace(c, c, "\n" + ind + next, "edit")
        return true

    def tab(var self):
        """Indent: the selected lines one level, or spaces to the next tab
        stop at the cursor."""
        if self.has_sel() and self.sel_range()[0].line != self.sel_range()[1].line:
            self.__shift_lines(true)
            return
        if self.use_tabs:
            self.insert("\t", "edit")
            return
        var x = self.cursor_x()
        self.insert(spaces(TAB - x % TAB), "edit")

    def untab(var self):
        """Dedent the selected lines (or the cursor's line) one level."""
        self.__shift_lines(false)

    def __shift_lines(var self, right: bool):
        """Indent or dedent the lines the selection touches, as one undo
        group, keeping the selection over them.

        right: indent (else dedent).
        """
        var r = self.sel_range()
        var last = r[1].line
        if r[1].col == 0 and r[1].line > r[0].line:
            last -= 1
        self.group += 1
        var unit = self.indent_unit()
        var cur0 = self.cur
        var anc0 = self.anchor
        var dc = 0
        var da = 0
        for l in range(r[0].line, last + 1):
            var s = self.line(l)
            var a = Pos(l, 0)
            var b = Pos(l, 0)
            var t = ""
            if right:
                if s == "":
                    continue
                t = unit
            else:
                var ws = leading_ws(s)
                var n = 0
                if ws.starts_with("\t"):
                    n = 1
                else:
                    while n < TAB and n < ws.byte_len() and ws.byte(n) == 32:
                        n += 1
                if n == 0:
                    continue
                b = Pos(l, n)
            var old = self.text_range(a, b)
            self.undos.append(Edit(a, old, t, self.cur, self.anchor, self.group))
            self.__apply(a, b, t)
            var delta = t.byte_len() - old.byte_len()
            if l == cur0.line:
                dc = delta
            if l == anc0.line:
                da = delta
        self.redos = []
        self.last_kind = ""
        self.cur = self.clamp(Pos(cur0.line, max(0, cur0.col + dc)))
        self.anchor = self.clamp(Pos(anc0.line, max(0, anc0.col + da)))

    def toggle_comment(var self, prefix: str):
        """Comment or uncomment the lines the selection touches.

        prefix: the language's line comment ("#", "//").
        """
        if prefix == "":
            return
        var r = self.sel_range()
        var last = r[1].line
        if r[1].col == 0 and r[1].line > r[0].line:
            last -= 1
        var all = true
        for l in range(r[0].line, last + 1):
            var t = self.line(l).trim()
            if t != "" and not t.starts_with(prefix):
                all = false
        var cur0 = self.cur
        var anc0 = self.anchor
        var dc = 0
        var da = 0
        var minws = 1000000
        for l in range(r[0].line, last + 1):
            if self.line(l).trim() != "":
                minws = min(minws, leading_ws(self.line(l)).byte_len())
        self.group += 1
        for l in range(r[0].line, last + 1):
            var s = self.line(l)
            var ws = leading_ws(s).byte_len() if all else minws
            if s.trim() == "":
                continue
            var a = Pos(l, ws)
            var b = Pos(l, ws)
            var t = prefix + " "
            if all:
                t = ""
                var n = prefix.byte_len()
                if ws + n < s.byte_len() and s.byte(ws + n) == 32:
                    n += 1
                b = Pos(l, ws + n)
            var old = self.text_range(a, b)
            self.undos.append(Edit(a, old, t, self.cur, self.anchor, self.group))
            self.__apply(a, b, t)
            var delta = t.byte_len() - old.byte_len()
            if l == cur0.line and cur0.col >= ws:
                dc = delta
            if l == anc0.line and anc0.col >= ws:
                da = delta
        self.redos = []
        self.last_kind = ""
        self.cur = self.clamp(Pos(cur0.line, max(0, cur0.col + dc)))
        self.anchor = self.clamp(Pos(anc0.line, max(0, anc0.col + da)))

    # ---- moving -------------------------------------------------------

    def __set(var self, p: Pos, select: bool, keep_x: bool = false):
        """Move the cursor.

        p: the new place.
        select: extend the selection (else the selection ends).
        keep_x: keep the column up and down aim at.
        """
        self.cur = self.clamp(p)
        self.reveal = true
        self.after = false
        if not select:
            self.anchor = self.cur
        if not keep_x:
            self.want_x = -1
        self.last_kind = ""

    def move_to(var self, p: Pos, select: bool = false):
        """Put the cursor at a place.

        p: the place (held inside the text).
        select: extend the selection.
        """
        self.__set(p, select)

    def left(var self, select: bool = false):
        """One cluster left (to the previous line's end at a line's start);
        without shift, a selection collapses to its start.

        select: extend the selection.
        """
        if self.has_sel() and not select:
            self.__set(self.sel_range()[0], false)
            return
        var p = self.cur
        if p.col == 0:
            if p.line > 0:
                self.__set(Pos(p.line - 1, self.line(p.line - 1).byte_len()), select)
            return
        var cs = clusters(self.line(p.line))
        var to = 0
        for c in cs:
            if c < p.col:
                to = c
        self.__set(Pos(p.line, to), select)

    def right(var self, select: bool = false):
        """One cluster right (to the next line's start at a line's end);
        without shift, a selection collapses to its end.

        select: extend the selection.
        """
        if self.has_sel() and not select:
            self.__set(self.sel_range()[1], false)
            return
        var p = self.cur
        var s = self.line(p.line)
        if p.col >= s.byte_len():
            if p.line + 1 < self.line_count():
                self.__set(Pos(p.line + 1, 0), select)
            return
        var cs = clusters(s)
        var to = s.byte_len()
        for c in cs:
            if c > p.col and c < to:
                to = c
        self.__set(Pos(p.line, to), select)

    def wrapping(self) -> bool:
        """Whether lines wrap (on, and the width known).

        returns: true when they do.
        """
        return self.wrap and self.wrap_w > 1

    def rows(self, l: int) -> list[int]:
        """Where a line's screen rows start.

        l: the line.
        returns: the byte offsets (one row: [0]).
        """
        if not self.wrapping():
            return [0]
        return breaks(self.line(l), self.wrap_w)

    def indent_of(self, l: int) -> int:
        """Where a line's continuation rows start.

        l: the line.
        returns: the column.
        """
        return indent_width(self.line(l), self.wrap_w)

    def cursor_row(self) -> int:
        """The screen row of its line the cursor shows on.

        returns: the row.
        """
        return row_of(self.rows(self.cur.line), self.cur.col, self.after)

    def cursor_vx(self) -> int:
        """The cursor's column on its screen row.

        returns: the column.
        """
        if not self.wrapping():
            return self.cursor_x()
        var bs = self.rows(self.cur.line)
        var k = row_of(bs, self.cur.col, self.after)
        return row_x(self.line(self.cur.line), bs, k, self.cur.col, self.indent_of(self.cur.line))

    def __to_row(var self, l: int, k: int, select: bool):
        """Put the cursor on a screen row, at the column up and down aim at.

        l: the line.
        k: its row.
        select: extend the selection.
        """
        var s = self.line(l)
        var bs = self.rows(l)
        var r = row_col(s, bs, k, self.want_x, self.indent_of(l))
        self.__set(Pos(l, r[0]), select, true)
        self.after = r[1]

    def vertical(var self, n: int, select: bool = false):
        """Move n lines down (up when negative), keeping the display
        column; past the first or last line, to its start or end. Wrapped
        lines move by screen row.

        n: the lines.
        select: extend the selection.
        """
        if self.wrapping():
            if self.want_x < 0:
                self.want_x = self.cursor_vx()
            var l = self.cur.line
            var k = self.cursor_row()
            var steps = n if n > 0 else -n
            for i in range(steps):
                if n > 0:
                    if k + 1 < len(self.rows(l)):
                        k += 1
                    elif l + 1 < self.line_count():
                        l += 1
                        k = 0
                    else:
                        var last = self.line_count() - 1
                        self.__set(Pos(last, self.line(last).byte_len()), select, true)
                        return
                else:
                    if k > 0:
                        k -= 1
                    elif l > 0:
                        l -= 1
                        k = len(self.rows(l)) - 1
                    else:
                        self.__set(Pos(0, 0), select, true)
                        return
            self.__to_row(l, k, select)
            return
        if self.want_x < 0:
            self.want_x = self.cursor_x()
        var l = self.cur.line + n
        if l < 0:
            self.__set(Pos(0, 0), select, true)
            return
        if l >= self.line_count():
            var last = self.line_count() - 1
            self.__set(Pos(last, self.line(last).byte_len()), select, true)
            return
        self.__set(Pos(l, x_to_col(self.line(l), self.want_x)), select, true)

    def home(var self, select: bool = false):
        """To the first non-blank of the line, or to its start when
        already there.

        select: extend the selection.
        """
        if self.wrapping():
            # a continuation row: to its start first
            var bs = self.rows(self.cur.line)
            var k = row_of(bs, self.cur.col, self.after)
            if k > 0 and (self.cur.col != bs[k] or self.after):
                self.__set(Pos(self.cur.line, bs[k]), select)
                return
        var ws = leading_ws(self.line(self.cur.line)).byte_len()
        self.__set(Pos(self.cur.line, 0 if self.cur.col == ws else ws), select)

    def end(var self, select: bool = false):
        """To the line's end (a wrapped line: to the screen row's end
        first).

        select: extend the selection.
        """
        if self.wrapping():
            var bs = self.rows(self.cur.line)
            var k = row_of(bs, self.cur.col, self.after)
            if k + 1 < len(bs) and not (self.after and self.cur.col == bs[k + 1]):
                self.__set(Pos(self.cur.line, bs[k + 1]), select)
                self.after = true
                return
        self.__set(Pos(self.cur.line, self.line(self.cur.line).byte_len()), select)

    def doc_start(var self, select: bool = false):
        """To the text's start.

        select: extend the selection.
        """
        self.__set(Pos(0, 0), select)

    def doc_end(var self, select: bool = false):
        """To the text's end.

        select: extend the selection.
        """
        var last = self.line_count() - 1
        self.__set(Pos(last, self.line(last).byte_len()), select)

    def __word_left(self, p: Pos) -> Pos:
        """The start of the word before a place (blanks skipped; a line's
        start stops it).

        p: the place.
        returns: the word's start.
        """
        if p.col == 0:
            if p.line == 0:
                return p
            return Pos(p.line - 1, self.line(p.line - 1).byte_len())
        var s = self.line(p.line)
        var gs = graphemes(s.byte_slice(0, p.col))
        var i = len(gs)
        var off = p.col
        while i > 0 and (gs[i - 1] == " " or gs[i - 1] == "\t"):
            i -= 1
            off -= gs[i].byte_len()
        if i > 0:
            var w = __is_word(gs[i - 1])
            while i > 0 and gs[i - 1] != " " and gs[i - 1] != "\t" and __is_word(gs[i - 1]) == w:
                i -= 1
                off -= gs[i].byte_len()
        return Pos(p.line, off)

    def __word_right(self, p: Pos) -> Pos:
        """The end of the word after a place (blanks skipped; a line's end
        stops it).

        p: the place.
        returns: the word's end.
        """
        var s = self.line(p.line)
        if p.col >= s.byte_len():
            if p.line + 1 >= self.line_count():
                return p
            return Pos(p.line + 1, 0)
        var gs = graphemes(s.byte_slice(p.col, s.byte_len()))
        var i = 0
        var off = p.col
        while i < len(gs) and (gs[i] == " " or gs[i] == "\t"):
            off += gs[i].byte_len()
            i += 1
        if i < len(gs):
            var w = __is_word(gs[i])
            while i < len(gs) and gs[i] != " " and gs[i] != "\t" and __is_word(gs[i]) == w:
                off += gs[i].byte_len()
                i += 1
        return Pos(p.line, off)

    def word_left(var self, select: bool = false):
        """To the start of the word before the cursor.

        select: extend the selection.
        """
        self.__set(self.__word_left(self.cur), select)

    def word_right(var self, select: bool = false):
        """To the end of the word after the cursor.

        select: extend the selection.
        """
        self.__set(self.__word_right(self.cur), select)

    def word_at(self, p: Pos) -> (Pos, Pos):
        """The word around a place (a double click selects it).

        p: the place.
        returns: its start and end.
        """
        var s = self.line(p.line)
        var cs = clusters(s)
        var gs = graphemes(s)
        var k = 0
        while k < len(gs) and cs[k + 1] <= p.col:
            k += 1
        if k >= len(gs):
            return (p, p)
        var w = __is_word(gs[k])
        var a = k
        var b = k
        while a > 0 and __is_word(gs[a - 1]) == w and gs[a - 1] != " ":
            a -= 1
        while b < len(gs) and __is_word(gs[b]) == w and gs[b] != " ":
            b += 1
        return (Pos(p.line, cs[a]), Pos(p.line, cs[b]))

    def select_all(var self):
        """Select the whole text."""
        var last = self.line_count() - 1
        self.anchor = Pos(0, 0)
        self.cur = Pos(last, self.line(last).byte_len())
        self.reveal = true

    def select_line(var self, l: int, extend: bool = false):
        """Select a whole line, its line break included.

        l: the line.
        extend: extend the selection to it.
        """
        var a = Pos(l, 0)
        var b = Pos(l + 1, 0) if l + 1 < self.line_count() else Pos(l, self.line(l).byte_len())
        if extend:
            if self.anchor.before(a) or self.anchor.same(a):
                self.cur = b
            else:
                self.cur = a
        else:
            self.anchor = a
            self.cur = b

    # ---- search -------------------------------------------------------

    def find(self, query: str, from_: Pos, back: bool = false) -> Option[Pos]:
        """The next place a text occurs, wrapping around the end; a query
        without capitals ignores case (ASCII letters).

        query: the text (one line).
        from_: where to start looking (after it, or before it when
        searching back).
        back: search toward the start.
        returns: where it starts, None when it does not occur.
        """
        match self.find_span(matcher(query), from_, back):
            case Some(r):
                return Some(r[0])
            case None:
                return None

    def find_span(self, m: Matcher, from_: Pos, back: bool = false) -> Option[(Pos, Pos)]:
        """The next match, wrapping around the end.

        m: what to match.
        from_: where to start looking (at or after it, or before it when
        searching back).
        back: search toward the start.
        returns: the match's start and end, None when there is none.
        """
        if m.empty():
            return None
        var n = self.line_count()
        for k in range(n + 1):
            var l = (from_.line + k) % n if not back else (from_.line - k + n * 2) % n
            var s = self.line(l)
            if not back:
                var start = from_.col if k == 0 else 0
                var r = m.find(s, start)
                if r[0] >= 0 and not (k == n and r[0] >= from_.col):
                    return Some((Pos(l, r[0]), Pos(l, r[1])))
            else:
                var best = (-1, -1)
                for r in m.spans(s, 1000000):
                    if k > 0 or r[0] < from_.col:
                        best = r
                if best[0] >= 0:
                    return Some((Pos(l, best[0]), Pos(l, best[1])))
        return None

    def count_matches(self, query: str) -> int:
        """How many times a text occurs (up to 10 000).

        query: the text.
        returns: the count.
        """
        var m = matcher(query)
        if m.empty():
            return 0
        var n = 0
        for l in self.buf.all_lines():
            n += len(m.spans(l, 10000 - n))
            if n >= 10000:
                break
        return n

    def replace_matches(var self, m: Matcher, text: str) -> int:
        """Replace every match by a text, as one undo step; the cursor
        stays where it was (held inside the text).

        m: what to match.
        text: what each match becomes (one line).
        returns: how many were replaced.
        """
        if m.empty() or self.readonly:
            return 0
        # one change a line holding matches, made from the last line up so
        # the places found stay right
        var edits: list[(int, int, int, str)] = []
        var count = 0
        var lines = self.buf.all_lines()
        for l in range(len(lines)):
            var s = lines[l]
            var sp = m.spans(s, 1000000000)
            if len(sp) == 0:
                continue
            var parts: list[str] = []
            var at = sp[0][0]
            for r in sp:
                parts.append(s.byte_slice(at, r[0]))
                parts.append(text)
                at = r[1]
            var last = sp[len(sp) - 1][1]
            edits.append((l, sp[0][0], last, "".join(parts)))
            count += len(sp)
        if count == 0:
            return 0
        var cur = self.cur
        var anchor = self.anchor
        self.group += 1
        var g = self.group
        var k = len(edits) - 1
        while k >= 0:
            var e = edits[k]
            var a = Pos(e[0], e[1])
            var b = Pos(e[0], e[2])
            var old = self.line(e[0]).byte_slice(e[1], e[2])
            self.undos.append(Edit(a, old, e[3], cur, anchor, g))
            self.__apply(a, b, e[3])
            k -= 1
        self.redos = []
        self.last_kind = "replace"
        self.last_time = perf_counter()
        self.want_x = -1
        self.cur = self.clamp(cur)
        self.anchor = self.cur
        return count

    # ---- loading ------------------------------------------------------

    def set_text(var self, text: str):
        """Replace the whole text as one undoable change (the file
        reloaded from disk), keeping the cursor's place as well as it
        can.

        text: the new text (CR LF made LF).
        """
        var cur = self.cur
        var last = self.line_count() - 1
        self.group += 1
        self.last_kind = ""
        self.replace(Pos(0, 0), Pos(last, self.line(last).byte_len()), text, "reload")
        self.cur = self.clamp(cur)
        self.anchor = self.cur

def detect_tabs(b: TextBuf) -> bool:
    """Whether a text indents with tabs (more of its first 1000 lines start
    with a tab than with spaces).

    b: the text.
    returns: true for tabs.
    """
    var tabs = 0
    var spaces = 0
    for l in b.lines(0, 1000):
        if l.starts_with("\t"):
            tabs += 1
        elif l.starts_with("  "):
            spaces += 1
    return tabs > spaces

def new_doc(id: int, path: str, name: str, text: str) -> Doc:
    """A document over a text.

    id: its number.
    path: its file's absolute path.
    name: its name as shown.
    text: its text (CR LF line breaks are remembered and made LF).
    returns: the document.
    """
    var crlf = text.contains("\r\n")
    var t = text.replace("\r\n", "\n") if crlf else text
    var d = Doc(id, path, name, text_buf(t))
    d.crlf = crlf
    d.use_tabs = detect_tabs(d.buf)
    return d
