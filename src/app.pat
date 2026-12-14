"""patedit.app: the editor's state and its frame.

Three panes, each with tabs: the sidebar (the file tree, the files
changed since the user last looked), the main pane (the open files),
the bottom pane (terminals: the coding agent, shells). The borders drag
with the mouse; Alt+S and Alt+J hide and show the side panes. The
sidebar's width and the bottom pane's height are kept as fractions of
the screen, so a window shrunk and enlarged back shows them as set.
Keys go first to the reserved table (`keys.pat`'s global bindings),
then to the focused pane; the mouse goes to the pane under it.

Follow mode: when a file changes on disk (the agent wrote it), it is
reloaded when its buffer has no unsaved edits, shown in the main pane
(a preview tab), scrolled to its first changed line. Lines changed since
the user last looked at a file carry a mark in the gutter, and the file
is listed in the sidebar's Changed tab. Leaving a file one has looked at
for a second (or Mark as seen) is a look. A buffer with unsaved edits
whose file changes shows the difference until the user keeps theirs or
takes the disk's.

The editor is the client: it draws, takes keys and the mouse, holds the
open files' working copies and the clipboard. The files on disk, the
terminals' programs, git, the search and the project's state are the
server's (server.pat), reached only through the connection (`conn`,
client.pat): requests, edits and terminal input go out, numbered; the
server's states (the tree, git, the search, the terminals' screens, the
open files' bases on disk) and notices come back.
"""

from patty.term import Terminal, Tabs
from patty.style import Style, rgb, BOLD, DIM, ITALIC, GRAY, REVERSE, UNDERLINE
from patty.layout import Rect, fixed, fraction
from patty.input import Event, SHIFT, ALT, CTRL, SUPER
from patty.width import truncate, text_width, graphemes, grapheme_width
from std.fs import exists
from std.time import perf_counter
from doc import Doc, Pos, new_doc
from termtab import TermTab
from editview import draw_doc, hit, ensure_parsed, ensure_marks, gutter_width, scroll_rows
from highlight import Lexer, lexer_for, lang_of, comment_prefix
from palette import Palette
from keys import Binding, bindings, commands, key_for
from theme import (
    Theme,
    all_themes,
    default_theme,
    load_themes,
    find_theme,
    themes_file,
    add_user_theme,
)
from tune import tune, contrast_ratio, group_of, HUE_STEP
from proto import (
    Writer,
    Reader,
    GitFile,
    GitStatus,
    GitResult,
    Hit,
    SearchState,
    put_git_file,
    get_git_file,
    get_git_result,
    get_hit,
)
from client import Conn
from transport import Link, local_link
from gitpanel import GitPanel
from help import Help
from mdrender import MdRow, Seg, render, render_table
from agentform import AgentForm
from diff import diff_lines, unified, Hunk
from treesit import hl_drop
from clipboard import clip_put, clip_text, clip_image
from localopen import open_path, open_address, Fetch, new_fetch, Upload, new_upload
from matcher import Matcher, matcher
from std.json import Json
from json import (
    parse,
    dump,
    obj,
    jstr,
    jint,
    jfloat,
    jbool,
    jarr,
    jfield,
    jitems,
    jkeys,
    jstr_or,
    jint_or,
    jfloat_or,
    jbool_or,
)
# a terminal program's copy (OSC 52) larger than this is refused unasked
CLIP_ASK_MAX = 65536

# the panes' least sizes shown, in cells (a pane's fraction kept as set);
# on a screen too small for both, the main pane's minimum wins
SIDE_MIN = 12
MAIN_MIN_W = 20
TERM_MIN = 4
MAIN_MIN_H = 3

@clone
class Options:
    """How patedit runs.

    agent: the coding agent's command (the first terminal tab).
    agent_resume: the command that resumes it when the project reopens.
    shell: the second tab's command ("" for the user's shell).
    agent_shell: the shell agent commands run in, interactively, so its
    aliases and functions are found (main sets `$SHELL`; "" runs them by
    /bin/sh).
    restore: whether to restore the saved state.
    start_terms: whether to start the terminals (tests leave them off).
    """
    agent: str = "claude"
    agent_resume: str = "claude --continue"
    shell: str = ""
    agent_shell: str = ""
    restore: bool = true
    start_terms: bool = true

@clone
class TreeRow:
    """A row of the file tree.

    path: the file's or directory's relative path.
    name: its last component.
    depth: its nesting.
    is_dir: whether it is a directory.
    """
    path: str
    name: str
    depth: int
    is_dir: bool

class GitJobView:
    """The push, pull or fetch the server runs in the background, as the
    client knows it.

    kind: "push", "pull" or "fetch" ("" when none runs).
    note: what the status bar says while it runs.
    """
    kind: str = ""
    note: str = ""

    def busy(self) -> bool:
        """Whether one runs.

        returns: true while it runs.
        """
        return self.kind != ""

@clone
class AgentRow:
    """An agent the new-terminal list offers (the server reads the
    configured ones).

    command: the command starting it.
    resume: the command resuming its session.
    name: its name ("" for the command's program).
    label: what the list shows.
    """
    command: str
    resume: str
    name: str
    label: str

class MdCache:
    """A preview's rendering, kept while its text, width and theme stay.

    text: the Markdown rendered.
    width: the width.
    theme: the theme's name.
    rows: the rows.
    """
    text: str
    width: int
    theme: str
    rows: list[MdRow]

class App:
    """The editor.

    root: the project's directory (absolute).
    opts: the options.
    conn: the connection to the server.
    docs: the open files, in the main pane's tab order.
    active: the shown file (-1: none).
    terms: the terminal tabs.
    term_active: the shown terminal.
    side_tab: the sidebar's tab (0 files, 1 changed, 2 git, 3 search).
    focus: the focused pane: "side", "main" or "term".
    side_frac: the sidebar's width, a fraction of the room the sidebar
    and the main pane share (the screen's width less the border).
    term_frac: the bottom pane's height, a fraction of the room the main
    and bottom panes share (the rows above the status bar less the
    border).
    side_w: the sidebar's width shown, in cells (from `side_frac`, at
    the last layout).
    term_h: the bottom pane's height shown, in cells (from `term_frac`,
    at the last layout).
    old_side_w: a sidebar's width in cells from an old state file, made
    a fraction at the next layout (-1: none).
    old_term_h: a bottom pane's height in cells from an old state file,
    made a fraction at the next layout (-1: none).
    side_visible: whether the sidebar shows.
    term_visible: whether the bottom pane shows.
    follow: whether follow mode is on.
    files: the project's files.
    empty_dirs: its empty directories (the tree shows them).
    expanded: the tree's open directories.
    tree_sel: the selected tree row.
    tree_scroll: the first tree row shown.
    tree_rows: the tree's visible rows.
    tree_dirty: whether the rows must be rebuilt.
    changed: the files changed since last looked at, latest first.
    changed_sel: the selected one.
    seen: each file's text when the user last looked at it.
    positions: each file's cursor and scroll (line, col, scroll_y,
    scroll_x), kept when it closes.
    clipboard: the internal clipboard.
    palette: the palette.
    find_open: whether the find bar shows.
    find_query: its text.
    find_marks: whether the find text's matches show while the find bar
    is closed (a Search tab's result opened; Esc clears them).
    replace_open: whether the find bar shows its replace field.
    replace_text: the replace field's text.
    find_field: the find bar's field with the focus (0 find, 1 replace).
    search_query: the Search tab's query.
    search_ran: the query the listed results are for.
    search_gen: the number of the search asked for, -1 before any.
    search_prog: the search's progress (its hits left out).
    search_hits: the matching lines found, file after file.
    search_rows: the Search tab's rows: a hit's index, or for a file's
    header -1 minus the index of its first hit.
    search_counts: each file's matches.
    search_sel: the selected row.
    search_scroll: the first row shown.
    count_key: what the match count was computed for (document,
    version, query).
    count_val: the match count.
    message: the status bar's message.
    message_time: when it was set.
    next_id: the next document's id.
    quitting: whether the loop ends.
    quit_asked: when quitting with unsaved files was first asked.
    table: the key bindings.
    lexers: the lexer of each language.
    last_edit: when a key was last typed in the editor.
    dragging: what the mouse drags: "editor", "term", "" for nothing.
    held: the mouse events of this frame while a drag is in progress,
    taken before any pane is drawn so that they all reach the dragging
    pane (the sidebar, drawn first, took those over it).
    click_time: when the last click was.
    click_count: clicks in a row at one place (2: a word, 3: a line).
    click_at: where it was.
    main_rect: the editor's text rectangle in the last frame.
    term_rect: the terminal's rectangle in the last frame.
    started: whether the terminals were started.
    saved_at: when the state was last saved.
    redraw: whether a frame must follow at once.
    nowrap: the files whose lines do not wrap (Alt+Z).
    git_head: the commit HEAD named when the status was last read (a
    change marks every file as seen; kept in the state file).
    help: the help screen (F1).
    agent_form: the *New agent* form.
    md: each Markdown preview's rendering, by its tab's name.
    links: the links the shown preview drew (where, and their URL).
    pv_sel: the preview's selection, from its anchor to its end, each
        (row, column) in the rendered rows; the anchor equal to the end:
        none.
    pv_drag: whether the mouse is selecting in the preview.
    git_retry: the arguments of the last one that failed for want of
    credentials (`a` reruns it in a terminal tab), [] for none.
    theme: the colors shown (while the palette lists the themes, the one
    previewed).
    theme_chosen: whether the project's theme was chosen (else derived
    from its path, and not saved).
    theme_kept: the theme before the palette's preview (Esc goes back to
    it).
    colors_set: the theme the terminals' colors were last set for ("":
    set them again).
    themes: the themes the palette lists: the built-in ones and the
    user's file's (read at start and when the palette lists them).
    themes_bad: the user's file's malformed lines last reported.
    tuning: whether the color tuner is on.
    tune_base: the theme it started from.
    tune_before_chosen: whether that theme was the project's chosen one.
    tune_contrast: the tuner's contrast (-1 to 1).
    tune_tint: its tint (-1 to 1).
    tune_hue: its hue turn, in steps.
    tune_frozen: whether a click froze the position (the mouse's moves
    are then ignored).
    tune_time: the seconds spent computing tuned themes.
    tune_count: how many were computed.
    git: the Git tab.
    next_tid: the next terminal tab's number on the connection.
    watching: the terminal whose screen the server sends (0: none).
    agent_rows: the agents the new-terminal list offers (read when it
    opens).
    bases: each open file's count of changes on disk taken (by document
    number).
    base_due: the open files whose base on disk changed, to take.
    clips: what the terminals' programs put on the clipboard (OSC 52),
    each copied once the user accepts it: the terminal's number and the
    text.
    clip_ask: the program's copy the status bar asks about (Enter accepts,
    Esc refuses): its terminal's number and its text (-1: none).
    clip_system: whether copies go to the system clipboard through its
    tools (main sets it; the tests keep the internal clipboard and OSC 52).
    fetches: the files of a remote project being copied here to open.
    uploads: the images pasted into terminals, being copied to the server.
    open_dir: where fetched files go ("": localopen's `open_base()`).
    head_moved: whether HEAD moved (every file is then seen).
    diffs_due: whether the diff tabs are to compute again (git's status
    changed).
    git_job: the push, pull or fetch the server runs in the background.
    """
    root: str
    opts: Options
    conn: Conn
    docs: list[Doc] = []
    active: int = -1
    terms: list[TermTab] = []
    term_active: int = 0
    side_tab: int = 0
    focus: str = "main"
    side_frac: float = 0.25
    term_frac: float = 0.4
    side_w: int = 0
    term_h: int = 0
    old_side_w: int = -1
    old_term_h: int = -1
    side_visible: bool = true
    term_visible: bool = true
    follow: bool = true
    files: list[str] = []
    empty_dirs: list[str] = []
    expanded: set[str] = set()
    tree_sel: int = 0
    tree_scroll: int = 0
    tree_rows: list[TreeRow] = []
    tree_dirty: bool = true
    changed: list[str] = []
    changed_sel: int = 0
    seen: dict[str, str] = {}
    positions: dict[str, list[int]] = {}
    clipboard: str = ""
    palette: Palette = Palette()
    find_open: bool = false
    find_query: str = ""
    find_marks: bool = false
    replace_open: bool = false
    replace_text: str = ""
    find_field: int = 0
    search_query: str = ""
    search_ran: str = ""
    search_gen: int = -1
    search_prog: SearchState = SearchState()
    search_hits: list[Hit] = []
    search_rows: list[int] = []
    search_counts: dict[str, int] = {}
    search_sel: int = 0
    search_scroll: int = 0
    count_key: str = ""
    count_val: int = 0
    message: str = ""
    message_time: float = 0.0
    next_id: int = 1
    quitting: bool = false
    quit_asked: float = -100.0
    table: list[Binding] = []
    lexers: dict[str, Lexer] = {}
    last_edit: float = -100.0
    dragging: str = ""
    held: list[Event] = []
    click_time: float = -100.0
    click_count: int = 0
    click_at: Pos = Pos(-1, -1)
    main_rect: Rect = Rect(0, 0, 80, 20)
    term_rect: Rect = Rect(0, 0, 80, 10)
    started: bool = false
    saved_at: float = 0.0
    redraw: bool = false
    nowrap: set[str] = set()
    git_head: str = ""
    help: Help = Help()
    agent_form: AgentForm = AgentForm()
    md: dict[str, MdCache] = {}
    links: list[(Rect, str)] = []
    pv_sel: ((int, int), (int, int)) = ((0, 0), (0, 0))
    pv_drag: bool = false
    git_retry: list[str] = []
    theme: Theme = default_theme("")
    theme_chosen: bool = false
    theme_kept: str = ""
    colors_set: str = ""
    themes: list[Theme] = []
    themes_bad: str = ""
    tuning: bool = false
    tune_base: Theme = default_theme("")
    tune_before_chosen: bool = false
    tune_contrast: float = 0.0
    tune_tint: float = 0.0
    tune_hue: int = 0
    tune_frozen: bool = false
    tune_time: float = 0.0
    tune_count: int = 0
    git: GitPanel = GitPanel()
    next_tid: int = 1
    watching: int = 0
    agent_rows: list[AgentRow] = []
    bases: dict[int, str] = {}
    base_due: list[int] = []
    clips: list[(int, str)] = []
    clip_ask: (int, str) = (-1, "")
    clip_system: bool = false
    fetches: list[Fetch] = []
    uploads: list[Upload] = []
    open_dir: str = ""
    head_moved: bool = false
    diffs_due: bool = false
    git_job: GitJobView = GitJobView()
    # ---- the connection ---------------------------------------------------

    def __drain(var self):
        """Send the documents' edits and the terminals' input made since
        the last exchange, in order."""
        for i in range(len(self.docs)):
            if self.docs[i].tracked and len(self.docs[i].ops) > 0:
                var id = self.docs[i].id
                for op in self.docs[i].take_ops():
                    self.conn.edit(id, op.version, op.l0, op.c0, op.l1, op.c1, op.text)
        for i in range(len(self.terms)):
            if len(self.terms[i].out) > 0:
                var tid = self.terms[i].id
                for x in self.terms[i].take_out():
                    self.conn.input(tid, x[0], x[1])

    def __send(var self, op: str, args: Writer):
        """Send a request whose answer is not awaited (after the edits and
        input made before it).

        op: what is asked.
        args: its arguments.
        """
        self.__drain()
        self.conn.request(op, args)

    def __call(var self, op: str, args: Writer) -> Reader:
        """Send a request and wait for its answer (after the edits and
        input made before it); the states received meanwhile are taken.

        op: what is asked.
        args: its arguments.
        returns: the answer's fields.
        """
        self.__drain()
        var r = self.conn.call(op, args)
        self.__take()
        return r

    def __ask(var self, op: str, arg: str) -> Reader:
        """A request of one text argument, its answer awaited.

        op: what is asked.
        arg: the argument.
        returns: the answer's fields.
        """
        var w = Writer()
        w.s(arg)
        return self.__call(op, w)

    def sync(var self):
        """Exchange with the server: send the edits and input made, take
        its states and its notices (files changed on disk, what a program
        copied, a push that ended)."""
        self.__drain()
        self.conn.pump()
        self.__take()
        if self.conn.refused > 0:
            self.conn.refused = 0
            self.say("terminal input refused: 16 KB held already")
        var rounds = 0
        while rounds < 8:
            # a new status first (HEAD moved: every file seen), then the
            # notices that came after it
            self.__after_git()
            var ns = self.conn.take_notices()
            var due = self.base_due.clone()
            self.base_due = []
            if len(ns) == 0 and len(due) == 0 and not self.head_moved and not self.diffs_due:
                break
            for n in ns:
                match n[0]:
                    case "fs":
                        self.__files_changed(n[1])
                    case "clip":
                        var r = Reader(n[1])
                        var tid = r.i()
                        self.clips.append((tid, r.s()))
                    case "job":
                        self.__job_done(n[1])
                    case _:
                        pass
            for id in due:
                self.__base_changed(id)
            self.__after_git()
            rounds += 1

    def __take(var self):
        """Take the server's states that changed: the tree, git, the
        search, the terminals; an open file's base on disk is taken
        later (`sync`)."""
        var names = self.conn.touched()
        if len(names) == 0:
            return
        self.redraw = true
        for name in names:
            if name == "tree":
                self.__take_tree()
            elif name == "git":
                self.__take_git()
            elif name == "search":
                self.__take_search()
            elif name == "terms":
                self.__take_terms()
            elif name.starts_with("term:"):
                var tid = name.byte_slice(5, name.byte_len()).parse_int().unwrap_or(0)
                for k in range(len(self.terms)):
                    if self.terms[k].id == tid:
                        self.terms[k].show(self.conn.entries(name))
            elif name.starts_with("doc:"):
                var id = name.byte_slice(4, name.byte_len()).parse_int().unwrap_or(0)
                if not self.base_due.contains(id):
                    self.base_due.append(id)

    def __take_tree(var self):
        """The project's files and empty directories, from the `tree`
        state."""
        var e = self.conn.entries("tree")
        var files: list[str] = []
        var dirs: list[str] = []
        for k in e.keys():
            if e[k] == "d":
                dirs.append(k)
            elif e[k] == "f":
                files.append(k)
        self.files = sorted(files)
        self.empty_dirs = sorted(dirs)
        self.tree_dirty = true

    def __take_git(var self):
        """The repository's status, from the `git` state; HEAD having
        moved, every file becomes seen (`__after_git`)."""
        var e = self.conn.entries("git")
        var st = GitStatus()
        st.repo = e.get("repo").unwrap_or("0") == "1"
        st.error = e.get("error").unwrap_or("")
        st.branch = e.get("branch").unwrap_or("")
        st.oid = e.get("oid").unwrap_or("")
        st.upstream = e.get("upstream").unwrap_or("")
        st.ahead = e.get("ahead").unwrap_or("0").parse_int().unwrap_or(0)
        st.behind = e.get("behind").unwrap_or("0").parse_int().unwrap_or(0)
        var n = e.get("n").unwrap_or("0").parse_int().unwrap_or(0)
        for k in range(n):
            var r = Reader(e.get(f"f{k}").unwrap_or(""))
            st.files.append(get_git_file(r))
        self.git.busy = e.get("busy").unwrap_or("")
        if st.repo:
            var oid = st.oid
            if self.git_head != "" and oid != self.git_head:
                self.head_moved = true
            self.git_head = oid
        self.git.st = st
        self.git.sync(self.changed)
        self.git.clamp()
        self.diffs_due = true

    def __after_git(var self):
        """What follows a new git status: HEAD moved, every file becomes
        seen; the open diffs compute again."""
        if self.head_moved:
            self.head_moved = false
            self.reset_seen()
            self.say("HEAD moved: every file is marked as seen")
            self.git.sync(self.changed)
            self.git.clamp()
        if self.diffs_due:
            self.diffs_due = false
            for i in range(len(self.docs)):
                var name = self.docs[i].name
                if name.starts_with("git:"):
                    var m = __diff_mode(name)
                    var text = self.__git_diff_text(m[1], m[0])
                    if text != self.docs[i].text():
                        self.docs[i].set_text(text)
                        self.docs[i].saved_version = self.docs[i].version

    def __take_search(var self):
        """The search's results and progress, from the `search` state (those
        of the search the Search tab ran)."""
        var e = self.conn.entries("search")
        if e.get("sid").unwrap_or("-1").parse_int().unwrap_or(-1) != self.search_gen:
            return
        var n = e.get("n").unwrap_or("0").parse_int().unwrap_or(0)
        if n < len(self.search_hits):
            self.search_hits = []
            self.search_rows = []
            self.search_counts = {}
        for k in range(len(self.search_hits), n):
            var r = Reader(e.get(f"h{k}").unwrap_or(""))
            var h = get_hit(r)
            var at = len(self.search_hits)
            if at == 0 or self.search_hits[at - 1].path != h.path:
                self.search_rows.append(-1 - at)
                self.search_counts[h.path] = 0
            self.search_rows.append(at)
            self.search_counts[h.path] = self.search_counts[h.path] + h.count
            self.search_hits.append(h)
        var p = SearchState()
        p.gen = self.search_gen
        p.query = self.search_ran
        p.files = e.get("files").unwrap_or("0").parse_int().unwrap_or(0)
        p.searched = e.get("searched").unwrap_or("0").parse_int().unwrap_or(0)
        p.skipped = e.get("skipped").unwrap_or("0").parse_int().unwrap_or(0)
        p.matches = e.get("matches").unwrap_or("0").parse_int().unwrap_or(0)
        p.capped = e.get("capped").unwrap_or("0") == "1"
        p.done = e.get("done").unwrap_or("0") == "1"
        self.search_prog = p

    def __take_terms(var self):
        """The terminals' titles and ends, from the `terms` state: a program
        that ended is said."""
        for k in range(len(self.terms)):
            var tid = self.terms[k].id
            if tid == 0:
                continue
            self.terms[k].prog_title = self.conn.get("terms", f"t{tid}")
            var x = self.conn.get("terms", f"x{tid}")
            if x == "":
                continue
            var code = x.parse_int().unwrap_or(-1)
            if code >= 0 and self.terms[k].exit_code < 0:
                var nm = self.terms[k].name
                self.say(nm + " exited")
            self.terms[k].exit_code = code

    def __files_changed(var self, body: str):
        """Files changed on disk (a notice): deleted, added, changed.

        body: the notice's fields: `n (kind path open text)*`.
        """
        var r = Reader(body)
        var n = r.i()
        for k in range(n):
            var kind = r.s()
            var rel = r.s()
            var open_ = r.b()
            var text = r.s()
            if kind == "D":
                if self.doc_index(rel) >= 0:
                    self.say(rel + " was deleted on disk")
                self.__unchange(rel)
                continue
            if open_:
                # an open file: its base on disk says it
                continue
            self.file_changed(rel, kind == "A", text, "")
        self.redraw = true

    def __base_changed(var self, id: int):
        """An open file's base on disk changed: a change made outside
        (reloaded, or the conflict shown) or its state after a save.

        id: the document's number.
        """
        var di = -1
        for i in range(len(self.docs)):
            if self.docs[i].id == id:
                di = i
        if di < 0:
            return
        var name = f"doc:{id}"
        var st = self.conn.get(name, "stat")
        var ext = self.conn.get(name, "ext")
        if ext == self.bases.get(id).unwrap_or("0"):
            self.docs[di].disk_stat = st
            return
        self.bases[id] = ext
        var rel = self.docs[di].name
        self.file_changed(rel, false, self.conn.get(name, "text"), st)
        self.redraw = true

    def __close_server_doc(var self, i: int):
        """Tell the server a document closed (its working copy dropped).

        i: the document's index.
        """
        if not self.docs[i].tracked:
            return
        var id = self.docs[i].id
        var w = Writer()
        w.i(id)
        self.__send("close", w)
        self.conn.forget(f"doc:{id}")
        self.bases.remove(id)

    def __read(var self, rel: str) -> Option[str]:
        """A file's text on disk (the server's).

        rel: its path (relative to the project, or absolute).
        returns: the text, None when it does not exist.
        """
        var r = self.__ask("read", rel)
        var there = r.b()
        var text = r.s()
        if not there:
            return None
        return Some(text)

    def __exists(var self, rel: str) -> bool:
        """Whether a path exists on the server.

        rel: the path (relative to the project, or absolute).
        returns: whether it does.
        """
        return self.__ask("stat", rel).s() != ""

    # ---- documents ------------------------------------------------------

    def say(var self, msg: str):
        """Show a message in the status bar for a few seconds.

        msg: the message.
        """
        self.message = msg
        self.message_time = perf_counter()

    def abs_path(self, rel: str) -> str:
        """A project file's absolute path.

        rel: its relative path.
        returns: the absolute path.
        """
        if rel.starts_with("/"):
            return rel
        return self.root + "/" + rel

    def doc_index(self, rel: str) -> int:
        """The open document of a file.

        rel: the file's relative path.
        returns: its index, -1 when not open.
        """
        for i in range(len(self.docs)):
            if self.docs[i].name == rel:
                return i
        return -1

    def __remember(var self, i: int):
        """Keep a document's cursor and scroll for when it opens again.

        i: the document's index.
        """
        var name = self.docs[i].name
        if name.starts_with("git:"):
            return
        var v = [
            self.docs[i].cur.line,
            self.docs[i].cur.col,
            self.docs[i].scroll_y,
            self.docs[i].scroll_x,
        ]
        self.positions[name] = v

    def mark_seen(var self, i: int):
        """Take a document's text as looked at: its marks clear, it leaves
        the changed list.

        i: the document's index.
        """
        if i < 0 or i >= len(self.docs):
            return
        var name = self.docs[i].name
        self.seen[name] = self.docs[i].text()
        self.docs[i].marks_version = -1
        self.__unchange(name)

    def __unchange(var self, rel: str):
        """Take a file off the changed list.

        rel: its path.
        """
        var out: list[str] = []
        for c in self.changed:
            if c != rel:
                out.append(c)
        self.changed = out

    def __changed_front(var self, rel: str):
        """Put a file first in the changed list.

        rel: its path.
        """
        var out: list[str] = [rel]
        for c in self.changed:
            if c != rel:
                out.append(c)
        self.changed = out

    def set_active(var self, i: int, user: bool):
        """Show a document. A switch the user makes counts as a look at the
        document left (when it was shown for a second).

        i: the document's index.
        user: whether the user asked (not follow mode).
        """
        var now = perf_counter()
        if self.active != i:
            self.pv_sel = ((0, 0), (0, 0))
        if user and self.active >= 0 and self.active < len(self.docs) and self.active != i:
            if now - self.docs[self.active].shown_at >= 1.0:
                var prev = self.active
                self.mark_seen(prev)
        if i >= 0 and i < len(self.docs):
            if i != self.active:
                self.docs[i].shown_at = now
            if user:
                self.docs[i].preview = false
        self.active = i

    def open_file(var self, rel: str, preview: bool = false, user: bool = true) -> int:
        """Open a project file in the main pane (or show it when open).

        rel: its relative path.
        preview: open it as a preview tab (replacing the preview tab).
        user: whether the user asked.
        returns: its index, -1 when it cannot be read.
        """
        var have = self.doc_index(rel)
        if have >= 0:
            if user and not preview and self.__ask("binary", self.abs_path(rel)).b():
                # a PDF, an office file, an image: the system's own application
                self.open_external(self.abs_path(rel), rel)
                return -1
            self.set_active(have, user)
            if user and not preview:
                self.docs[have].preview = false
            return have
        var path = self.abs_path(rel)
        var a = Writer()
        a.i(self.next_id)
        a.s(path)
        a.s(rel)
        a.b(user)
        a.b(preview)
        a.b(not self.seen.contains(rel))
        var r = self.__call("open", a)
        var status = r.s()
        if status == "binary":
            # a PDF, an office file, an image: the system's own application
            self.open_external(path, rel)
            return -1
        if status != "ok":
            self.say("cannot open " + rel)
            return -1
        var text = r.s()
        var readonly = r.b()
        var st = r.s()
        var has_base = r.b()
        var baseline = r.s()
        var unsaved = r.b()
        var working = r.s()
        var d = new_doc(self.next_id, path, rel, text)
        self.next_id += 1
        d.readonly = readonly
        d.disk_stat = st
        d.preview = preview
        if not readonly:
            # the server keeps a working copy: the edits go to it
            d.tracked = true
            var e: dict[str, str] = {"stat": st, "ext": "0"}
            self.conn.known(f"doc:{d.id}", e)
            self.bases[d.id] = "0"
            if unsaved:
                # the unsaved edits a previous client left (it detached
                # or was taken over): one edit, undone by undo
                var last = d.line_count() - 1
                d.replace(Pos(0, 0), Pos(last, d.line(last).byte_len()), working)
                d.cur = Pos(0, 0)
                d.anchor = d.cur
        d.wrap = not self.nowrap.contains(rel)
        if self.positions.contains(rel):
            var p = self.positions[rel]
            d.cur = d.clamp(Pos(p[0], p[1]))
            d.anchor = d.cur
            d.scroll_y = p[2]
            d.scroll_x = p[3]
            d.reveal = false
        if not self.seen.contains(rel):
            if has_base:
                self.seen[rel] = baseline.replace("\r\n", "\n")
            else:
                self.seen[rel] = d.text()
        # a preview tab replaces the preview tab left untouched
        var slot = -1
        if preview:
            for i in range(len(self.docs)):
                if self.docs[i].preview and not self.docs[i].dirty() and not self.docs[i].conflict:
                    slot = i
        if slot >= 0:
            self.__remember(slot)
            hl_drop(self.docs[slot].id)
            self.__close_server_doc(slot)
            self.docs[slot] = d
            self.docs[slot].shown_at = perf_counter()
            if self.active != slot:
                self.set_active(slot, user)
            return slot
        self.docs.append(d)
        var last = len(self.docs) - 1
        self.set_active(last, user)
        return len(self.docs) - 1

    def close_doc(var self, i: int, force: bool = false) -> bool:
        """Close a document (one with unsaved edits only when forced or
        asked twice).

        i: its index.
        force: close even with unsaved edits.
        returns: whether it closed.
        """
        if i < 0 or i >= len(self.docs):
            return false
        if self.docs[i].dirty() and not force:
            var now = perf_counter()
            if now - self.quit_asked > 3.0:
                self.quit_asked = now
                self.say(self.docs[i].name + " has unsaved changes: close again to discard them")
                return false
        self.__remember(i)
        if perf_counter() - self.docs[i].shown_at >= 1.0 and i == self.active:
            self.mark_seen(i)
        hl_drop(self.docs[i].id)
        self.__close_server_doc(i)
        var out: list[Doc] = []
        var k = 0
        while len(self.docs) > 0:
            match self.docs.pop():
                case Some(d):
                    out.append(d)
                case None:
                    pass
        # out is reversed
        while len(out) > 0:
            match out.pop():
                case Some(d):
                    if k != i:
                        self.docs.append(d)
                case None:
                    pass
            k += 1
        if self.active >= len(self.docs) or self.active > i:
            self.active = self.active - 1
        if self.active < 0 and len(self.docs) > 0:
            self.active = 0
        if len(self.docs) == 0:
            self.active = -1
        if self.active >= 0:
            self.docs[self.active].shown_at = perf_counter()
        return true

    def move_doc(var self, i: int, j: int):
        """Move a document's tab to another place, the tabs between
        shifting by one toward its old place; the shown document stays
        shown.

        i: its index.
        j: the index it takes.
        """
        if i < 0 or i >= len(self.docs) or j < 0 or j >= len(self.docs) or i == j:
            return
        match self.docs.pop(i):
            case Some(d):
                self.docs.insert(j, d)
            case None:
                return
        self.active = __moved_index(self.active, i, j)

    def save_doc(var self, i: int) -> bool:
        """Save a document to its file.

        i: its index.
        returns: whether it was written.
        """
        if i < 0 or i >= len(self.docs) or self.docs[i].readonly or not self.docs[i].tracked:
            return false
        # the server writes its working copy at this version
        var v = self.docs[i].version
        var a = Writer()
        a.i(self.docs[i].id)
        a.i(v)
        a.b(self.docs[i].crlf)
        var r = self.__call("save", a)
        if not r.b():
            self.say("cannot save " + self.docs[i].name)
            return false
        self.docs[i].saved_version = v
        self.docs[i].disk_stat = r.s()
        self.docs[i].conflict = false
        self.docs[i].preview = false
        self.say("saved " + self.docs[i].name)
        return true

    # ---- the files on disk --------------------------------------------

    def file_changed(var self, rel: str, added: bool, text: str, st: str):
        """A file changed on disk (the server read it): reload its clean
        buffer (or show the conflict under unsaved edits), update its marks
        and the changed list, and reveal it in follow mode.

        rel: its relative path.
        added: whether it is new.
        text: its text now (CR LF made LF).
        st: its state on disk ("" when not known).
        """
        var di = self.doc_index(rel)
        var pv = self.doc_index("preview:" + rel)
        if pv >= 0 and di < 0 and self.docs[pv].text() != text:
            # a preview whose file is not open follows the disk
            self.docs[pv].set_text(text)
            self.redraw = true
        if not self.seen.contains(rel):
            if di >= 0:
                self.seen[rel] = self.docs[di].text()
            else:
                var b = self.__ask("baseline", rel)
                if b.b():
                    self.seen[rel] = b.s().replace("\r\n", "\n")
                else:
                    self.seen[rel] = "" if added else text
        # the first line that differs from what was shown before
        var before = self.docs[di].buf.all_lines() if di >= 0 else self.seen[rel].split("\n")
        var lines = text.split("\n")
        var hs = diff_lines(before, lines)
        var first = hs[0].b if len(hs) > 0 else 0
        var conflict = false
        if di >= 0:
            if text == self.docs[di].text():
                if st != "":
                    self.docs[di].disk_stat = st
                return
            if not self.docs[di].dirty():
                self.docs[di].set_text(text)
                self.docs[di].saved_version = self.docs[di].version
                if st != "":
                    self.docs[di].disk_stat = st
            else:
                conflict = true
                var mine = self.docs[di].buf.all_lines()
                self.docs[di].conflict = true
                self.docs[di].theirs = text
                self.docs[di].conflict_diff = unified(mine, lines, diff_lines(mine, lines))
                self.docs[di].conflict_scroll = 0
                self.say(rel + " changed on disk while edited: k keeps yours, t takes the disk's")
        var seen_lines = self.seen[rel].split("\n")
        if len(diff_lines(seen_lines, lines)) > 0:
            self.__changed_front(rel)
        else:
            self.__unchange(rel)
        if self.follow and self.__pinned_shown():
            if self.docs[self.active].name != rel:
                self.say(rel + " changed (tab pinned)")
        elif self.follow and not self.__busy():
            var i = self.open_file(rel, preview = true, user = false)
            if i >= 0:
                self.set_active(i, false)
                if not conflict:
                    var p = self.docs[i].clamp(Pos(first, 0))
                    self.docs[i].cur = p
                    self.docs[i].anchor = p
                    var h = max(3, self.main_rect.h)
                    self.docs[i].scroll_y = max(0, first - h / 3)
                    self.docs[i].scroll_sub = 0
                    self.docs[i].reveal = false

    def __pinned_shown(self) -> bool:
        """Whether the main pane shows a pinned tab (follow mode then
        leaves it shown, its scroll too).

        returns: whether it does.
        """
        return self.active >= 0 and self.active < len(self.docs) and self.docs[self.active].pinned

    def toggle_pin(var self):
        """Pin the shown tab, or unpin it: follow mode leaves a pinned tab
        shown (a pinned preview tab becomes a plain one)."""
        if self.active < 0 or self.active >= len(self.docs):
            self.say("no tab to pin")
            return
        var d = self.docs[self.active].name
        self.docs[self.active].pinned = not self.docs[self.active].pinned
        if self.docs[self.active].pinned:
            self.docs[self.active].preview = false
            self.say(d + " pinned: follow mode leaves it shown (Alt+P unpins)")
        else:
            self.say(d + " unpinned")
        self.redraw = true

    def __busy(self) -> bool:
        """Whether the user is typing in the editor (follow mode then
        leaves the shown file alone).

        returns: true within 3 seconds of a key typed there.
        """
        return self.focus == "main" and perf_counter() - self.last_edit < 3.0

    def marks_for(var self, i: int):
        """Compute a document's change marks when stale.

        i: its index.
        """
        if self.docs[i].marks_version == self.docs[i].version:
            return
        var name = self.docs[i].name
        if not self.seen.contains(name):
            self.seen[name] = self.docs[i].text()
        var seen = self.seen[name].split("\n")
        ensure_marks(self.docs[i], seen)

    # ---- terminals ------------------------------------------------------

    def __agent_cmds(var self, cmd: str, resume: str) -> (str, str, str):
        """An agent's start and resume commands for a new tab (a Claude Code
        command, or one with `{session}`, gets a session id of its own).

        cmd: the agent's command.
        resume: the command resuming its session.
        returns: the start command, the resume command, the command's
            program.
        """
        var a = Writer()
        a.s(cmd)
        a.s(resume)
        var r = self.__call("agent_cmds", a)
        var start = r.s()
        var res = r.s()
        return (start, res, r.s())

    def default_terms(var self):
        """The first session's terminals: the agent, a shell."""
        var cmds = self.__agent_cmds(self.opts.agent.clone(), self.opts.agent_resume.clone())
        var ag = TermTab("agent", "agent", cmds[0], cmds[1], self.root)
        ag.shell = self.opts.agent_shell
        self.terms = [ag, TermTab("shell", "shell", self.opts.shell, "", self.root)]
        self.term_active = 0

    def layout(var self, sw: int, sh: int):
        """Size the sidebar and the bottom pane in cells for a screen,
        from their fractions (an old state file's sizes in cells made
        fractions of this screen first).

        sw: the screen's width.
        sh: the screen's height.
        """
        var side_room = sw - 1
        var term_room = sh - 2
        if self.old_side_w >= 0 and side_room > 0:
            self.side_frac = min(1.0, float(self.old_side_w) / float(side_room))
            self.old_side_w = -1
        if self.old_term_h >= 0 and term_room > 0:
            self.term_frac = min(1.0, float(self.old_term_h) / float(term_room))
            self.old_term_h = -1
        self.side_w = pane_cells(self.side_frac, side_room, SIDE_MIN, MAIN_MIN_W)
        self.term_h = pane_cells(self.term_frac, term_room, TERM_MIN, MAIN_MIN_H)

    def __term_size(var self, t: Terminal) -> (int, int):
        """The bottom pane's terminal size for this screen.

        t: the terminal patedit draws on.
        returns: columns and rows.
        """
        var sz = t.size()
        self.layout(sz[0], sz[1])
        var cols = sz[0] - (self.side_w + 1 if self.side_visible else 0)
        return (max(10, cols), max(3, self.term_h - 1))

    def start_terms(var self, t: Terminal, histories: list[str], resuming: bool):
        """Start every terminal tab's program.

        t: the terminal patedit draws on.
        histories: each tab's saved history ("" for none).
        resuming: run the tabs' resume commands.
        """
        var sz = self.__term_size(t)
        for i in range(len(self.terms)):
            var hist = histories[i] if i < len(histories) else ""
            if not self.start_term(i, sz[0], sz[1], hist, resuming):
                var nm = self.terms[i].name
                self.say("cannot start " + nm)
        self.started = true

    def start_term(var self, i: int, cols: int, rows: int, hist: str, resuming: bool) -> bool:
        """Start a terminal tab's program on the server (a running one
        ends first: a restart), under a new number.

        i: the tab's index.
        cols: its width.
        rows: its height.
        hist: its saved history's file in the state directory ("" for
            none; `load_state` gives them).
        resuming: run its resume command.
        returns: whether it started.
        """
        if self.terms[i].id != 0:
            self.__end_term(i)
        var tid = self.next_tid
        self.next_tid += 1
        var a = Writer()
        a.i(tid)
        a.s(self.terms[i].name)
        a.s(self.terms[i].kind)
        a.s(self.terms[i].command)
        a.s(self.terms[i].resume)
        a.s(self.terms[i].cwd)
        a.s(self.terms[i].shell)
        a.i(max(2, cols))
        a.i(max(1, rows))
        a.s(hist)
        a.b(resuming)
        var ok = self.__call("term_start", a).b()
        self.terms[i].id = tid if ok else 0
        self.terms[i].cols = max(2, cols)
        self.terms[i].rows = max(1, rows)
        self.terms[i].exit_code = -1
        self.terms[i].scrolled = 0
        self.terms[i].screen = []
        self.terms[i].prog_title = ""
        self.terms[i].focused_sent = -1
        return ok

    def __end_term(var self, i: int):
        """End a terminal tab's program on the server.

        i: the tab's index.
        """
        var tid = self.terms[i].id
        if tid == 0:
            return
        self.__drain()
        var w = Writer()
        w.i(tid)
        self.__send("term_close", w)
        self.conn.forget(f"term:{tid}")
        self.terms[i].id = 0
        if self.watching == tid:
            self.watching = 0

    def new_term(var self, t: Terminal, kind: str):
        """Open a terminal tab and focus it.

        t: the terminal patedit draws on.
        kind: "shell" or "agent" (the default agent).
        """
        if kind == "agent":
            var c = self.opts.agent.clone()
            var r = self.opts.agent_resume.clone()
            self.new_agent(t, c, r)
            return
        var n = len(self.terms) + 1
        var tt = TermTab(f"shell {n}", "shell", self.opts.shell, "", self.root)
        self.__open_term(t, tt)

    def new_agent(var self, t: Terminal, cmd: str, resume: str, title: str = ""):
        """Open a terminal tab running an agent and focus it (a Claude Code
        tab, or a command with `{session}`, gets a session id of its own,
        to come back to it).

        t: the terminal patedit draws on.
        cmd: the agent's command.
        resume: the command resuming its session ("" for none).
        title: the tab's title ("" for the command's program).
        """
        var cmds = self.__agent_cmds(cmd, resume)
        var base = title.trim() if title.trim() != "" else cmds[2]
        if base == "":
            return
        var name = base
        var k = 2
        var taken = true
        while taken:
            taken = false
            for tt in self.terms:
                if tt.name == name:
                    taken = true
            if taken:
                name = f"{base} {k}"
                k += 1
        var tt = TermTab(name, "agent", cmds[0], cmds[1], self.root)
        tt.shell = self.opts.agent_shell
        self.__open_term(t, tt)

    def save_agent_form(var self) -> bool:
        """Append the *New agent* form's agent to the configuration file and
        close the form; the form stays, its error shown, when the agent
        cannot be saved.

        returns: whether it was saved.
        """
        var a = Writer()
        a.s(self.agent_form.start.trim())
        a.s(self.agent_form.resume.trim())
        var name = self.agent_form.name.trim()
        a.s(name)
        var r = self.__call("add_agent", a)
        var why = r.s()
        var conf = r.s()
        if why != "":
            self.agent_form.error = why
            return false
        self.agent_form.close()
        self.say("agent saved: " + name + " (in " + conf + ")")
        return true

    def edit_agents(var self):
        """Open the agents' configuration file in a tab (made, with a
        comment saying its format, when missing)."""
        var conf = self.__call("agents_file", Writer()).s()
        self.open_file(conf)
        self.focus = "main"

    def __open_term(var self, t: Terminal, tab: own TermTab):
        """Start a terminal tab's program, add the tab and focus it.

        t: the terminal patedit draws on.
        tab: the tab.
        """
        var tt = move tab
        var sz = self.__term_size(t)
        self.terms.append(move tt)
        var k = len(self.terms) - 1
        self.start_term(k, sz[0], sz[1], "", false)
        self.term_active = k
        self.term_visible = true
        self.focus = "term"

    def close_term(var self, i: int):
        """Close a terminal tab and end its program.

        i: its index.
        """
        if i < 0 or i >= len(self.terms):
            return
        self.__end_term(i)
        var rev: list[TermTab] = []
        while len(self.terms) > 0:
            match self.terms.pop():
                case Some(x):
                    rev.append(x)
                case None:
                    pass
        var k = 0
        while len(rev) > 0:
            match rev.pop():
                case Some(x):
                    if k != i:
                        self.terms.append(x)
                case None:
                    pass
            k += 1
        self.term_active = max(0, min(self.term_active, len(self.terms) - 1))

    def move_term(var self, i: int, j: int):
        """Move a terminal tab to another place, the tabs between shifting
        by one toward its old place; the shown terminal stays shown.

        i: its index.
        j: the index it takes.
        """
        if i < 0 or i >= len(self.terms) or j < 0 or j >= len(self.terms) or i == j:
            return
        match self.terms.pop(i):
            case Some(x):
                self.terms.insert(j, x)
            case None:
                return
        self.term_active = __moved_index(self.term_active, i, j)

    def close_terms(var self):
        """End every terminal's program."""
        self.__call("close_terms", Writer())

    def copy_out(var self, t: var Terminal, s: str):
        """Copy a text: to the internal clipboard and to this machine's
        clipboard through its tool (pbcopy, wl-copy, xclip), or, with no
        tool (and in the tests), through the outer terminal (OSC 52).

        t: the terminal patedit draws on.
        s: the text.
        """
        self.clipboard = s
        if not (self.clip_system and clip_put(s)):
            t.copy(s)

    def paste_in(self) -> str:
        """What a paste takes: this machine's clipboard (the internal one in
        the tests, or with no tool to read it).

        returns: the text.
        """
        if self.clip_system:
            match clip_text():
                case Some(c):
                    return c
                case None:
                    pass
        return self.clipboard

    def clip_answer(var self, t: var Terminal, yes: bool):
        """Answer the question about a program's copy.

        t: the terminal patedit draws on.
        yes: whether the copy goes to the clipboard.
        """
        var c = self.clip_ask.clone()
        self.clip_ask = (-1, "")
        self.redraw = true
        if yes:
            self.copy_out(t, c[1])
            self.say(f"copied the program's {c[1].byte_len()} bytes")
        else:
            self.say("the program's copy was refused")

    def __clip_question(self) -> str:
        """The status bar's question about a program's copy.

        returns: it.
        """
        var c = self.clip_ask
        var name = f"terminal {c[0]}"
        for tt in self.terms:
            if tt.id == c[0]:
                name = tt.title()
        var lines = c[1].split("\n")
        var first = lines[0].replace("\r", "").replace("\t", " ")
        var more = " …" if len(lines) > 1 else ""
        return (
            f" {name} copies \"{first}\"{more} ({c[1].byte_len()} bytes, {len(lines)} line"
            + ("" if len(lines) == 1 else "s")
            + "): Enter puts it on the clipboard, Esc refuses "
        )

    def poll_terms(var self, t: var Terminal):
        """Ask about what the terminals' programs put on the clipboard: the
        latest copy waits in the status bar for Enter or Esc, a copy over
        64 KiB is refused (the programs that ended were said as their state
        came).

        t: the terminal patedit draws on.
        """
        var cs = self.clips.clone()
        self.clips = []
        for c in cs:
            if c[1].byte_len() > CLIP_ASK_MAX:
                self.say(f"a program's copy refused: {c[1].byte_len()} bytes, over 64 KiB")
            else:
                self.clip_ask = c.clone()
                self.redraw = true
        # a synchronized update held by a terminal is applied within 150 ms
        # even when its end never comes: look again soon
        t.wait_ms = 50 if self.conn.get("terms", "y") == "1" else 5000

    # ---- commands -------------------------------------------------------

    def lookup(self, context: str, key: str) -> str:
        """The command a key runs in a context.

        context: the context.
        key: the key's spec.
        returns: the command ("" for none).
        """
        for b in self.table:
            if b.context == context and b.key == key:
                return b.command
        return ""

    def run(var self, cmd: str, t: var Terminal):
        """Run a command.

        cmd: its name (keys.pat).
        t: the terminal patedit draws on.
        """
        self.redraw = true
        var page = max(1, self.main_rect.h - 1)
        var i = self.active
        var has = i >= 0 and i < len(self.docs)
        var ro = not has or self.docs[i].readonly
        match cmd:
            case "focus_side":
                self.side_visible = true
                self.focus = "side"
            case "focus_main":
                self.focus = "main"
            case "focus_term":
                self.term_visible = true
                self.focus = "term"
            case "toggle_side":
                self.side_visible = not self.side_visible
                if not self.side_visible and self.focus == "side":
                    self.focus = "main"
            case "toggle_term":
                self.term_visible = not self.term_visible
                if not self.term_visible and self.focus == "term":
                    self.focus = "main"
            case "prev_tab":
                self.__cycle_tab(-1)
            case "next_tab":
                self.__cycle_tab(1)
            case "palette_commands":
                self.palette.show("commands")
                self.__filter_palette()
            case "palette_files":
                self.palette.show("files")
                self.__filter_palette()
            case "goto_line":
                self.palette.show("goto")
            case "new_file":
                self.palette.show("new_file")
                self.palette.query = self.__new_dir()
            case "new_folder":
                self.palette.show("new_folder")
                self.palette.query = self.__new_dir()
            case "help":
                if self.help.open:
                    self.help.open = false
                else:
                    self.palette.close()
                    self.help.show()
            case "tune_theme":
                self.tune_start(t)
            case "choose_theme":
                self.reload_themes()
                self.theme_kept = self.theme.name
                self.palette.show("themes")
                self.__filter_palette()
                for k in range(len(self.palette.values)):
                    if self.palette.values[k] == self.theme.name:
                        self.palette.sel = k
            case "toggle_pin":
                self.toggle_pin()
            case "toggle_follow":
                self.follow = not self.follow
                var msg = "follow mode " + ("on" if self.follow else "off")
                self.say(msg)
            case "quit":
                self.tune_stop(t, true)
                var dirty = 0
                for d in self.docs:
                    if d.dirty():
                        dirty += 1
                var now = perf_counter()
                if self.conn.link.stream() and not self.conn.link.connected():
                    # the server would not hear it: the session would go on
                    self.say("not connected: Alt+Q ends the session once reconnected")
                elif dirty > 0 and now - self.quit_asked > 3.0:
                    self.quit_asked = now
                    self.say(f"{dirty} file(s) with unsaved changes: quit again to discard them")
                else:
                    self.quitting = true
            case "side_files":
                self.side_visible = true
                self.side_tab = 0
            case "side_changes":
                self.side_visible = true
                self.side_tab = self.__list_tab()
            case "search":
                # the Search tab, its query from a one-line selection
                self.side_visible = true
                self.side_tab = 3
                self.focus = "side"
                if (
                    self.active >= 0
                    and self.active < len(self.docs)
                    and not self.docs[self.active].name.starts_with("preview:")
                ):
                    var sr = self.docs[self.active].sel_range()
                    if self.docs[self.active].has_sel() and sr[0].line == sr[1].line:
                        self.search_query = self.docs[self.active].selected_text()
            case "search_up":
                self.search_sel = max(0, self.search_sel - 1)
            case "search_down":
                self.search_sel = max(0, min(len(self.search_rows) - 1, self.search_sel + 1))
            case "search_page_up":
                self.search_sel = max(0, self.search_sel - 10)
            case "search_page_down":
                self.search_sel = max(0, min(len(self.search_rows) - 1, self.search_sel + 10))
            case "search_open":
                if self.search_open(self.search_sel, false):
                    self.focus = "main"
            case "side_git":
                self.side_visible = true
                self.side_tab = self.__list_tab()
                self.focus = "side"
                if not self.git.st.repo:
                    self.say("not a git repository: the Changed tab lists the changed files")
            case "git_refresh":
                self.git_refresh()
            case "git_stage_all":
                self.git_action("stage_all")
            case "git_push":
                self.git_remote("push")
            case "git_pull":
                self.git_remote("pull")
            case "git_fetch":
                self.git_remote("fetch")
            case "git_discard":
                self.side_visible = true
                self.side_tab = self.__list_tab()
                self.focus = "side"
                self.git_action("discard")
            case "git_discard_all":
                self.side_visible = true
                self.side_tab = self.__list_tab()
                self.focus = "side"
                self.git_action("discard_all")
            case "git_commit":
                self.side_visible = true
                self.side_tab = 2
                self.focus = "side"
                self.git_action("commit")
            case "new_shell":
                self.new_term(t, "shell")
            case "new_agent":
                self.new_term(t, "agent")
            case "new_terminal":
                self.__read_agents()
                self.palette.show("terminals")
                self.__filter_palette()
            case "add_agent":
                self.palette.close()
                self.agent_form.show()
            case "edit_agents":
                self.edit_agents()
            case "restart_term":
                if self.term_active < len(self.terms):
                    var k = self.term_active
                    var sz = self.__term_size(t)
                    # the tab's session exists: a restart resumes it
                    self.start_term(k, sz[0], sz[1], "", true)
            case "close_term":
                var k = self.term_active
                self.close_term(k)
            case "save_state":
                self.save_state()
                self.say("state saved")
            case "mark_all_seen":
                for k in range(len(self.docs)):
                    self.mark_seen(k)
                self.changed = []
            case "tree_up":
                self.tree_sel = max(0, self.tree_sel - 1)
            case "tree_down":
                self.tree_sel = min(len(self.tree_rows) - 1, self.tree_sel + 1)
            case "tree_page_up":
                self.tree_sel = max(0, self.tree_sel - 10)
            case "tree_page_down":
                self.tree_sel = min(len(self.tree_rows) - 1, self.tree_sel + 10)
            case "tree_collapse":
                self.__tree_collapse()
            case "tree_expand":
                self.__tree_open(false)
            case "tree_open":
                self.__tree_open(true)
            case _:
                if has:
                    self.__doc_command(cmd, t, page, ro)

    def __doc_command(var self, cmd: str, t: var Terminal, page: int, ro: bool):
        """Run a command on the shown document.

        cmd: the command.
        t: the terminal patedit draws on.
        page: the lines of a page.
        ro: whether the document is read-only (editing commands do
        nothing).
        """
        var i = self.active
        match cmd:
            case "save":
                self.save_doc(i)
            case "save_all":
                for k in range(len(self.docs)):
                    if self.docs[k].dirty():
                        self.save_doc(k)
            case "close_tab":
                self.close_doc(i)
            case "reload":
                match self.__read(self.docs[i].path.clone()):
                    case Some(s):
                        self.docs[i].set_text(s.replace("\r\n", "\n"))
                        self.docs[i].saved_version = self.docs[i].version
                        self.docs[i].conflict = false
                    case None:
                        self.say("cannot reload: " + self.docs[i].name + " is not on disk")
            case "mark_seen":
                self.mark_seen(i)
            case "md_preview":
                self.open_preview()
            case "md_preview_side":
                self.open_preview()
            case "toggle_wrap":
                var on = not self.docs[i].wrap
                self.docs[i].wrap = on
                self.docs[i].reveal = true
                self.docs[i].after = false
                var nm = self.docs[i].name
                if on:
                    self.nowrap.remove(nm)
                else:
                    self.nowrap.add(nm)
                self.say("word wrap " + ("on" if on else "off"))
            case "keep_mine":
                if self.docs[i].conflict:
                    self.docs[i].conflict = false
                    var bs = self.conn.get(f"doc:{self.docs[i].id}", "stat")
                    if bs != "":
                        self.docs[i].disk_stat = bs
                    self.say("kept your version (unsaved)")
            case "take_theirs":
                if self.docs[i].conflict:
                    var th = self.docs[i].theirs
                    self.docs[i].set_text(th)
                    self.docs[i].saved_version = self.docs[i].version
                    self.docs[i].conflict = false
                    self.say("took the version on disk (undo brings yours back)")
            case "conflict_up":
                self.docs[i].conflict_scroll = max(0, self.docs[i].conflict_scroll - 1)
            case "conflict_down":
                self.docs[i].conflict_scroll += 1
            case "conflict_page_up":
                self.docs[i].conflict_scroll = max(0, self.docs[i].conflict_scroll - page)
            case "conflict_page_down":
                self.docs[i].conflict_scroll += page
            case "find":
                self.find_open = true
                self.replace_open = false
                self.find_field = 0
                if (
                    self.docs[i].has_sel()
                    and self.docs[i].sel_range()[0].line == self.docs[i].sel_range()[1].line
                ):
                    self.find_query = self.docs[i].selected_text()
            case "replace":
                # the find bar with its replace field: the focus there once
                # there is something to find
                self.find_open = true
                self.replace_open = true
                if (
                    self.docs[i].has_sel()
                    and self.docs[i].sel_range()[0].line == self.docs[i].sel_range()[1].line
                ):
                    self.find_query = self.docs[i].selected_text()
                self.find_field = 1 if self.find_query != "" else 0
            case "replace_next":
                self.__replace_one()
            case "replace_all":
                self.__replace_all()
            case "find_next":
                self.__find(false)
            case "find_prev":
                self.__find(true)
            case "escape":
                self.find_open = false
                self.find_marks = false
                var c = self.docs[i].cur
                self.docs[i].anchor = c
            case "next_change":
                self.__jump_change(1)
            case "prev_change":
                self.__jump_change(-1)
            case "copy":
                var s = self.__copy_text(i)
                self.copy_out(t, s)
            case "cut":
                if not ro:
                    var s = self.__copy_text(i)
                    self.copy_out(t, s)
                    if not self.docs[i].has_sel():
                        var l = self.docs[i].cur.line
                        self.docs[i].select_line(l)
                    self.docs[i].delete_sel()
            case "paste":
                var c = self.paste_in()
                if not ro and c != "":
                    self.docs[i].insert(c, "paste")
            case _:
                var cp = comment_prefix(lang_of(self.docs[i].name))
                doc_command(self.docs[i], cmd, page, ro, cp)

    def __copy_text(self, i: int) -> str:
        """What copy takes: the selection, or the cursor's whole line.

        i: the document's index.
        returns: the text.
        """
        if self.docs[i].has_sel():
            return self.docs[i].selected_text()
        return self.docs[i].line(self.docs[i].cur.line) + "\n"

    def __find(var self, back: bool):
        """Go to the next (or previous) occurrence of the find text.

        back: search toward the start.
        """
        var i = self.active
        if i < 0 or self.find_query == "":
            return
        var from_ = self.docs[i].cur
        if back:
            from_ = self.docs[i].sel_range()[0]
        match self.docs[i].find_span(matcher(self.find_query), from_, back):
            case Some(r):
                self.docs[i].move_to(r[0])
                self.docs[i].move_to(r[1], true)
                var c = self.docs[i].cur
                self.docs[i].anchor = r[0]
                self.docs[i].cur = c
            case None:
                var msg = "not found: " + self.find_query
                self.say(msg)

    def __replace_one(var self):
        """Replace the match the find bar selected and select the next one;
        without a match selected, select the next one (as VS Code's
        Replace). The replacement is one undo step."""
        var i = self.active
        if i < 0 or i >= len(self.docs) or self.find_query == "":
            return
        if self.docs[i].readonly:
            self.say("read-only")
            return
        var m = matcher(self.find_query)
        var sr = self.docs[i].sel_range()
        if (
            self.docs[i].has_sel()
            and sr[0].line == sr[1].line
            and m.matches_at(self.docs[i].line(sr[0].line), sr[0].col, sr[1].col)
        ):
            var with_ = self.replace_text
            self.docs[i].replace(sr[0], sr[1], with_, "replace")
            self.docs[i].break_group()
            self.docs[i].preview = false
            self.last_edit = perf_counter()
            if self.docs[i].find_span(m, self.docs[i].cur).is_none():
                self.say("replaced the last match")
                return
        self.__find(false)

    def __replace_all(var self):
        """Replace every match of the find text in the shown file, as one
        undo step; the status bar says how many."""
        var i = self.active
        if i < 0 or i >= len(self.docs) or self.find_query == "":
            return
        if self.docs[i].readonly:
            self.say("read-only")
            return
        var n = self.docs[i].replace_matches(matcher(self.find_query), self.replace_text)
        if n == 0:
            self.say("not found: " + self.find_query)
            return
        self.docs[i].preview = false
        self.last_edit = perf_counter()
        self.say(f"replaced {n} match(es)")

    def __jump_change(var self, dir: int):
        """Go to the next (or previous) marked line.

        dir: 1 forward, -1 back.
        """
        var i = self.active
        self.marks_for(i)
        var n = len(self.docs[i].marks)
        var l = self.docs[i].cur.line
        var k = l + dir
        # skip the rest of the current run of marks
        while k >= 0 and k < n and self.docs[i].marks[k] != 0 and self.docs[i].marks[l] != 0:
            k += dir
        while k >= 0 and k < n and self.docs[i].marks[k] == 0:
            k += dir
        if k >= 0 and k < n:
            self.docs[i].move_to(Pos(k, 0))
        else:
            self.say("no more changes")

    def __cycle_tab(var self, dir: int):
        """Show the focused pane's next (or previous) tab.

        dir: 1 next, -1 previous.
        """
        match self.focus:
            case "side":
                # Files, then Git (or Changed), then Search
                var order = [0, self.__list_tab(), 3]
                var k = 0
                for j in range(3):
                    if order[j] == self.side_tab:
                        k = j
                self.side_tab = order[(k + dir + 3) % 3]
            case "term":
                if len(self.terms) > 0:
                    self.term_active = (self.term_active + dir + len(self.terms)) % len(self.terms)
            case _:
                if len(self.docs) > 0:
                    var k = (self.active + dir + len(self.docs)) % len(self.docs)
                    self.set_active(k, true)

    def __read_agents(var self):
        """Read the agents the new-terminal list offers (the default one,
        the known ones, the configured ones)."""
        var a = Writer()
        a.s(self.opts.agent)
        a.s(self.opts.agent_resume)
        var r = self.__call("agents", a)
        var n = r.i()
        var rows: list[AgentRow] = []
        for k in range(n):
            var c = r.s()
            var res = r.s()
            var nm = r.s()
            rows.append(AgentRow(c, res, nm, r.s()))
        self.agent_rows = rows

    def __filter_palette(var self):
        """Fill the palette's list for its mode and query."""
        var names: list[str] = []
        var values: list[str] = []
        var hints: list[str] = []
        if self.palette.mode == "commands":
            for c in commands():
                names.append(c.title)
                values.append(c.name)
                hints.append(__key_label(key_for(c.name)))
        elif self.palette.mode == "terminals":
            names.append("Shell")
            values.append("shell")
            hints.append(self.opts.shell if self.opts.shell != "" else "$SHELL")
            var ags = self.agent_rows
            for k in range(len(ags)):
                names.append("Agent: " + ags[k].label)
                values.append(f"agent:{k}")
                hints.append("default" if k == 0 else (ags[k].command if ags[k].name != "" else ""))
            names.append("New agent…")
            values.append("add_agent")
            hints.append("name, start and resume commands")
            var q = self.palette.query.trim()
            if q != "":
                names.append("Run as agent: " + q)
                values.append("run:" + q)
                hints.append("typed")
        elif self.palette.mode == "themes":
            for th in self.themes:
                names.append(th.name + (" *" if th.user else ""))
                values.append(th.name)
                var h = th.group + (", yours" if th.user else "")
                if th.name == self.theme_kept:
                    h = "● " + h
                hints.append(h)
        else:
            for f in self.files:
                names.append(f)
                values.append(f)
                hints.append("●" if self.changed.contains(f) else "")
        self.palette.filter(names, values, hints)

    def __palette_run(var self, t: var Terminal):
        """Run the palette's selection.

        t: the terminal patedit draws on.
        """
        var mode = self.palette.mode
        var v = self.palette.selected()
        var q = self.palette.query
        self.palette.close()
        if mode == "new_file" or mode == "new_folder":
            self.make_path(q, mode == "new_folder")
            return
        if mode == "tune_name":
            self.tune_save(t, q)
            return
        if mode == "goto":
            match q.trim().parse_int():
                case Some(n):
                    if self.active >= 0:
                        self.docs[self.active].move_to(Pos(n - 1, 0))
                        self.focus = "main"
                case None:
                    pass
            return
        if v == "":
            return
        if mode == "terminals":
            if v == "shell":
                self.new_term(t, "shell")
            elif v.starts_with("run:"):
                var c = v.byte_slice(4, v.byte_len())
                self.new_agent(t, c, c)
            elif v == "add_agent":
                self.agent_form.show()
            elif v.starts_with("agent:"):
                var ags = self.agent_rows.clone()
                var k = v.byte_slice(6, v.byte_len()).parse_int().unwrap_or(0)
                if k >= 0 and k < len(ags):
                    self.new_agent(t, ags[k].command, ags[k].resume, ags[k].name)
            return
        if mode == "themes":
            self.set_theme(v, true)
            self.say("theme: " + v)
            self.save_state()
            return
        if mode == "files":
            self.open_file(v)
            self.focus = "main"
        else:
            self.run(v, t)

    # ---- the tree -------------------------------------------------------

    def __new_dir(self) -> str:
        """Where a new file or folder goes by default: the directory
        selected in the tree, or the selected file's.

        returns: the directory's relative path with a trailing "/", "" for
            the project's root.
        """
        if self.tree_sel < 0 or self.tree_sel >= len(self.tree_rows):
            return ""
        var row = self.tree_rows[self.tree_sel].clone()
        if row.is_dir:
            return row.path + "/"
        var parts = row.path.split("/")
        if len(parts) < 2:
            return ""
        return "/".join(parts[0:len(parts) - 1]) + "/"

    def make_path(var self, typed: str, folder: bool) -> bool:
        """Make a new file (opened, empty) or folder in the project, its
        parent directories too, and show it in the tree.

        typed: its path relative to the project.
        folder: a folder (else a file).
        returns: whether it was made.
        """
        var rel = typed.trim()
        while rel.ends_with("/"):
            rel = rel.byte_slice(0, rel.byte_len() - 1)
        if rel == "":
            return false
        var bad = rel.starts_with("/")
        for part in rel.split("/"):
            if part == "" or part == "." or part == "..":
                bad = true
        if bad:
            self.say("not a path inside the project: " + typed.trim())
            return false
        var a = Writer()
        a.s(rel)
        a.b(folder)
        var why = self.__call("make_path", a).s()
        if why != "":
            self.say(why)
            return false
        # its directories open in the tree (the server's listing came with
        # the answer), the new row selected
        var parts = rel.split("/")
        var d = ""
        var dirs = parts if folder else parts[0:len(parts) - 1]
        for k in range(len(dirs)):
            d = dirs[k] if d == "" else d + "/" + dirs[k]
            self.expanded.add(d)
        self.build_tree()
        for k in range(len(self.tree_rows)):
            if self.tree_rows[k].path == rel:
                self.tree_sel = k
        if folder:
            self.say("made folder " + rel)
        else:
            self.open_file(rel)
            self.focus = "main"
            self.say("made " + rel)
        return true

    def build_tree(var self):
        """Rebuild the tree's visible rows from the files and the open
        directories (directories first, each level sorted)."""
        var dirs: dict[str, list[str]] = {}
        var files: dict[str, list[str]] = {}
        dirs[""] = []
        files[""] = []
        for f in self.files:
            var parts = f.split("/")
            var parent = ""
            for k in range(len(parts) - 1):
                var d = parts[k] if parent == "" else parent + "/" + parts[k]
                if not dirs.contains(d):
                    dirs[d] = []
                    files[d] = []
                    dirs[parent].append(d)
                parent = d
            files[parent].append(f)
        # the empty directories: no file brings them
        for e in self.empty_dirs:
            var parts = e.split("/")
            var parent = ""
            for k in range(len(parts)):
                var d = parts[k] if parent == "" else parent + "/" + parts[k]
                if not dirs.contains(d):
                    dirs[d] = []
                    files[d] = []
                    dirs[parent].append(d)
                parent = d
        self.tree_rows = []
        self.__emit("", 0, dirs, files)
        self.tree_sel = max(0, min(self.tree_sel, len(self.tree_rows) - 1))
        self.tree_dirty = false

    def __emit(
        var self,
        dir: str,
        depth: int,
        dirs: dict[str, list[str]],
        files: dict[str, list[str]],
    ):
        """Append a directory's rows to the tree: its subdirectories (open
        ones with their rows), then its files.

        dir: the directory ("" for the root).
        depth: its children's nesting.
        dirs: each directory's subdirectories.
        files: each directory's files.
        """
        for d in sorted(dirs[dir]):
            var name = d.split("/")[len(d.split("/")) - 1]
            self.tree_rows.append(TreeRow(d, name, depth, true))
            if self.expanded.contains(d):
                self.__emit(d, depth + 1, dirs, files)
        for f in sorted(files[dir]):
            var name = f.split("/")[len(f.split("/")) - 1]
            self.tree_rows.append(TreeRow(f, name, depth, false))

    def __tree_open(var self, open_files: bool):
        """Open the selected row: a directory expands (or collapses), a
        file opens.

        open_files: open a file (else only directories expand).
        """
        if self.tree_sel < 0 or self.tree_sel >= len(self.tree_rows):
            return
        var row = self.tree_rows[self.tree_sel].clone()
        if row.is_dir:
            if self.expanded.contains(row.path):
                if open_files:
                    self.expanded.remove(row.path)
            else:
                self.expanded.add(row.path)
            self.tree_dirty = true
        elif open_files:
            self.open_file(row.path)
            self.focus = "main"

    def __tree_collapse(var self):
        """Collapse the selected directory, or go to the parent of the
        selected file."""
        if self.tree_sel < 0 or self.tree_sel >= len(self.tree_rows):
            return
        var row = self.tree_rows[self.tree_sel].clone()
        if row.is_dir and self.expanded.contains(row.path):
            self.expanded.remove(row.path)
            self.tree_dirty = true
            return
        var k = self.tree_sel - 1
        while k >= 0:
            if self.tree_rows[k].is_dir and self.tree_rows[k].depth < row.depth:
                self.tree_sel = k
                return
            k -= 1

    def reveal_in_tree(var self, rel: str):
        """Open the directories down to a file and select it.

        rel: the file's path.
        """
        var parts = rel.split("/")
        var acc = ""
        for k in range(len(parts) - 1):
            acc = parts[k] if acc == "" else acc + "/" + parts[k]
            self.expanded.add(acc)
        self.build_tree()
        for k in range(len(self.tree_rows)):
            if self.tree_rows[k].path == rel:
                self.tree_sel = k

    # ---- git ------------------------------------------------------------

    def git_refresh(var self):
        """Have the server read the repository's status now, and compute
        the open diffs' texts again. When HEAD moved (a commit, a checkout,
        a pull, a reset, here or in a terminal), every file becomes seen.
        (The server reads it by itself when the watcher saw a change, and
        when the index or HEAD changed.)"""
        self.__call("git_refresh", Writer())
        self.diffs_due = true
        self.__after_git()
        self.redraw = true

    def git_remote(var self, kind: str):
        """Start a push, pull or fetch in the background.

        kind: "push", "pull" or "fetch".
        """
        if self.git_job.busy():
            self.say("git: " + self.git_job.note)
            return
        var r = self.__ask("git_remote", kind)
        var started = r.b()
        var msg = r.s()
        if started:
            self.git_job = GitJobView(kind, msg)
            self.git.busy = msg
        self.say(msg)

    def git_poll_job(var self):
        """While a push, pull or fetch runs, the status bar says so (its
        end comes as a notice)."""
        if self.git_job.busy() and perf_counter() - self.message_time > 1.0:
            var nt = self.git_job.note.clone()
            self.say(nt)

    def __job_done(var self, body: str):
        """A push, pull or fetch ended (a notice; the server read the status
        again and said how it went): show it; one that wanted credentials
        can run again in a terminal tab (`a`).

        body: the notice's fields: `message nretry retry*` (retry: git's
            arguments to run again, none when it did not want
            credentials).
        """
        var rd = Reader(body)
        var msg = rd.s()
        var n = rd.i()
        var retry: list[str] = []
        for k in range(n):
            retry.append(rd.s())
        self.git_job = GitJobView()
        self.git.busy = ""
        self.diffs_due = true
        if len(retry) > 0:
            self.git_retry = retry
        self.say(msg)

    def git_retry_in_term(var self, t: var Terminal):
        """Run the push, pull or fetch that wanted credentials in a terminal
        tab, where git can ask for them.

        t: the terminal patedit draws on.
        """
        if len(self.git_retry) == 0:
            self.say("nothing to rerun")
            return
        var cmd = "git " + " ".join(self.git_retry) + "; echo; exec \"${SHELL:-sh}\""
        var tt = TermTab("git " + self.git_retry[0], "cmd", cmd, "", self.root)
        self.git_retry = []
        var sz = self.__term_size(t)
        self.terms.append(tt)
        var k = len(self.terms) - 1
        self.start_term(k, sz[0], sz[1], "", false)
        self.term_active = k
        self.term_visible = true
        self.focus = "term"

    def reset_seen(var self):
        """Take every file's current text as looked at: the changed list
        empties, the marks clear."""
        var keys: list[str] = []
        for k in self.seen.keys():
            keys.append(k)
        for k in keys:
            if k.starts_with("git:") or k.starts_with("preview:"):
                continue
            var di = self.doc_index(k)
            if di >= 0:
                self.seen[k] = self.docs[di].text()
            else:
                match self.__read(k):
                    case Some(s):
                        self.seen[k] = s.replace("\r\n", "\n")
                    case None:
                        self.seen.remove(k)
        self.changed = []
        for i in range(len(self.docs)):
            self.docs[i].marks_version = -1

    def __git_file(self, path: str, staged: bool) -> GitFile:
        """A file of the status by its path and side.

        path: the path.
        staged: its staged side (else its working one).
        returns: the file (an unchanged one when the status lists none).
        """
        for f in self.git.st.files:
            if f.path == path and (f.section == "staged") == staged:
                return f.clone()
        return GitFile(path, "", "", "staged" if staged else "changes")

    def __current_text(var self, path: str) -> str:
        """A file's text now: its buffer's when open, else the disk's.

        path: the file.
        returns: the text ("" when it does not exist).
        """
        var di = self.doc_index(path)
        if di >= 0:
            return self.docs[di].text()
        match self.__read(path):
            case Some(s):
                return s.replace("\r\n", "\n")
            case None:
                return ""

    def __git_diff_text(var self, path: str, mode: str) -> str:
        """A file's diff as the main pane shows it: the two sides' names,
        then the unified diff.

        path: the file.
        mode: "seen" (the text last looked at to the text now), "work" (the
        index to the working file) or "index" (HEAD to the index).
        returns: the text.
        """
        var sides = ("", "", "", "")
        if mode == "seen":
            var now = self.__current_text(path)
            var old = self.seen[path] if self.seen.contains(path) else now
            sides = (old, now, "last look", "now")
        else:
            var f = self.__git_file(path, mode == "index")
            var a = Writer()
            put_git_file(a, f)
            var r = self.__call("git_sides", a)
            var s0 = r.s()
            var s1 = r.s()
            var s2 = r.s()
            sides = (s0, s1, s2, r.s())
        var nul = str(char(0))
        if sides[0].contains(nul) or sides[1].contains(nul):
            return f"{path}: binary file\n"
        var a = sides[0].replace("\r\n", "\n").split("\n")
        var b = sides[1].replace("\r\n", "\n").split("\n")
        if sides[0] == "":
            a = []
        if sides[1] == "":
            b = []
        var lines: list[str] = [f"{path}: {sides[2]} → {sides[3]}"]
        var hs = diff_lines(a, b)
        if len(hs) == 0:
            lines.append("(no differences)")
        for l in unified(a, b, hs):
            lines.append(l)
        return "\n".join(lines) + "\n"

    def open_git_diff(var self, f: GitFile, mode: str = ""):
        """Show a file's diff in the main pane (a preview tab, read-only;
        it follows the file as it changes): since the last look when the
        file changed since, else against the index (a staged file: HEAD
        against the index).

        f: the file.
        mode: "seen", "work" or "index" ("": as above).
        """
        var m = mode
        if m == "":
            if self.git.unseen.contains(f.path) or f.section == "unseen":
                m = "seen"
            else:
                m = "index" if f.section == "staged" else "work"
        var name = __diff_name(m, f.path)
        var text = self.__git_diff_text(f.path, m)
        var have = self.doc_index(name)
        if have >= 0:
            if self.docs[have].text() != text:
                self.docs[have].set_text(text)
            self.set_active(have, true)
            return
        var d = new_doc(self.next_id, "", name, text)
        self.next_id += 1
        d.readonly = true
        d.preview = true
        self.seen[name] = text
        var slot = -1
        for i in range(len(self.docs)):
            if self.docs[i].preview and not self.docs[i].dirty() and not self.docs[i].conflict:
                slot = i
        if slot >= 0:
            self.__remember(slot)
            hl_drop(self.docs[slot].id)
            self.__close_server_doc(slot)
            self.docs[slot] = d
            self.docs[slot].shown_at = perf_counter()
            self.active = slot
            return
        self.docs.append(d)
        self.set_active(len(self.docs) - 1, false)

    def toggle_diff(var self):
        """Switch the shown diff between "since the last look" and the git
        one (against the index, or HEAD for a staged file)."""
        if self.active < 0 or not self.docs[self.active].name.starts_with("git:"):
            return
        var m = __diff_mode(self.docs[self.active].name)
        var path = m[1]
        var next = "seen"
        if m[0] == "seen":
            next = "work"
            var staged_only = false
            for f in self.git.st.files:
                if f.path == path and f.section == "staged":
                    staged_only = true
            for f in self.git.st.files:
                if f.path == path and f.section != "staged":
                    staged_only = false
            if staged_only:
                next = "index"
        self.open_git_diff(GitFile(path, "", "", "changes"), next)
        self.say(
            "diff: " + ("since last look" if next == "seen" else ("HEAD → index" if next == "index" else "index → working tree")) + " (Tab switches)",
        )

    def git_action(var self, act: str):
        """Carry out what the Git tab asked for.

        act: "open", "stage", "unstage", "stage_all", "unstage_all",
        "discard" (asks), "discard_sec:SECTION" and "discard_all" (ask),
        "discard_yes", "commit", "refresh", "edit", "move", "cancel".
        """
        self.redraw = true
        var has_head = self.git.st.oid != ""
        var sel = self.git.selected()
        match act:
            case "refresh":
                self.git_refresh()
            case "push":
                self.git_remote("push")
            case "pull":
                self.git_remote("pull")
            case "fetch":
                self.git_remote("fetch")
            case "toggle_diff":
                if self.active >= 0 and self.docs[self.active].name.starts_with("git:"):
                    self.toggle_diff()
                else:
                    match sel:
                        case Some(f):
                            var seen = self.git.unseen.contains(f.path) or f.section == "unseen"
                            self.open_git_diff(
                                f,
                                ("index" if f.section == "staged" else "work") if seen else "seen",
                            )
                        case None:
                            pass
            case "open":
                match sel:
                    case Some(f):
                        self.open_git_diff(f)
                    case None:
                        pass
            case "stage":
                match sel:
                    case Some(f):
                        if f.section != "staged":
                            var a = Writer()
                            a.s("stage")
                            a.s(f.path)
                            self.__git_done(self.__git_op(a), "staged " + f.path)
                    case None:
                        pass
            case "unstage":
                match sel:
                    case Some(f):
                        if f.section == "staged":
                            var a = Writer()
                            a.s("unstage")
                            a.s(f.path)
                            a.b(has_head)
                            self.__git_done(self.__git_op(a), "unstaged " + f.path)
                    case None:
                        pass
            case "stage_all":
                var a = Writer()
                a.s("stage_all")
                self.__git_done(self.__git_op(a), "staged every change")
            case "unstage_all":
                var a = Writer()
                a.s("unstage_all")
                a.b(has_head)
                self.__git_done(self.__git_op(a), "unstaged every change")
            case "discard":
                match sel:
                    case Some(f):
                        if f.section == "changes" or f.section == "untracked":
                            self.git.cancel_confirm()
                            self.git.confirm = self.git.sel
                            self.git.confirm_dirty = self.__unsaved_among([self.git.sel])
                        else:
                            self.say("discard: select a change or an untracked file (u unstages)")
                    case None:
                        pass
            case "discard_all":
                self.__ask_discard_section("all")
            case "discard_yes":
                var k = self.git.confirm
                var sec = self.git.confirm_sec
                var idx = self.git.discardable(sec) if sec != "" else []
                self.git.cancel_confirm()
                if sec != "":
                    var a = Writer()
                    a.s("discard_many")
                    a.i(len(idx))
                    for i in idx:
                        put_git_file(a, self.git.all[i])
                    if len(idx) > 0:
                        self.__git_done(
                            self.__git_op(a),
                            "discarded " + str(len(idx)) + " file" + ("s" if len(idx) > 1 else ""),
                        )
                elif k >= 0 and k < len(self.git.all):
                    var f = self.git.all[k].clone()
                    var a = Writer()
                    a.s("discard")
                    put_git_file(a, f)
                    self.__git_done(self.__git_op(a), "discarded " + f.path)
            case "commit":
                var msg = self.git.message.trim()
                if self.git.st.count("staged") == 0:
                    self.say("nothing staged: s stages a file, S every change")
                elif msg == "":
                    self.git.editing = true
                    self.say("write the commit message, then Enter")
                else:
                    var a = Writer()
                    a.s("commit")
                    a.s(msg)
                    var r = self.__git_op(a)
                    if r.ok():
                        self.git.message = ""
                        self.git.editing = false
                    self.__git_done(r, "committed: " + msg.split("\n")[0] + "  (p pushes)")
            case _:
                if act.starts_with("discard_sec:"):
                    self.__ask_discard_section(act.byte_slice(12, act.byte_len()))

    def __unsaved_among(self, idx: list[int]) -> int:
        """How many of the listed files are open in a tab with unsaved
        edits (a discard changes their text on disk, and the tab then
        asks which text to keep, as for any change on disk under edits).

        idx: indexes into the Git tab's files.
        returns: the count.
        """
        var n = 0
        for i in idx:
            var di = self.doc_index(self.git.all[i].path)
            if di >= 0 and self.docs[di].dirty():
                n += 1
        return n

    def __ask_discard_section(var self, sec: str):
        """Ask before discarding the files of a section.

        sec: "changes", "untracked" or "all" (both).
        """
        var idx = self.git.discardable(sec)
        if len(idx) == 0:
            self.say("nothing to discard")
            return
        self.git.cancel_confirm()
        self.git.confirm_sec = sec
        self.git.confirm_dirty = self.__unsaved_among(idx)

    def __git_op(var self, a: Writer) -> GitResult:
        """Run a git command the Git tab asked for, on the server (it reads
        the status again after).

        a: the action and its arguments.
        returns: what git did.
        """
        var r = self.__call("git_op", a)
        return get_git_result(r)

    def __git_done(var self, r: GitResult, ok_msg: str):
        """Report a git command's outcome (the server read the status
        again; the open diffs follow).

        r: what git did.
        ok_msg: the message when it succeeded.
        """
        self.diffs_due = true
        self.__after_git()
        self.redraw = true
        if r.ok():
            self.say(ok_msg)
        else:
            self.say("git: " + r.message())

    # ---- the theme ------------------------------------------------------

    def set_theme(var self, name: str, chosen: bool) -> bool:
        """Show a theme.

        name: its name.
        chosen: whether it becomes the project's (saved with the state).
        returns: whether a theme of that name exists.
        """
        if len(self.themes) == 0:
            self.themes = all_themes()
        match find_theme(self.themes, name):
            case Some(th):
                self.theme = th
                if chosen:
                    self.theme_chosen = true
                self.redraw = true
                return true
            case None:
                return false

    def apply_theme(var self, t: var Terminal):
        """Give the screen and the terminals' programs the theme's colors
        (when it changed).

        t: the terminal patedit draws on.
        """
        if self.colors_set == self.theme.name and len(t.colors) == 18:
            return
        self.colors_set = self.theme.name
        var sc = self.theme.scheme()
        t.colors = sc.clone()
        t.accent = self.theme.accent
        t.border_style = Style(self.theme.muted, -1, 0)
        t.field_bg = self.theme.line
        t.field_bg_focused = self.theme.sel
        var a = Writer()
        a.i(len(sc))
        for c in sc:
            a.i(c)
        self.__send("colors", a)

    def reload_themes(var self):
        """Read the themes again (the built-in ones and the user's file),
        the shown theme taken from them again (a row of the file may have
        changed it); a malformed line is reported in the status bar once."""
        var got = load_themes()
        self.themes = got[0].clone()
        var bad: list[str] = []
        for n in got[1]:
            bad.append(str(n))
        var said = ", ".join(bad)
        if said != "" and said != self.themes_bad:
            var what = "line " if len(bad) == 1 else "lines "
            self.say(themes_file() + ": " + what + said + " skipped (not a theme row)")
        self.themes_bad = said
        if not self.tuning:
            match find_theme(self.themes, self.theme.name):
                case Some(th):
                    self.theme = th
                    self.colors_set = ""
                case None:
                    pass

    # ---- the color tuner ------------------------------------------------

    def tune_start(var self, t: var Terminal):
        """Turn the color tuner on, from the theme shown: the mouse's moves
        are reported while it is on.

        t: the terminal patedit draws on.
        """
        if self.tuning:
            return
        self.tuning = true
        self.tune_base = self.theme.clone()
        self.tune_before_chosen = self.theme_chosen
        self.tune_contrast = 0.0
        self.tune_tint = 0.0
        self.tune_hue = 0
        self.tune_frozen = false
        self.tune_time = 0.0
        self.tune_count = 0
        # any-motion reports (SGR is on already), turned off by the
        # terminal's restore sequence too
        t.mouse_motion(true)
        self.redraw = true

    def tune_stop(var self, t: var Terminal, restore: bool):
        """Turn the color tuner off.

        t: the terminal patedit draws on.
        restore: whether the theme from before tuning comes back.
        """
        if not self.tuning:
            return
        self.tuning = false
        t.mouse_motion(false)
        if restore:
            self.theme = self.tune_base.clone()
            self.theme_chosen = self.tune_before_chosen
            self.__theme_changed()

    def __theme_changed(var self):
        """The shown theme's colors changed under the same name: the
        screen's scheme and the previews are made again."""
        self.colors_set = ""
        self.md = {}
        self.redraw = true

    def tune_apply(var self):
        """Show the tuner's setting: the theme computed from its base (the
        time it takes is added up)."""
        var t0 = perf_counter()
        var th = tune(self.tune_base, self.tune_contrast, self.tune_tint, self.tune_hue)
        self.tune_time += perf_counter() - t0
        self.tune_count += 1
        self.theme = th
        self.__theme_changed()

    def tune_at(var self, x: int, y: int, w: int, h: int):
        """Set the tuner's contrast and tint from a place on the screen:
        the top row most contrast, the bottom least, the left column
        neutral surfaces, the right tinted; the middle the theme as it is.

        x: the column.
        y: the row.
        w: the screen's width.
        h: its height.
        """
        self.tune_tint = __axis(x, w)
        self.tune_contrast = -__axis(y, h)

    def __tune_step(var self, dc: float, dt: float, dh: int):
        """Move the tuner's setting by steps (the keys).

        dc: the contrast's change.
        dt: the tint's change.
        dh: the hue's, in steps.
        """
        self.tune_contrast = min(1.0, max(-1.0, self.tune_contrast + dc))
        self.tune_tint = min(1.0, max(-1.0, self.tune_tint + dt))
        self.tune_hue += dh

    def tune_frame(var self, t: var Terminal):
        """The tuner's input this frame: of the mouse's moves only the
        last counts (they come faster than frames); the wheel and
        PageUp/PageDown turn the hues, the arrows step as the mouse moves,
        a click freezes or unfreezes, Enter asks for a name, Esc goes back.
        Every mouse event and key is the tuner's while it is on.

        t: the terminal patedit draws on.
        """
        var before = (self.tune_contrast, self.tune_tint, self.tune_hue)
        var sw = t.size()[0]
        var sh = t.size()[1]
        var last = (-1, -1)
        for e in t.take_events("mouse"):
            if e.button == "wheel_up" and e.action == "press":
                self.tune_hue += 1
            elif e.button == "wheel_down" and e.action == "press":
                self.tune_hue -= 1
            elif e.button == "left" and e.action == "press":
                self.tune_frozen = not self.tune_frozen
                self.redraw = true
                if not self.tune_frozen:
                    last = (e.x, e.y)
            elif e.action == "move" or e.action == "drag":
                if not self.tune_frozen:
                    last = (e.x, e.y)
        if last[0] >= 0:
            self.tune_at(last[0], last[1], sw, sh)
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            match e.spec():
                case "up":
                    self.__tune_step(0.1, 0.0, 0)
                case "down":
                    self.__tune_step(-0.1, 0.0, 0)
                case "left":
                    self.__tune_step(0.0, -0.1, 0)
                case "right":
                    self.__tune_step(0.0, 0.1, 0)
                case "pageup":
                    self.__tune_step(0.0, 0.0, 1)
                case "pagedown":
                    self.__tune_step(0.0, 0.0, -1)
                case "enter":
                    self.palette.show("tune_name")
                    self.palette.query = self.tune_base.name + " tuned"
                    # the field's cursor at the end of the name (it keeps
                    # its place from the palette's last use otherwise)
                    t.state["palette.input.cur"] = 1000000
                    self.redraw = true
                case "esc":
                    self.tune_stop(t, true)
                    self.say("tuning cancelled: " + self.theme.name)
                    return
                case _:
                    pass
        if (self.tune_contrast, self.tune_tint, self.tune_hue) != before:
            self.tune_apply()
            # this frame is drawn in the new colors
            self.apply_theme(t)

    def tune_save(var self, t: var Terminal, name: str):
        """Save the tuned theme under a name: its row appended to the
        user's theme file, the themes read again, the theme chosen for the
        project; the tuner ends.

        t: the terminal patedit draws on.
        name: the name typed (`|` taken out).
        """
        var n = name.replace("|", " ").trim()
        if n == "":
            n = self.tune_base.name + " tuned"
        var th = self.theme.clone()
        th.name = n
        th.group = group_of(th.bg)
        th.dark = th.group == "dark"
        var why = add_user_theme(themes_file(), th)
        self.tune_stop(t, false)
        if why != "":
            self.say("theme not saved: " + why)
            return
        self.reload_themes()
        self.set_theme(n, true)
        self.__theme_changed()
        self.say("theme saved: " + n + " (" + themes_file() + ")")
        self.save_state()

    def tune_status(self) -> str:
        """The status bar's text while tuning.

        returns: the text.
        """
        var c = int(self.tune_contrast * 100.0)
        var k = int(self.tune_tint * 100.0)
        var h = self.tune_hue * HUE_STEP
        var r = contrast_ratio(self.theme.fg, self.theme.bg)
        return (
            f" TUNING {self.tune_base.name}  contrast {__signed(c)}%  tint {__signed(k)}%  hue {__signed(h)}°"
            + f"  text {r:.1f}:1"
            + ("  [frozen]" if self.tune_frozen else "")
            + "  mouse/arrows shape, wheel/PgUp/PgDn hue, click freezes, Enter saves, Esc cancels "
        )

    # ---- the frame ------------------------------------------------------

    def frame(var self, t: var Terminal):
        """Draw a frame and handle its input.

        t: the terminal patedit draws on.
        """
        self.redraw = false
        self.apply_theme(t)
        t.set_focus("patedit")
        self.sync()
        self.git_poll_job()
        self.git.sync(self.changed)
        if self.side_tab == 1 or self.side_tab == 2:
            self.side_tab = self.__list_tab()
        self.search_tick()
        self.poll_terms(t)
        self.transfers_tick(t)
        # a program's copy waits for Enter or Esc, before any other key
        if self.clip_ask[0] >= 0:
            if t.key("enter"):
                self.clip_answer(t, true)
            elif t.key("esc"):
                self.clip_answer(t, false)
        # the reserved keys first, whatever has the focus
        for b in self.table:
            if b.context == "global":
                while t.key(b.key):
                    self.run(b.command, t)
        if (
            self.tuning
            and not self.palette.open
            and not self.help.open
            and not self.agent_form.open
        ):
            # the tuner takes the mouse and the keys
            self.tune_frame(t)
        elif not self.palette.open and not self.help.open and not self.agent_form.open:
            # the focused pane's keys, before anything is drawn
            match self.focus:
                case "main":
                    if self.active >= 0 and self.active < len(self.docs) and not self.find_open:
                        if self.docs[self.active].conflict:
                            self.__conflict_keys(t)
                        else:
                            self.__editor_keys(t)
                    elif self.active < 0:
                        for e in t.take_events("key"):
                            var cmd = self.lookup("editor", e.spec())
                            # no file: Alt+F is the search, as in the sidebar
                            if self.lookup("sidebar", e.spec()) == "search":
                                cmd = "search"
                            if (
                                cmd == "palette_files"
                                or cmd == "palette_commands"
                                or cmd == "quit"
                                or cmd == "search"
                            ):
                                self.run(cmd, t)
                case "side":
                    self.__side_keys(t)
                case "term":
                    self.__term_keys(t)
                case _:
                    pass
        var sw = t.size()[0]
        var sh = t.size()[1]
        self.layout(sw, sh)
        self.held = t.take_events("mouse") if self.dragging != "" else []
        with outer = t.split_rows([fraction(1), fixed(1)]):
            if self.side_visible:
                with s = t.drag_split("side", self.side_w):
                    # a drag sets the fraction; to the edge, hides
                    if s.size != self.side_w:
                        if s.size < 6:
                            self.side_visible = false
                            if self.focus == "side":
                                self.focus = "main"
                        else:
                            self.side_w = s.size
                            self.side_frac = float(s.size) / float(max(1, sw - 1))
                    self.draw_side(t)
                    self.draw_right(t, sh - 1)
            else:
                self.draw_right(t, sh - 1)
            self.draw_status(t)
        if self.palette.open:
            if self.palette.draw(t, self.theme):
                self.palette.sel = 0
                self.palette.scroll = 0
                self.__filter_palette()
                self.redraw = true
            if self.palette.mode == "themes":
                # the theme under the selection shows at once
                var v = self.palette.selected()
                if v != "" and v != self.theme.name:
                    self.set_theme(v, false)
            if self.palette.clicked:
                self.palette.clicked = false
                self.__palette_run(t)
            elif self.__key_in(t, "palette", "palette_close"):
                if self.palette.mode == "themes":
                    var kept = self.theme_kept.clone()
                    self.set_theme(kept, false)
                self.palette.close()
                self.redraw = true
            elif self.__key_in(t, "palette", "palette_run"):
                self.__palette_run(t)
        if self.agent_form.open:
            match self.agent_form.draw(t, self.theme):
                case "save":
                    self.save_agent_form()
                case "cancel":
                    self.agent_form.close()
                case _:
                    pass
            self.redraw = true
        if self.help.open:
            var hk: list[(str, str)] = []
            for b in self.table:
                if b.context == "help":
                    hk.append((b.key, b.command))
            if self.help.draw(t, self.theme, hk):
                self.redraw = true
        var now = perf_counter()
        if now - self.saved_at > 60.0 and self.started:
            self.save_state()
        # what this frame typed goes now, and what it brings back shows in
        # the next frame
        self.sync()
        if self.redraw:
            t.request_redraw()

    def __key_in(self, t: var Terminal, context: str, command: str) -> bool:
        """Take a key of the table bound to a command, when pressed.

        t: the terminal.
        context: the table's context.
        command: the command.
        returns: whether one was pressed.
        """
        for b in self.table:
            if b.context == context and b.command == command and t.key(b.key):
                return true
        return false

    def __focus_click(var self, t: var Terminal, r: Rect, pane: str):
        """Focus a pane when the left button is pressed inside it.

        t: the terminal.
        r: the pane's rectangle.
        pane: its name.
        """
        if self.palette.open or self.agent_form.open:
            return
        for e in t.events():
            if (
                e.kind == "mouse"
                and e.action == "press"
                and e.button == "left"
                and r.contains(e.x, e.y)
            ):
                if self.focus != pane:
                    self.focus = pane
                    self.redraw = true

    def __header(var self, t: var Terminal, num: str, pane: str):
        """A pane's number badge (Alt+number focuses it), highlighted when
        the pane has the focus.

        t: the terminal.
        num: the number.
        pane: the pane's name.
        """
        var th = self.theme
        var st = Style(th.on_accent(), th.accent, BOLD) if self.focus == pane else Style(th.fg, th.panel, 0)
        t.label(" " + num + " ", st)

    def draw_right(var self, t: var Terminal, area_h: int):
        """The main pane over the bottom pane, the border between them
        dragged by the mouse.

        t: the terminal.
        area_h: the rows the two panes share.
        """
        if self.term_visible:
            var room = area_h - 1
            var top = max(0, room - self.term_h)
            with s = t.drag_split("bottom", top, true):
                # a drag sets the fraction; to the edge, hides
                if s.size != top:
                    var nh = room - s.size
                    if nh < 2:
                        self.term_visible = false
                        if self.focus == "term":
                            self.focus = "main"
                    else:
                        self.term_h = nh
                        self.term_frac = float(nh) / float(max(1, room))
                self.draw_main(t)
                self.draw_term(t)
        else:
            self.draw_main(t)

    def draw_side(var self, t: var Terminal):
        """The sidebar: the file tree, or the changed files.

        t: the terminal.
        """
        with p = t.column():
            var r = t.region()
            self.__focus_click(t, r, "side")
            with hdr = t.row():
                self.__header(t, "1", "side")
                # in a repository the Git tab lists the changed files, else
                # the Changed tab does
                var list_tab = self.__list_tab()
                var titles = [
                    "Files",
                    f"Git {len(self.git.all)}" if list_tab == 2 else f"Changed {len(self.changed)}",
                    "Search",
                ]
                var shown = 0 if self.side_tab == 0 else (2 if self.side_tab == 3 else 1)
                var tb = t.tabs("side.tabs", titles, shown)
                if tb.selected != shown:
                    self.side_tab = 0 if tb.selected == 0 else (3 if tb.selected == 2 else list_tab)
                    self.focus = "side"
            with c = t.column():
                var cr = t.region()
                if self.side_tab == 0:
                    self.draw_tree(t, cr)
                elif self.side_tab == 1:
                    self.draw_changed(t, cr)
                elif self.side_tab == 3:
                    self.draw_search(t, cr)
                else:
                    var act = self.git.draw(
                        t,
                        cr,
                        self.theme,
                        self.focus == "side" and not self.palette.open and not self.agent_form.open,
                    )
                    if act != "":
                        self.focus = "side"
                        self.git_action(act)

    def draw_tree(var self, t: var Terminal, r: Rect):
        """The file tree: click selects (a directory opens or closes, a file
        opens as a preview; a double click keeps it), the wheel scrolls.

        t: the terminal.
        r: its rectangle.
        """
        if self.tree_dirty:
            self.build_tree()
        var n = len(self.tree_rows)
        var now = perf_counter()
        for e in t.take_events("mouse", r):
            if e.button == "wheel_up":
                self.tree_scroll = max(0, self.tree_scroll - 3)
            elif e.button == "wheel_down":
                self.tree_scroll = max(0, min(self.tree_scroll + 3, n - r.h))
            elif e.action == "press" and e.button == "left":
                var k = self.tree_scroll + e.y - r.y
                if k < n:
                    var double = k == self.tree_sel and now - self.click_time < 0.4
                    self.tree_sel = k
                    self.click_time = now
                    var row = self.tree_rows[k].clone()
                    if row.is_dir:
                        if self.expanded.contains(row.path):
                            self.expanded.remove(row.path)
                        else:
                            self.expanded.add(row.path)
                        self.build_tree()
                        n = len(self.tree_rows)
                    else:
                        self.open_file(row.path, not double)
        if self.tree_sel < self.tree_scroll:
            self.tree_scroll = self.tree_sel
        if self.tree_sel >= self.tree_scroll + r.h:
            self.tree_scroll = self.tree_sel - r.h + 1
        self.tree_scroll = max(0, min(self.tree_scroll, max(0, n - r.h)))
        var open_name = self.docs[self.active].name if self.active >= 0 and self.active < len(self.docs) else ""
        with a = t.at(r):
            for y in range(r.h):
                var k = self.tree_scroll + y
                if k >= n:
                    break
                var row = self.tree_rows[k].clone()
                var ind = "".join(["  " for z in range(row.depth)])
                var icon = ("▾ " if self.expanded.contains(row.path) else "▸ ") if row.is_dir else "  "
                var st = Style(self.theme.syntax[5], -1, 0) if row.is_dir else Style()
                if self.changed.contains(row.path):
                    st = Style(self.theme.yellow(), -1, BOLD)
                if row.path == open_name:
                    st = st.with_attrs(UNDERLINE)
                if k == self.tree_sel:
                    var bg = self.theme.sel if self.focus == "side" else self.theme.line
                    st = st.with_bg(bg)
                    with line = t.at(Rect(r.x, r.y + y, r.w, 1)):
                        t.fill(Style(-1, bg, 0))
                t.put(0, y, ind + icon + row.name, st)

    def draw_changed(var self, t: var Terminal, r: Rect):
        """The files changed since the user last looked at them: click (or
        Enter) opens one at its first change.

        t: the terminal.
        r: its rectangle.
        """
        var n = len(self.changed)
        self.changed_sel = max(0, min(self.changed_sel, n - 1))
        for e in t.take_events("mouse", r):
            if e.action == "press" and e.button == "left":
                var k = e.y - r.y
                if k < n:
                    self.changed_sel = k
                    self.__changed_command("open")
        with a = t.at(r):
            if n == 0:
                t.put(1, 0, "no changes since last look", Style(self.theme.muted, -1, ITALIC))
            for y in range(min(n, r.h)):
                var st = Style(self.theme.yellow(), -1, 0)
                if y == self.changed_sel:
                    var bg = self.theme.sel if self.focus == "side" else self.theme.line
                    st = st.with_bg(bg)
                    with line = t.at(Rect(r.x, r.y + y, r.w, 1)):
                        t.fill(Style(-1, bg, 0))
                t.put(0, y, "● " + self.changed[y], st)

    def __changed_command(var self, cmd: str):
        """A key or click in the changed list.

        cmd: "up", "down" or "open".
        """
        var n = len(self.changed)
        match cmd:
            case "up":
                self.changed_sel = max(0, self.changed_sel - 1)
            case "down":
                self.changed_sel = min(n - 1, self.changed_sel + 1)
            case "open":
                if self.changed_sel >= 0 and self.changed_sel < n:
                    var rel = self.changed[self.changed_sel]
                    var i = self.open_file(rel)
                    if i >= 0:
                        self.focus = "main"
                        self.marks_for(i)
                        for k in range(len(self.docs[i].marks)):
                            if self.docs[i].marks[k] != 0:
                                self.docs[i].move_to(Pos(k, 0))
                                break
            case _:
                pass

    # ---- the Search tab ---------------------------------------------------

    def search_begin(var self):
        """Have the server search the files the tree lists for the Search
        tab's query (the search in progress ends); the results come as its
        `search` state."""
        self.search_ran = self.search_query
        self.search_hits = []
        self.search_rows = []
        self.search_counts = {}
        self.search_sel = 0
        self.search_scroll = 0
        self.search_gen = max(0, self.search_gen) + 1
        var a = Writer()
        a.i(self.search_gen)
        a.s(self.search_query)
        self.__send("search", a)
        var p = SearchState()
        p.gen = self.search_gen
        p.done = self.search_query == ""
        self.search_prog = p

    def search_tick(var self):
        """Start a search when the Search tab shows a query not searched
        yet (its results come with the states)."""
        if self.side_tab == 3 and self.search_query != self.search_ran:
            self.search_begin()

    def search_open(var self, k: int, preview: bool) -> bool:
        """Open a row's file at its match (a file's header: its first),
        the match selected and every match marked as the find bar marks
        them. A file changed since the search lands on the line's first
        match, else the line's start, held inside the file.

        k: the row.
        preview: open it as a preview tab (a click).
        returns: whether the file opened.
        """
        if k < 0 or k >= len(self.search_rows):
            return false
        var r = self.search_rows[k]
        var h = self.search_hits[r if r >= 0 else -1 - r].clone()
        var i = self.open_file(h.path, preview)
        if i < 0:
            return false
        var m = matcher(self.search_ran)
        var n = self.docs[i].line_count()
        var l = max(0, min(h.line, n - 1))
        var s = self.docs[i].line(l)
        var want = h.spans[0][0] if len(h.spans) > 0 else 0
        var f = m.find(s, want)
        if h.line >= n:
            f = (-1, -1)
        elif f[0] < 0 or (len(h.spans) > 0 and f[0] != want):
            # the line changed since the search: its first match
            f = m.find(s, 0)
        if f[0] >= 0:
            self.docs[i].move_to(Pos(l, f[0]))
            self.docs[i].move_to(Pos(l, f[1]), true)
        else:
            self.docs[i].move_to(Pos(l, 0))
            self.say(f"{h.path} changed since the search: no match on line {h.line + 1}")
        self.docs[i].reveal = true
        self.find_query = self.search_ran
        self.find_marks = true
        return true

    def draw_search(var self, t: var Terminal, r: Rect):
        """The Search tab: the query field, the search's progress, the
        matching lines under their files (the matches marked); a click
        opens one as a preview (a double click keeps it), the wheel
        scrolls.

        t: the terminal.
        r: its rectangle.
        """
        var th = self.theme
        var focused = (
            self.focus == "side"
            and not self.palette.open
            and not self.help.open
            and not self.agent_form.open
        )
        if r.h < 1:
            return
        with q = t.at(Rect(r.x, r.y, r.w, 1)):
            with row = t.row():
                if focused:
                    t.set_focus("search.input")
                var before = self.search_query
                self.search_query = t.input(
                    "search.input",
                    self.search_query,
                    max(1, r.w),
                    "search the project's files",
                )
                if self.search_query != before:
                    self.redraw = true
        var p = self.search_prog
        var status = ""
        var sst = Style(th.muted, -1, 0)
        if self.search_ran == "":
            status = "type to search the files listed"
            sst = Style(th.muted, -1, ITALIC)
        elif not p.done:
            status = f"searching {p.searched}/{p.files} files: {p.matches} match(es)"
        elif p.capped:
            status = f"{p.matches} match(es) in {len(self.search_counts)} file(s), capped"
            sst = Style(th.yellow(), -1, 0)
        elif p.matches == 0:
            status = "no match"
        else:
            status = f"{p.matches} match(es) in {len(self.search_counts)} file(s)"
        with st = t.at(Rect(r.x, r.y + 1, r.w, 1)):
            t.put(1, 0, status, sst)
        var lr = Rect(r.x, r.y + 2, r.w, max(0, r.h - 2))
        var n = len(self.search_rows)
        var now = perf_counter()
        for e in t.take_events("mouse", lr):
            if e.button == "wheel_up":
                self.search_scroll = max(0, self.search_scroll - 3)
            elif e.button == "wheel_down":
                self.search_scroll = max(0, min(self.search_scroll + 3, n + 1 - lr.h))
            elif e.action == "press" and e.button == "left":
                var k = self.search_scroll + e.y - lr.y
                if k < n:
                    var double = k == self.search_sel and now - self.click_time < 0.4
                    self.search_sel = k
                    self.click_time = now
                    self.search_open(k, not double)
        self.search_sel = max(0, min(self.search_sel, n - 1))
        if self.search_sel < self.search_scroll:
            self.search_scroll = self.search_sel
        # the last row shows the cap's note under it
        var need = self.search_sel + (1 if p.capped and self.search_sel == n - 1 else 0)
        if need >= self.search_scroll + lr.h:
            self.search_scroll = need - lr.h + 1
        self.search_scroll = max(0, min(self.search_scroll, max(0, n + 1 - lr.h)))
        with a = t.at(lr):
            for y in range(lr.h):
                var k = self.search_scroll + y
                if k >= n:
                    if k == n and p.capped:
                        t.put(
                            1,
                            y,
                            f"stopped at {len(self.search_hits)} lines: refine the query",
                            Style(th.yellow(), -1, ITALIC),
                        )
                    break
                var bg = -1
                if k == self.search_sel:
                    bg = th.sel if focused else th.line
                    with line = t.at(Rect(lr.x, lr.y + y, lr.w, 1)):
                        t.fill(Style(-1, bg, 0))
                var rw = self.search_rows[k]
                if rw < 0:
                    var path = self.search_hits[-1 - rw].path
                    var x = t.put(0, y, path, Style(th.syntax[5], bg, BOLD))
                    t.put(
                        x + 1,
                        y,
                        str(self.search_counts.get(path).unwrap_or(0)),
                        Style(th.muted, bg, 0),
                    )
                else:
                    self.__search_line(t, y, lr.w, self.search_hits[rw], bg)

    def __search_line(self, t: var Terminal, y: int, w: int, h: Hit, bg: int):
        """A matching line in the Search tab: its number, then its text
        from its first non-blank, the matches marked; when the first match
        would not show, the text from a little before it (after a `…`).

        t: the terminal (inside the list's rectangle).
        y: the row.
        w: the row's width.
        h: the line.
        bg: the row's background (-1: none).
        """
        var th = self.theme
        var num = str(h.line + 1)
        t.put(max(0, 5 - len(num)), y, num, Style(th.muted, bg, 0))
        var s = h.text
        var from_ = 0
        while from_ < s.byte_len() and s.byte(from_) == 32:
            from_ += 1
        var avail = w - 6
        var x = 6
        if len(h.spans) > 0 and avail > 8:
            var a0 = max(from_, h.spans[0][0])
            var mw = text_width(s.byte_slice(a0, h.spans[0][1]))
            var before = graphemes(s.byte_slice(from_, a0))
            var bw = 0
            for g in before:
                bw += grapheme_width(g)
            if bw + mw > avail:
                # start a third of the room before the match
                var k = 0
                while k < len(before) and bw > avail / 3:
                    bw -= grapheme_width(before[k])
                    from_ += before[k].byte_len()
                    k += 1
                x += t.put(x, y, "…", Style(th.muted, bg, 0))
        var plain = Style(-1, bg, 0)
        var mark = Style(-1, th.match_bg(), BOLD)
        var at = from_
        for sp in h.spans:
            if sp[1] <= at:
                continue
            var a = max(sp[0], at)
            x += t.put(x, y, s.byte_slice(at, a), plain)
            x += t.put(x, y, s.byte_slice(a, sp[1]), mark)
            at = sp[1]
            if x >= w:
                return
        t.put(x, y, s.byte_slice(at, s.byte_len()), plain)

    def draw_main(var self, t: var Terminal):
        """The main pane: the open files' tabs, the shown file (or its
        conflict), the find bar.

        t: the terminal.
        """
        with p = t.column():
            var r = t.region()
            self.__focus_click(t, r, "main")
            with hdr = t.row():
                self.__header(t, "2", "main")
                var titles: list[str] = []
                for d in self.docs:
                    var title = d.name.split("/")[len(d.name.split("/")) - 1]
                    if d.name.starts_with("preview:"):
                        title = (
                            "Preview "
                            + (title.byte_slice(8, title.byte_len()) if title.starts_with("preview:") else title)
                        )
                    if d.name.starts_with("git:"):
                        var dm = __diff_mode(d.name)[0]
                        title = (
                            title
                            + (" (index)" if dm == "index" else (" (since look)" if dm == "seen" else " (working)"))
                        )
                    if d.dirty():
                        title = title + " ●"
                    if d.conflict:
                        title = title + " !"
                    if d.preview:
                        title = "~" + title
                    if d.pinned:
                        title = "📌" + title
                    titles.append(title)
                if len(titles) > 0:
                    var tb = t.tabs("main.tabs", titles, self.active, true)
                    if tb.closed >= 0:
                        self.close_doc(tb.closed)
                    elif tb.moved >= 0:
                        # a tab dragged by its title to another place
                        self.move_doc(tb.moved, tb.to)
                        if tb.selected != self.active:
                            self.set_active(tb.selected, true)
                        self.focus = "main"
                    elif tb.double >= 0:
                        # a double click pins the tab, or unpins it
                        self.set_active(tb.double, true)
                        self.focus = "main"
                        self.toggle_pin()
                    elif tb.selected != self.active:
                        self.set_active(tb.selected, true)
                        self.focus = "main"
                else:
                    t.label(" no file open: Ctrl+P or Alt+1 ", Style(self.theme.muted, -1, ITALIC))
            with c = t.column():
                var cr = t.region()
                var bar_h = 2 if self.replace_open else 1
                if self.find_open:
                    cr = Rect(cr.x, cr.y, cr.w, max(0, cr.h - bar_h))
                self.main_rect = cr
                if self.active >= 0 and self.active < len(self.docs):
                    if self.docs[self.active].conflict:
                        self.draw_conflict(t, cr)
                    elif self.docs[self.active].name.starts_with("preview:"):
                        self.__draw_preview(t, cr)
                    else:
                        self.__editor_input(t, cr)
                        if self.active >= 0 and self.active < len(self.docs):
                            self.__draw_editor(t, cr)
                else:
                    with a = t.at(cr):
                        t.put(2, 1, "patedit", Style(self.theme.accent, -1, BOLD))
                        t.put(
                            2,
                            3,
                            "Alt+1/2/3  focus files / editor / terminals",
                            Style(self.theme.muted, -1, 0),
                        )
                        t.put(
                            2,
                            4,
                            "Alt+X      commands      Ctrl+P  go to file",
                            Style(self.theme.muted, -1, 0),
                        )
                        t.put(
                            2,
                            5,
                            "Alt+S/J    show/hide the side panes",
                            Style(self.theme.muted, -1, 0),
                        )
                        t.put(
                            2,
                            6,
                            "Alt+W      follow mode (files the agent writes)",
                            Style(self.theme.muted, -1, 0),
                        )
                        t.put(
                            2,
                            7,
                            "Alt+P      pin the shown tab (in the editor)",
                            Style(self.theme.muted, -1, 0),
                        )
                        t.put(2, 8, "Alt+Q      quit", Style(self.theme.muted, -1, 0))
                if self.find_open:
                    self.__find_bar(t, Rect(cr.x, cr.y + cr.h, cr.w, bar_h))

    def __find_bar(var self, t: var Terminal, r: Rect):
        """The find bar: typing searches from the cursor, Enter (or F3)
        finds the next, Esc closes. With its replace field (Alt+R), Enter
        there replaces the match and finds the next, Alt+Enter replaces
        them all; Tab moves between the fields.

        t: the terminal.
        r: its rows (two with the replace field).
        """
        var fw = max(10, r.w - 34)
        if self.focus == "main":
            t.set_focus(
                "replace.input" if self.replace_open and self.find_field == 1 else "find.input",
            )
        with a = t.at(Rect(r.x, r.y, r.w, 1)):
            with row = t.row():
                t.label(" Find:    " if self.replace_open else " Find: ", Style(-1, -1, BOLD))
                var before = self.find_query
                self.find_query = t.input("find.input", self.find_query, fw)
                if self.active >= 0 and self.find_query != before and self.find_query != "":
                    var d0 = self.docs[self.active].sel_range()[0]
                    self.docs[self.active].move_to(d0)
                    self.__find(false)
                var n = 0
                if self.active >= 0:
                    var key = f"{self.docs[self.active].id}:{self.docs[self.active].version}:{self.find_query}"
                    if key != self.count_key:
                        self.count_key = key
                        self.count_val = self.docs[self.active].count_matches(self.find_query)
                    n = self.count_val
                t.label(f" {n} match(es)", Style(self.theme.muted, -1, 0))
        if self.replace_open and r.h > 1:
            with b = t.at(Rect(r.x, r.y + 1, r.w, 1)):
                with row = t.row():
                    t.label(" Replace: ", Style(-1, -1, BOLD))
                    self.replace_text = t.input("replace.input", self.replace_text, fw)
                    if t.button("Replace"):
                        self.focus = "main"
                        self.__replace_one()
                        self.redraw = true
                    if t.button("All"):
                        self.focus = "main"
                        self.__replace_all()
                        self.redraw = true
        # a click on a field gave it the focus
        if t.focused("replace.input"):
            self.find_field = 1
        elif t.focused("find.input"):
            self.find_field = 0
        if self.focus == "main":
            var ctx = "replace" if self.replace_open and self.find_field == 1 else "find"
            # a key taken here changes what was drawn above: one more frame
            var took = true
            if ctx == "replace" and self.__key_in(t, "replace", "replace_next"):
                self.__replace_one()
            elif ctx == "replace" and self.__key_in(t, "replace", "replace_all"):
                self.__replace_all()
            elif ctx == "find" and self.__key_in(t, "find", "find_next"):
                self.__find(false)
            elif ctx == "find" and self.__key_in(t, "find", "find_prev"):
                self.__find(true)
            elif self.__key_in(t, ctx, "find_field"):
                self.find_field = 1 - self.find_field if self.replace_open else 0
            elif self.__key_in(t, ctx, "replace"):
                if self.replace_open and self.find_field == 1:
                    self.replace_open = false
                    self.find_field = 0
                else:
                    self.replace_open = true
                    self.find_field = 1
            elif self.__key_in(t, ctx, "find_close"):
                self.find_open = false
                self.find_marks = false
            else:
                took = false
            if took:
                self.redraw = true

    def __pane_mouse(var self, t: var Terminal, pane: str, r: Rect) -> list[Event]:
        """A pane's mouse events: every one while it drags (wherever the
        pointer is), else those inside its rectangle.

        t: the terminal.
        pane: "editor" or "term".
        r: the pane's rectangle.
        returns: the events, in order.
        """
        if self.dragging != pane:
            return t.take_events("mouse", r)
        var evs = self.held.clone()
        self.held = []
        var rest = t.take_events("mouse")
        for e in move rest:
            evs.append(move e)
        return evs

    def __editor_keys(var self, t: var Terminal):
        """The shown file's keys, through the editor's bindings; typing
        inserts.

        t: the terminal.
        """
        var now = perf_counter()
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            if e.mods & SUPER != 0:
                # a Cmd key that Ghostty handed over (the kitty protocol):
                # the Mac's command, not text; Cmd+C copies, Cmd+V pastes
                # this machine's clipboard
                if e.key == "c" and self.active >= 0:
                    if self.docs[self.active].name.starts_with("preview:"):
                        self.__preview_copy(t)
                    else:
                        self.copy_out(t, self.__copy_text(self.active))
                        self.say("copied")
                if e.key == "v" and self.active >= 0 and not self.docs[self.active].readonly:
                    var clip = self.paste_in()
                    if clip != "":
                        self.docs[self.active].insert(clip, "paste")
                        self.last_edit = now
                continue
            if self.active >= 0 and self.docs[self.active].name.starts_with("preview:"):
                var pc = self.lookup("preview", e.spec())
                if pc == "preview_copy":
                    self.__preview_copy(t)
                    continue
                if pc == "preview_select_all":
                    var all = self.__preview_rows(self.active, max(10, self.main_rect.w - 2))
                    var n = len(all)
                    self.pv_sel = ((0, 0), (n, 0))
                    self.redraw = true
                    continue
                if pc != "" and pc.starts_with("preview_"):
                    self.__preview_scroll(pc)
                    continue
                if pc != "":
                    self.run(pc, t)
                    continue
            var cmd = self.lookup("editor", e.spec())
            if (
                cmd == "indent"
                and self.active >= 0
                and self.docs[self.active].name.starts_with("git:")
            ):
                # a diff tab: Tab switches the diff
                self.toggle_diff()
                continue
            if cmd != "":
                self.run(cmd, t)
                if cmd != "toggle_pin":
                    self.last_edit = now
            elif e.text != "" and e.mods & (CTRL | ALT | SUPER) == 0 and self.active >= 0:
                if not self.docs[self.active].readonly:
                    self.docs[self.active].insert(e.text)
                    self.docs[self.active].preview = false
                self.last_edit = now
            if self.active < 0 or self.quitting:
                return
        for e in t.take_events("paste"):
            if self.active >= 0 and not self.docs[self.active].readonly:
                self.docs[self.active].insert(e.text, "paste")
                self.last_edit = now

    def __editor_input(var self, t: var Terminal, r: Rect):
        """The shown file's mouse.

        t: the terminal.
        r: the text's rectangle.
        """
        var i = self.active
        var now = perf_counter()
        if self.active < 0:
            return
        i = self.active
        # the mouse: in the text, or anywhere while a selection drags
        var evs = self.__pane_mouse(t, "editor", r)
        for e in evs:
            if e.button == "wheel_up" or e.button == "wheel_down":
                var dy = -3 if e.button == "wheel_up" else 3
                if e.mods & SHIFT != 0:
                    self.docs[i].scroll_x = max(0, self.docs[i].scroll_x + dy * 2)
                else:
                    scroll_rows(self.docs[i], dy)
                self.redraw = true
                continue
            var p = hit(self.docs[i], r, e.x, e.y)
            if e.action == "press" and e.button == "left":
                self.focus = "main"
                if p.same(self.click_at) and now - self.click_time < 0.4:
                    self.click_count = self.click_count % 3 + 1
                else:
                    self.click_count = 1
                self.click_time = now
                self.click_at = p
                var in_gutter = e.x - r.x < gutter_width(self.docs[i])
                if in_gutter:
                    self.docs[i].select_line(p.line, e.mods & SHIFT != 0)
                elif self.click_count == 2:
                    var w = self.docs[i].word_at(p)
                    self.docs[i].move_to(w[0])
                    self.docs[i].move_to(w[1], true)
                elif self.click_count == 3:
                    self.docs[i].select_line(p.line)
                else:
                    self.docs[i].move_to(p, e.mods & SHIFT != 0)
                self.dragging = "editor"
                self.redraw = true
            elif self.dragging == "editor" and (e.action == "drag" or e.action == "move"):
                if e.y < r.y:
                    scroll_rows(self.docs[i], -1)
                elif e.y >= r.bottom():
                    scroll_rows(self.docs[i], 1)
                self.docs[i].move_to(hit(self.docs[i], r, e.x, e.y), true)
                self.docs[i].reveal = false
                self.redraw = true
            elif e.action == "release":
                var was = self.dragging == "editor"
                self.dragging = ""
                # a mouse selection is copied when the button is released,
                # as in the terminal tabs
                if was and self.docs[i].has_sel():
                    var s = self.docs[i].selected_text()
                    self.copy_out(t, s)
                    self.say("copied the selection")

    def __draw_editor(var self, t: var Terminal, r: Rect):
        """Draw the shown file.

        t: the terminal.
        r: the text's rectangle.
        """
        var i = self.active
        var now = perf_counter()
        var lang = lang_of(self.docs[i].name)
        if ensure_parsed(self.docs[i], lang, now):
            self.redraw = true
        self.marks_for(i)
        var lk = lang if self.lexers.contains(lang) else "pat"
        var use_lexer = lang != "" and not self.docs[i].hl_native and self.lexers.contains(lang)
        var q = self.find_query if self.find_open or self.find_marks else ""
        draw_doc(
            t,
            self.docs[i],
            r,
            self.focus == "main" and not self.palette.open and not self.agent_form.open and not self.find_open,
            self.lexers[lk],
            use_lexer,
            q,
            self.theme,
        )

    def open_preview(var self):
        """Show the preview of the shown file, Markdown rendered or CSV/TSV as
        a table (a read-only tab after
        the file's, live: it follows the buffer, or the disk when the file
        is closed); on a preview, show its file."""
        var i = self.active
        if i < 0:
            return
        var name = self.docs[i].name
        if name.starts_with("preview:"):
            var src = name.byte_slice(8, name.byte_len())
            self.open_file(src)
            return
        var lang = lang_of(name)
        if lang != "markdown" and lang != "csv" and lang != "tsv":
            self.say("the preview is for Markdown, CSV and TSV files (.md, .csv, .tsv)")
            return
        var pname = "preview:" + name
        var have = self.doc_index(pname)
        if have >= 0:
            self.set_active(have, true)
            return
        var at = self.add_preview(name, i + 1)
        self.set_active(at, true)
        self.focus = "main"

    def add_preview(var self, rel: str, at: int) -> int:
        """Add a Markdown, CSV or TSV file's preview tab (its text from the open file,
        else the disk), at its saved scroll.

        rel: the file's relative path.
        at: where among the tabs.
        returns: the tab's index.
        """
        var si = self.doc_index(rel)
        var text = ""
        if si >= 0:
            text = self.docs[si].text()
        else:
            text = self.__read(rel).unwrap_or("").replace("\r\n", "\n")
        var pname = "preview:" + rel
        var d = new_doc(self.next_id, "", pname, text)
        self.next_id += 1
        d.readonly = true
        d.wrap = false
        if self.positions.contains(pname):
            d.scroll_y = self.positions[pname][2]
        var k = max(0, min(at, len(self.docs)))
        self.docs.insert(k, d)
        if self.active >= k:
            self.active += 1
        return k

    def __preview_rows(var self, i: int, width: int) -> list[MdRow]:
        """A preview's rows at a width, rendered again when its text, the
        width or the theme changed.

        i: the preview's index.
        width: the width.
        returns: the rows.
        """
        var name = self.docs[i].name
        var src = name.byte_slice(8, name.byte_len())
        var si = self.doc_index(src)
        var text = self.docs[si].text() if si >= 0 else self.docs[i].text()
        if self.md.contains(name):
            var c = self.md[name]
            if c.width == width and c.theme == self.theme.name and c.text == text:
                return c.rows.clone()
        var lang = lang_of(src)
        var rows: list[MdRow] = []
        if lang == "csv":
            rows = render_table(text, ',', width, self.theme)
        elif lang == "tsv":
            rows = render_table(text, '\t', width, self.theme)
        else:
            rows = render(text, width, self.theme)
        self.md[name] = MdCache(text, width, self.theme.name, rows.clone())
        return rows

    def __preview_copy(var self, t: var Terminal):
        """Copy the preview's selection, as its rendered text (its lines'
        trailing spaces dropped).

        t: the terminal (the system clipboard, through it).
        """
        var sel = self.pv_sel.clone()
        var a = sel[0]
        var b = sel[1]
        if a == b:
            self.say("nothing selected: drag with the mouse, or Ctrl+A")
            return
        var rows = self.__preview_rows(self.active, max(10, self.main_rect.w - 2))
        var out: list[str] = []
        var lo = min(a[0], b[0])
        var hi = min(max(a[0], b[0]), len(rows) - 1)
        for k in range(lo, hi + 1):
            var plain = __row_text(rows[k])
            var span = __sel_cols(sel, k, text_width(plain))
            out.append(__col_slice(plain, span[0], span[1]).trim_end())
        var s = "\n".join(out)
        self.copy_out(t, s)
        self.say(f"copied {len(out)} line" + ("" if len(out) == 1 else "s"))

    def __preview_scroll(var self, cmd: str):
        """Scroll the shown preview.

        cmd: "preview_up", "preview_down", "preview_page_up",
        "preview_page_down", "preview_left", "preview_right", "preview_top"
        or "preview_bottom".
        """
        var i = self.active
        var page = max(1, self.main_rect.h - 2)
        match cmd:
            case "preview_up":
                self.docs[i].scroll_y -= 1
            case "preview_down":
                self.docs[i].scroll_y += 1
            case "preview_page_up":
                self.docs[i].scroll_y -= page
            case "preview_page_down":
                self.docs[i].scroll_y += page
            case "preview_left":
                self.docs[i].scroll_x -= 8
            case "preview_right":
                self.docs[i].scroll_x += 8
            case "preview_top":
                self.docs[i].scroll_y = 0
            case _:
                self.docs[i].scroll_y = 1000000000
        self.redraw = true

    def __draw_preview(var self, t: var Terminal, r: Rect):
        """The shown preview: its rows from the scroll on (kept across
        updates; a table wider than the pane from its sideways scroll),
        links drawn as OSC 8 hyperlinks; the wheel scrolls (sideways: the
        trackpad's, or Shift with the wheel), a click on a link opens it.

        t: the terminal.
        r: the rectangle.
        """
        var i = self.active
        var width = max(10, r.w - 2)
        var rows = self.__preview_rows(i, width)
        var maxw = 0
        for rw in rows:
            maxw = max(maxw, text_width(__row_text(rw)))
        var left = max(0, min(self.docs[i].scroll_x, maxw - width))
        for e in t.take_events("mouse", r):
            if e.button == "wheel_left" or (e.button == "wheel_up" and e.mods & SHIFT != 0):
                left = max(0, left - 8)
            elif e.button == "wheel_right" or (e.button == "wheel_down" and e.mods & SHIFT != 0):
                left = max(0, min(left + 8, maxw - width))
            elif e.button == "wheel_up":
                self.docs[i].scroll_y -= 3
            elif e.button == "wheel_down":
                self.docs[i].scroll_y += 3
            elif e.action == "press" and e.button == "left":
                self.focus = "main"
                var on_link = false
                for lk in self.links:
                    if lk[0].contains(e.x, e.y):
                        on_link = true
                        var url = lk[1]
                        self.open_link(url)
                if not on_link:
                    var p = (self.docs[i].scroll_y + e.y - r.y, max(0, e.x - r.x - 1) + left)
                    self.pv_sel = (p.clone(), p)
                    self.pv_drag = true
            elif self.pv_drag and (e.action == "drag" or e.action == "move"):
                var p = (max(0, self.docs[i].scroll_y + e.y - r.y), max(0, e.x - r.x - 1) + left)
                self.pv_sel = (self.pv_sel[0].clone(), p)
                # dragging past an edge scrolls
                if e.y < r.y:
                    self.docs[i].scroll_y -= 1
                elif e.y >= r.y + r.h:
                    self.docs[i].scroll_y += 1
            elif e.action == "release":
                self.pv_drag = false
        var top = max(0, min(self.docs[i].scroll_y, len(rows) - r.h))
        self.docs[i].scroll_y = top
        self.docs[i].scroll_x = left
        self.links = []
        var th = self.theme
        with a = t.at(r):
            for y in range(r.h):
                var k = top + y
                if k >= len(rows):
                    break
                var row = rows[k].clone()
                if row.bg >= 0:
                    var bx = max(0, row.bg_x - left)
                    with f = t.at(Rect(r.x + 1 + bx, r.y + y, max(0, width - bx), 1)):
                        t.fill(Style(-1, row.bg, 0))
                # the segments' columns from `left` to `left + width`
                var col = 0
                for sg in row.segs:
                    var w = text_width(sg.text)
                    var a0 = max(col, left)
                    var a1 = min(col + w, left + width)
                    if a1 > a0:
                        var part = sg.text if a0 == col and a1 == col + w else __col_slice(sg.text, a0 - col, a1 - col)
                        var px = 1 + a0 - left
                        if sg.link != "":
                            var lw = t.put_link(px, y, part, sg.link, sg.style)
                            self.links.append((Rect(r.x + px, r.y + y, lw, 1), sg.link))
                        else:
                            t.put(px, y, part, sg.style)
                    col += w
                # the selection over the row's text, reversed
                var span = __sel_cols(self.pv_sel, k, col)
                var s0 = max(span[0], left)
                var s1 = min(span[1], left + width)
                if s1 > s0:
                    var plain = __row_text(rows[k])
                    t.put(1 + s0 - left, y, __col_slice(plain, s0, s1), Style(-1, -1, REVERSE))
            var tag = ""
            if len(rows) > r.h:
                var pct = 100 * (top + r.h) / len(rows)
                tag = f" {min(100, pct)}% "
            if maxw > width:
                # a wide table: the columns shown, Left/Right to move
                tag = tag + f" ← cols {left + 1}-{min(maxw, left + width)} of {maxw} → "
            if tag != "":
                t.put(r.w - text_width(tag), 0, tag, Style(th.muted, th.panel, 0))

    def open_external(var self, target: str, label: str):
        """Hand a file or an address to this machine's applications, as
        localopen.pat allows (documents and media open; other files are
        shown in the Finder, or refused off macOS; addresses: http, https
        and mailto). A remote project's file is first copied here over
        the connection (`fetches`, stepped each frame).

        target: the absolute path or the address.
        label: how the status bar names it.
        """
        if not target.starts_with("/"):
            self.say(open_address(target))
            return
        if self.conn.link.stream():
            var f = new_fetch(target, self.open_dir, label)
            if f.error != "":
                self.say("cannot open " + label + ": " + f.error)
                return
            self.fetches.append(move f)
            self.say("copying " + label + " here…")
            self.transfers_tick_quiet()
            return
        self.say(open_path(target, label))

    def paste_image(var self, png: str):
        """Paste an image into the shown terminal: it goes to the server as
        `~/.cache/patedit/paste/<sha256>.png`, and that path is pasted into
        the program (Claude Code takes an image given as a path).

        png: the image's bytes (PNG).
        """
        if len(self.terms) == 0:
            return
        var k = max(0, min(self.term_active, len(self.terms) - 1))
        self.uploads.append(new_upload(png, self.terms[k].id))
        self.say(f"pasting an image ({png.byte_len()} bytes)…")
        self.transfers_tick_quiet()

    def transfers_tick_quiet(var self):
        """Step the transfers without a terminal (their ends are taken in
        the next frame)."""
        for k in range(len(self.fetches)):
            self.fetches[k].step(self.conn)
        for k in range(len(self.uploads)):
            self.uploads[k].step(self.conn)

    def transfers_tick(var self, t: var Terminal):
        """Step the transfers: a file copied here opens once whole, an image
        pasted types its path once on the server; frames come quickly
        while one runs.

        t: the terminal patedit draws on.
        """
        if len(self.fetches) == 0 and len(self.uploads) == 0:
            return
        var k = 0
        while k < len(self.fetches):
            if not self.fetches[k].step(self.conn):
                k += 1
                continue
            self.conn.drop_replies(self.fetches[k].forget)
            if self.fetches[k].done:
                self.say(open_path(self.fetches[k].dest, self.fetches[k].label))
            else:
                self.say("cannot open " + self.fetches[k].label + ": " + self.fetches[k].error)
            self.fetches.pop(k)
        k = 0
        while k < len(self.uploads):
            if not self.uploads[k].step(self.conn):
                k += 1
                continue
            self.conn.drop_replies(self.uploads[k].forget)
            if self.uploads[k].done:
                var path = self.uploads[k].path
                for j in range(len(self.terms)):
                    if self.terms[j].id == self.uploads[k].tid:
                        self.terms[j].paste(path)
                self.say("pasted the image as " + path)
            else:
                self.say("cannot paste the image: " + self.uploads[k].error)
            self.uploads.pop(k)
        if len(self.fetches) > 0 or len(self.uploads) > 0:
            t.wait_ms = min(t.wait_ms, 10)

    def open_link(var self, url: str):
        """Open a link of the preview: a web or mail address in the
        system's browser (open, xdg-open), a project file in the editor.

        url: the link.
        """
        if url.starts_with("http://") or url.starts_with("https://") or url.starts_with("mailto:"):
            self.open_external(url, url)
            return
        var i = self.active
        var name = self.docs[i].name
        var src = name.byte_slice(8, name.byte_len()) if name.starts_with("preview:") else name
        var target = url.split("#")[0]
        if target == "":
            return
        var parts = src.split("/")
        var dir = "/".join(parts[0:len(parts) - 1])
        var rel = target if dir == "" or target.starts_with("/") else dir + "/" + target
        if self.__exists(rel):
            self.open_file(rel)
            self.focus = "main"
        else:
            self.say("no such file: " + rel)

    def __conflict_keys(var self, t: var Terminal):
        """The keys of a conflict: keep mine, take theirs, scroll.

        t: the terminal.
        """
        var i = self.active
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            var cmd = self.lookup("conflict", e.spec())
            if cmd == "":
                cmd = self.lookup("editor", e.spec())
                if (
                    cmd != "save"
                    and cmd != "close_tab"
                    and cmd != "palette_files"
                    and cmd != "palette_commands"
                ):
                    cmd = ""
            if cmd != "":
                self.run(cmd, t)
                if self.active != i or not self.docs[i].conflict:
                    return

    def draw_conflict(var self, t: var Terminal, r: Rect):
        """A file changed on disk under unsaved edits: the difference from
        the buffer to the disk's text, and the two ways out.

        t: the terminal.
        r: the rectangle.
        """
        var i = self.active
        var take = false
        var keep = false
        with a = t.at(r):
            t.put(0, 0, " Changed on disk while you have unsaved edits ", Style(0, 3, BOLD))
            with row = t.at(Rect(r.x, r.y + 1, r.w, 1)):
                with btns = t.row():
                    keep = t.button("k: keep mine")
                    take = t.button("t: take theirs")
                    t.label("  (- yours, + on disk)", Style(self.theme.muted, -1, ITALIC))
            var lines = self.docs[i].conflict_diff.clone()
            var h = max(0, r.h - 3)
            self.docs[i].conflict_scroll = max(0, min(self.docs[i].conflict_scroll, len(lines) - 1))
            for y in range(h):
                var k = self.docs[i].conflict_scroll + y
                if k >= len(lines):
                    break
                var l = lines[k]
                var st = Style()
                if l.starts_with("@@"):
                    st = Style(self.theme.accent, -1, 0)
                elif l.starts_with("-"):
                    st = Style(self.theme.red(), -1, 0)
                elif l.starts_with("+"):
                    st = Style(self.theme.green(), -1, 0)
                t.put(0, 3 + y, l.replace("\t", "    "), st)
        for e in t.take_events("mouse", r):
            if e.button == "wheel_up":
                self.docs[i].conflict_scroll = max(0, self.docs[i].conflict_scroll - 3)
            elif e.button == "wheel_down":
                self.docs[i].conflict_scroll += 3
        if keep:
            self.run("keep_mine", t)
        elif take:
            self.run("take_theirs", t)

    def draw_term(var self, t: var Terminal):
        """The bottom pane: the terminal tabs (the last one, +, opens a
        shell) and the shown terminal, which gets every key but the
        reserved ones while focused.

        t: the terminal.
        """
        with p = t.column():
            var r = t.region()
            self.__focus_click(t, r, "term")
            with hdr = t.row():
                self.__header(t, "3", "term")
                var titles: list[str] = []
                for tt in self.terms:
                    titles.append(tt.title())
                var hr = t.region()
                with tabs_col = t.column(max(1, hr.w - 9)):
                    if len(titles) > 0:
                        var tb = t.tabs("term.tabs", titles, self.term_active, true)
                        if tb.closed >= 0 and tb.closed < len(self.terms):
                            self.close_term(tb.closed)
                        elif tb.moved >= 0:
                            # a tab dragged by its title to another place
                            self.move_term(tb.moved, tb.to)
                            self.term_active = tb.selected
                            self.focus = "term"
                        elif tb.selected != self.term_active:
                            self.term_active = tb.selected
                            self.focus = "term"
                var plus = Rect(hr.x + hr.w - 3, hr.y, 3, 1)
                with pl = t.at(plus):
                    t.put(0, 0, " + ", Style(self.theme.fg, self.theme.panel, BOLD))
                if t.clicked(plus):
                    self.run("new_terminal", t)
            with c = t.column():
                var cr = t.region()
                self.term_rect = cr
                if len(self.terms) == 0:
                    with a = t.at(cr):
                        t.put(
                            1,
                            0,
                            "no terminal: click + or Alt+X > New terminal",
                            Style(self.theme.muted, -1, ITALIC),
                        )
                    return
                var k = max(0, min(self.term_active, len(self.terms) - 1))
                self.term_active = k
                var focused = (
                    self.focus == "term"
                    and not self.palette.open
                    and not self.agent_form.open
                )
                for j in range(len(self.terms)):
                    self.terms[j].focus(focused and j == k)
                var evs = self.__pane_mouse(t, "term", cr)
                for e in evs:
                    if e.action == "press":
                        self.dragging = "term"
                    if e.action == "release":
                        self.dragging = ""
                    if self.terms[k].mouse(e, cr):
                        var w = Writer()
                        w.i(self.terms[k].id)
                        var sel = self.__call("term_selection", w).s()
                        if sel != "":
                            self.copy_out(t, sel)
                            self.say("copied the selection")
                # the screen shown is the server's for this size: a new
                # size, or a terminal not shown before, is fetched now
                var fresh = self.terms[k].fit(cr.w, cr.h)
                var tid = self.terms[k].id
                if tid != 0 and tid != self.watching:
                    self.__drain()
                    self.conn.input(tid, "watch", Writer())
                    self.watching = tid
                    fresh = true
                if fresh or len(self.terms[k].out) > 0:
                    self.__drain()
                    self.conn.pump()
                    self.__take()
                self.terms[k].draw(t, cr, focused)

    def __term_keys(var self, t: var Terminal):
        """The focused terminal gets every key left (the reserved ones were
        taken) and the pastes; Enter restarts a program that ended.

        t: the terminal.
        """
        if len(self.terms) == 0:
            return
        var k = max(0, min(self.term_active, len(self.terms) - 1))
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            if e.mods & SUPER != 0:
                # a Cmd key is the Mac's command, never the program's input
                # (dropping Cmd would send Cmd+V as "v"): Cmd+C copies the
                # selection; Cmd+V pastes this machine's clipboard into the
                # program, an image as the path of its copy on the server
                if e.key == "c":
                    var w = Writer()
                    w.i(self.terms[k].id)
                    var sel = self.__call("term_selection", w).s()
                    if sel != "":
                        self.copy_out(t, sel)
                        self.say("copied the selection")
                if e.key == "v":
                    var png = clip_image() if self.clip_system else ""
                    if png != "":
                        self.paste_image(png)
                    else:
                        var clip = self.paste_in()
                        if clip != "":
                            self.terms[k].paste(clip)
                continue
            if e.mods == CTRL and e.key == "v" and self.clip_system:
                # Ctrl+V is how Claude Code pastes an image: with an image on
                # this machine's clipboard it goes over as its path on the
                # server; otherwise Ctrl+V is the program's key
                var png = clip_image()
                if png != "":
                    self.paste_image(png)
                    continue
            if self.terms[k].exit_code >= 0 and self.lookup("terminal", e.spec()) == "term_restart":
                # its session exists: Claude Code refuses a second
                # --session-id for it, so a restart runs the resume command
                self.start_term(k, self.term_rect.w, self.term_rect.h, "", true)
                continue
            self.terms[k].key(e)
        for e in t.take_events("paste"):
            self.terms[k].paste(e.text)

    def __list_tab(self) -> int:
        """The sidebar's list of changed files: the Git tab in a
        repository, else the Changed tab.

        returns: 2 or 1.
        """
        return 2 if self.git.st.repo else 1

    def __side_keys(var self, t: var Terminal):
        """The sidebar's keys: the tree's, the changed list's, or the Git
        tab's (the commit message field takes its own while edited).

        t: the terminal.
        """
        if self.side_tab == 2 and self.git.editing:
            return
        if self.side_tab == 3:
            # the Search tab: its keys; the others go to its query field
            for b in self.table:
                if b.context == "search":
                    while t.key(b.key):
                        self.run(b.command, t)
            return
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            var sc = self.lookup("sidebar", e.spec())
            if sc != "":
                self.run(sc, t)
                continue
            if self.side_tab == 1:
                var c = self.lookup("changed", e.spec())
                if c != "":
                    self.__changed_command(c.byte_slice(8, c.byte_len()))
                continue
            if self.side_tab == 2:
                var g = self.git.key(e)
                if g == "retry_term":
                    self.git_retry_in_term(t)
                elif g != "":
                    self.git_action(g)
                    self.redraw = true
                continue
            var cmd = self.lookup("tree", e.spec())
            if cmd != "":
                if self.tree_dirty:
                    self.build_tree()
                self.run(cmd, t)

    def project_name(self) -> str:
        """The project's name: its directory's last component.

        returns: the name.
        """
        var parts = self.root.split("/")
        var n = parts[len(parts) - 1]
        return n if n != "" else self.root

    def draw_status(var self, t: var Terminal):
        """The status bar: the project's name (on the theme's accent), follow
        mode, the file and the cursor, a message, the main keys.

        t: the terminal.
        """
        var th = self.theme
        var link_status = self.conn.link.status()
        if link_status != "":
            # the thin reconnecting bar: the screen as it was above it
            with a = t.column():
                var row = t.region()
                with b = t.at(row):
                    t.fill(Style(th.bg, th.yellow(), 0))
                    var bar = " " + link_status + " "
                    if self.message != "" and perf_counter() - self.message_time < 6.0:
                        bar = bar + "| " + self.message + " "
                    else:
                        bar = bar + "(typing in files is kept) "
                    t.put(0, 0, truncate(bar, row.w), Style(th.bg, th.yellow(), BOLD))
            return
        if self.clip_ask[0] >= 0:
            # a program's copy, asked about
            with a = t.column():
                var row = t.region()
                with b = t.at(row):
                    t.fill(Style(th.bg, th.yellow(), 0))
                    t.put(0, 0, truncate(self.__clip_question(), row.w), Style(th.bg, th.yellow(), BOLD))
            return
        if self.tuning:
            with a = t.column():
                var row = t.region()
                with b = t.at(row):
                    t.fill(Style(th.on_accent(), th.accent, 0))
                    t.put(0, 0, truncate(self.tune_status(), row.w), Style(th.on_accent(), th.accent, BOLD))
            return
        with a = t.column():
            var row = t.region()
            with b = t.at(row):
                t.fill(Style(th.fg, th.panel, 0))
                var x = 0
                x += t.put(x, 0, " " + self.project_name() + " ", Style(th.on_accent(), th.accent, BOLD))
                x += 1
                var fst = Style(th.bg, th.green(), BOLD) if self.follow else Style(th.muted, th.line, 0)
                x += t.put(x, 0, " FOLLOW " if self.follow else " follow off ", fst)
                x += 1
                # the hints right: "F1 help" stays while the project's name
                # fits; the file's line and the message share what is left
                var hint = ""
                var hints = [
                    "Alt+X commands  Alt+1/2/3 panes  Alt+Q quit  F1 help ",
                    "Alt+X commands  F1 help ",
                    "F1 help ",
                ]
                var hw = 0
                for k in range(len(hints)):
                    var hk = hints[k]
                    if (
                        hint == ""
                        and (x + 1 + text_width(hk) <= row.w and (k == 2 or x + 50 + text_width(hk) <= row.w))
                    ):
                        hint = hk
                        hw = text_width(hk)
                var room = row.w - hw - 1
                if self.active >= 0 and self.active < len(self.docs):
                    var d = self.docs[self.active]
                    var info = (
                        d.name
                        + (" ●" if d.dirty() else "")
                        + f"  Ln {d.cur.line + 1}, Col {d.cursor_x() + 1}"
                    )
                    if d.name.starts_with("preview:"):
                        info = (
                            "Preview "
                            + d.name.byte_slice(8, d.name.byte_len())
                            + "  (Alt+V: the file)"
                        )
                    elif d.readonly:
                        info = info + "  [read-only]"
                    if room - x > 4:
                        x += t.put(x, 0, truncate(info, room - x), Style(th.fg, th.panel, 0))
                        x += 2
                if self.message != "" and perf_counter() - self.message_time < 6.0 and room - x > 4:
                    x += t.put(x, 0, truncate(self.message, room - x), Style(th.yellow(), th.panel, 0))
                if hint != "":
                    t.put(row.w - hw, 0, hint, Style(th.muted, th.panel, 0))

    # ---- the state file ---------------------------------------------------

    def save_state(var self):
        """Have the server write the state file: the panes, the open files
        and every file's cursor, the terminal tabs and their histories,
        the texts last looked at of the files changed since."""
        self.saved_at = perf_counter()
        for i in range(len(self.docs)):
            self.__remember(i)
        var docs: list[Json] = []
        # the shown tab's index among the saved ones (a diff tab is not
        # saved: the saved tab before it)
        var shown = -1
        var shown_name = ""
        if self.active >= 0 and self.active < len(self.docs):
            shown_name = self.docs[self.active].name
        var before = -1
        for i in range(len(self.docs)):
            var d = self.docs[i]
            if not d.name.starts_with("git:"):
                docs.append(
                    obj(
                        [
                            ("path", jstr(d.name)),
                            ("preview", jbool(d.preview)),
                            ("pinned", jbool(d.pinned)),
                        ],
                    ),
                )
                if d.name == shown_name:
                    shown = len(docs) - 1
                if i < self.active:
                    before = len(docs) - 1
        if shown < 0 and self.active >= 0 and len(docs) > 0:
            shown = max(before, 0)
        var pos: list[(str, Json)] = []
        for k in self.positions.keys():
            var p = self.positions[k]
            pos.append((k, jarr([jint(p[0]), jint(p[1]), jint(p[2]), jint(p[3])])))
        var terms: list[Json] = []
        var logs = Writer()
        var nlogs = 0
        for i in range(len(self.terms)):
            if self.terms[i].kind == "cmd":
                # a one-off command (a push rerun for its credentials)
                continue
            var log = f"term-{i}.log"
            # the server writes the terminal's history there
            logs.i(self.terms[i].id)
            logs.s(log)
            nlogs += 1
            terms.append(
                obj(
                    [
                        ("name", jstr(self.terms[i].name)),
                        ("kind", jstr(self.terms[i].kind)),
                        ("command", jstr(self.terms[i].command)),
                        ("resume", jstr(self.terms[i].resume)),
                        ("history", jstr(log)),
                    ],
                ),
            )
        var exp: list[Json] = []
        for e in self.expanded:
            exp.append(jstr(e))
        # the files changed since last looked at, with the text looked at
        var chg: list[Json] = []
        var seen = Writer()
        var nseen = 0
        for k in range(len(self.changed)):
            var rel = self.changed[k]
            if self.seen.contains(rel):
                var f = f"seen-{k}.txt"
                seen.s(f)
                seen.s(self.seen[rel])
                nseen += 1
                chg.append(obj([("path", jstr(rel)), ("seen", jstr(f))]))
        var pairs: list[(str, Json)] = []
        pairs.append(("version", jint(1)))
        pairs.append(("root", jstr(self.root)))
        # an old file's sizes not laid out yet stay in cells
        if self.old_side_w >= 0:
            pairs.append(("side_w", jint(self.old_side_w)))
        else:
            pairs.append(("side_frac", jfloat(self.side_frac)))
        if self.old_term_h >= 0:
            pairs.append(("term_h", jint(self.old_term_h)))
        else:
            pairs.append(("term_frac", jfloat(self.term_frac)))
        pairs.append(("side_visible", jbool(self.side_visible)))
        pairs.append(("term_visible", jbool(self.term_visible)))
        # the Search tab is saved apart: a patedit without it reads the
        # Files tab
        pairs.append(("side_tab", jint(0 if self.side_tab == 3 else self.side_tab)))
        pairs.append(("search", jbool(self.side_tab == 3)))
        pairs.append(("search_query", jstr(self.search_query)))
        pairs.append(("focus", jstr(self.focus)))
        pairs.append(("follow", jbool(self.follow)))
        if self.theme_chosen:
            # the theme kept, not one previewed in the palette
            var tn = self.theme_kept if self.palette.open and self.palette.mode == "themes" else self.theme.name
            pairs.append(("theme", jstr(tn)))
        pairs.append(("docs", jarr(docs)))
        pairs.append(("active", jint(shown)))
        pairs.append(("positions", obj(pos)))
        pairs.append(("expanded", jarr(exp)))
        pairs.append(("git_head", jstr(self.git_head)))
        var nw: list[Json] = []
        for f in self.nowrap:
            nw.append(jstr(f))
        pairs.append(("nowrap", jarr(nw)))
        pairs.append(("changed", jarr(chg)))
        pairs.append(("terms", jarr(terms)))
        pairs.append(("term_active", jint(self.term_active)))
        var st = obj(pairs)
        var a = Writer()
        a.s(dump(st) + "\n")
        a.i(nlogs)
        a.raw(logs.text())
        a.i(nseen)
        a.raw(seen.text())
        self.__call("save_state", a)

    def load_theme(var self):
        """Read only the project's chosen theme from the state file (a
        fresh start keeps it)."""
        var text = self.__call("load_state", Writer()).s()
        if text == "":
            return
        try:
            var st = parse(text)
            var tn = jstr_or(jfield(st, "theme"), "")
            if tn != "":
                self.set_theme(tn, true)
        except ValueError as e:
            pass

    def load_state(var self) -> list[str] throws ValueError:
        """Read the state file back: panes, files, cursors, terminal tabs
        (their programs not started).

        returns: each terminal tab's saved history (its file in the state
            directory, which `start_terms` has the server show first).
        throws ValueError: the state file is not JSON.
        """
        var out: list[str] = []
        var r = self.__call("load_state", Writer())
        var text = r.s()
        if text == "":
            return out
        var st = parse(text)
        var tn = jstr_or(jfield(st, "theme"), "")
        if tn != "":
            self.set_theme(tn, true)
        # the sizes as fractions; an old file's in cells, made fractions
        # of the screen at the first layout
        self.side_frac = jfloat_or(jfield(st, "side_frac"), self.side_frac)
        self.term_frac = jfloat_or(jfield(st, "term_frac"), self.term_frac)
        self.old_side_w = -1 if jfield(st, "side_frac").as_float().is_some() else jint_or(jfield(st, "side_w"), -1)
        self.old_term_h = -1 if jfield(st, "term_frac").as_float().is_some() else jint_or(jfield(st, "term_h"), -1)
        self.side_visible = jbool_or(jfield(st, "side_visible"), true)
        self.term_visible = jbool_or(jfield(st, "term_visible"), true)
        self.side_tab = jint_or(jfield(st, "side_tab"), 0)
        if jbool_or(jfield(st, "search"), false):
            self.side_tab = 3
        self.search_query = jstr_or(jfield(st, "search_query"), "")
        self.focus = jstr_or(jfield(st, "focus"), "main")
        self.follow = jbool_or(jfield(st, "follow"), true)
        var pos = jfield(st, "positions")
        for k in jkeys(pos):
            var p = jitems(jfield(pos, k))
            if len(p) == 4:
                self.positions[k] = [
                    jint_or(p[0], 0),
                    jint_or(p[1], 0),
                    jint_or(p[2], 0),
                    jint_or(p[3], 0),
                ]
        for e in jitems(jfield(st, "expanded")):
            self.expanded.add(jstr_or(e, ""))
        self.git_head = jstr_or(jfield(st, "git_head"), "")
        for e in jitems(jfield(st, "nowrap")):
            self.nowrap.add(jstr_or(e, ""))
        # the files still changed since the text looked at (the server
        # compared them with the disk)
        var nc = r.i()
        for k in range(nc):
            var rel = r.s()
            self.seen[rel] = r.s()
            self.changed.append(rel)
        self.tree_dirty = true
        for d in jitems(jfield(st, "docs")):
            var rel = jstr_or(jfield(d, "path"), "")
            if rel.starts_with("preview:"):
                # a Markdown preview: again, after the tabs restored so far
                var src = rel.byte_slice(8, rel.byte_len())
                if self.doc_index(rel) < 0 and self.__exists(src):
                    var pi = self.add_preview(src, len(self.docs))
                    self.docs[pi].pinned = jbool_or(jfield(d, "pinned"), false)
            elif rel != "" and self.__exists(rel):
                var oi = self.open_file(rel, jbool_or(jfield(d, "preview"), false), false)
                if oi >= 0:
                    self.docs[oi].pinned = jbool_or(jfield(d, "pinned"), false)
        var act = jint_or(jfield(st, "active"), -1)
        if act >= 0 and act < len(self.docs):
            self.active = act
        var terms = jitems(jfield(st, "terms"))
        if len(terms) > 0:
            self.terms = []
            for tj in terms:
                var tt = TermTab(
                    jstr_or(jfield(tj, "name"), "shell"),
                    jstr_or(jfield(tj, "kind"), "shell"),
                    jstr_or(jfield(tj, "command"), ""),
                    jstr_or(jfield(tj, "resume"), ""),
                    self.root,
                )
                if tt.kind == "agent":
                    tt.shell = self.opts.agent_shell
                self.terms.append(tt)
                out.append(jstr_or(jfield(tj, "history"), ""))
            self.term_active = jint_or(jfield(st, "term_active"), 0)
        return out

    def resume_session(var self, t: Terminal) -> bool:
        """Join a session that runs on the server (a client attaching to
        `patedit --serve` while another left it): the panes and files from
        the state file, the terminals that run (not started again: their
        screens come as they are), the documents with the unsaved edits a
        client left.

        t: the terminal drawn on.
        returns: whether the server had a session running (else the
            caller starts one as usual).
        """
        var r = self.__call("session", Writer())
        var nt = r.i()
        var tabs: list[TermTab] = []
        var top = 0
        for k in range(nt):
            var tid = r.i()
            var name = r.s()
            var kind = r.s()
            var command = r.s()
            var resume = r.s()
            var cwd = r.s()
            var tt = TermTab(name, kind, command, resume, cwd)
            tt.shell = r.s()
            tt.id = tid
            tt.cols = r.i()
            tt.rows = r.i()
            tt.exit_code = r.i()
            top = max(top, tid)
            tabs.append(tt)
        var unsaved: list[str] = []
        var nu = r.i()
        for k in range(nu):
            unsaved.append(r.s())
        if nt == 0 and nu == 0:
            return false
        try:
            self.load_state()
        except ValueError as e:
            self.say("state file unreadable: " + e.message())
        if nt > 0:
            self.terms = tabs
            self.term_active = max(0, min(self.term_active, nt - 1))
            self.next_tid = top + 1
        for path in unsaved:
            var rel = path
            if path.starts_with(self.root + "/"):
                rel = path.byte_slice(self.root.byte_len() + 1, path.byte_len())
            if self.doc_index(rel) < 0:
                self.open_file(rel, false, false)
        self.started = true
        self.__term_size(t)
        self.redraw = true
        return true

    def quit_server(var self):
        """End the session on a server of its own (Alt+Q in a remote
        client): its terminals were closed; it ends after answering."""
        self.__call("quit", Writer())

def pane_cells(frac: float, room: int, least: int, other: int) -> int:
    """A pane's size in cells: its fraction of the room it shares with
    another pane, rounded, at least `least`, leaving the other pane at
    least `other` (that wins on a small screen).

    frac: the pane's fraction.
    room: the cells the two panes share.
    least: the pane's least size.
    other: the other pane's least size.
    returns: the size, 0 to `room`.
    """
    var n = int(frac * float(room) + 0.5)
    n = max(n, least)
    n = min(n, room - other)
    return max(0, min(n, room))

def __moved_index(k: int, i: int, j: int) -> int:
    """Where an item of a list goes when another moves.

    k: the item's index before the move.
    i: the moved item's index.
    j: the index the moved item takes.
    returns: the item's index after the move.
    """
    if k == i:
        return j
    if i < k and k <= j:
        return k - 1
    if j <= k and k < i:
        return k + 1
    return k

def __diff_name(mode: str, path: str) -> str:
    """A diff tab's name.

    mode: "seen", "work" or "index".
    path: the file.
    returns: the name (`git:seen:`, `git:`, `git:index:` and the path).
    """
    match mode:
        case "seen":
            return "git:seen:" + path
        case "index":
            return "git:index:" + path
        case _:
            return "git:" + path

def __diff_mode(name: str) -> (str, str):
    """A diff tab's mode and file, from its name.

    name: the name.
    returns: "seen", "work" or "index", and the path.
    """
    if name.starts_with("git:seen:"):
        return ("seen", name.byte_slice(9, name.byte_len()))
    if name.starts_with("git:index:"):
        return ("index", name.byte_slice(10, name.byte_len()))
    return ("work", name.byte_slice(4, name.byte_len()))

def __key_label(k: str) -> str:
    """A key as the palette shows it ("ctrl+shift+p" as "Ctrl+Shift+P").

    k: the key's spec.
    returns: the label.
    """
    if k == "":
        return ""
    var parts: list[str] = []
    for p in k.split("+"):
        if p.byte_len() == 1:
            parts.append(p.upper())
        else:
            parts.append(p.byte_slice(0, 1).upper() + p.byte_slice(1, p.byte_len()))
    return "+".join(parts)

def doc_command(d: var Doc, cmd: str, page: int, ro: bool, comment: str):
    """Run a moving or editing command on a document.

    d: the document.
    cmd: the command (keys.pat).
    page: the lines of a page.
    ro: whether the document is read-only (edits do nothing).
    comment: the language's line comment.
    """
    match cmd:
        case "left":
            d.left()
        case "right":
            d.right()
        case "up":
            d.vertical(-1)
        case "down":
            d.vertical(1)
        case "select_left":
            d.left(true)
        case "select_right":
            d.right(true)
        case "select_up":
            d.vertical(-1, true)
        case "select_down":
            d.vertical(1, true)
        case "word_left":
            d.word_left()
        case "word_right":
            d.word_right()
        case "select_word_left":
            d.word_left(true)
        case "select_word_right":
            d.word_right(true)
        case "home":
            d.home()
        case "end":
            d.end()
        case "select_home":
            d.home(true)
        case "select_end":
            d.end(true)
        case "doc_start":
            d.doc_start()
        case "doc_end":
            d.doc_end()
        case "select_doc_start":
            d.doc_start(true)
        case "select_doc_end":
            d.doc_end(true)
        case "page_up":
            scroll_rows(d, -page)
            d.vertical(-page)
        case "page_down":
            scroll_rows(d, page)
            d.vertical(page)
        case "select_page_up":
            d.vertical(-page, true)
        case "select_page_down":
            d.vertical(page, true)
        case "select_all":
            d.select_all()
        case "undo":
            if not ro:
                d.undo()
        case "redo":
            if not ro:
                d.redo()
        case _:
            if ro:
                return
            match cmd:
                case "backspace":
                    d.backspace()
                case "delete":
                    d.delete_forward()
                case "delete_word_back":
                    d.delete_word_back()
                case "delete_word_forward":
                    d.delete_word_forward()
                case "newline":
                    d.newline()
                case "indent":
                    d.tab()
                case "dedent":
                    d.untab()
                case "toggle_comment":
                    d.toggle_comment(comment)
                case _:
                    pass

def __axis(p: int, n: int) -> float:
    """A place along the screen as -1 to 1: the first cell -1, the last
    1, the middle cell (both middle cells of an even length) 0.

    p: the place.
    n: the length.
    returns: the value.
    """
    if n <= 1:
        return 0.0
    var mid = float(n - 1) / 2.0
    var d = float(p) - mid
    if d <= 0.5 and d >= -0.5:
        return 0.0
    return min(1.0, max(-1.0, d / mid))

def __signed(n: int) -> str:
    """A number with its sign.

    n: the number.
    returns: "+3", "-3", "0".
    """
    return f"+{n}" if n > 0 else str(n)

def new_app(root: str, opts: own Options) -> App:
    """The editor for a project, its server in this process.

    root: the project's directory (absolute).
    opts: the options.
    returns: the editor (call `restore` or `default_terms`, then frames).
    """
    return new_app_on(root, opts, local_link(root))

def new_app_on(root: str, opts: own Options, link: own Link) -> App:
    """The editor for a project, joined to its server by a link.

    root: the project's directory (absolute).
    opts: the options.
    link: the link to the server.
    returns: the editor (call `restore` or `default_terms`, then frames).
    """
    var a = App(root, opts, Conn(link))
    a.table = bindings()
    a.theme = default_theme(root)
    a.reload_themes()
    a.lexers["diff"] = lexer_for("diff")
    a.lexers["csv"] = lexer_for("csv")
    a.lexers["tsv"] = lexer_for("tsv")
    a.lexers["pat"] = lexer_for("pat")
    a.lexers["python"] = lexer_for("python")
    a.lexers["rust"] = lexer_for("rust")
    # the first exchange brings the tree
    a.sync()
    a.saved_at = perf_counter()
    return a

def __row_text(row: MdRow) -> str:
    """A preview row's text, without its styles.

    row: the row.
    returns: the text.
    """
    var parts: list[str] = []
    for sg in row.segs:
        parts.append(sg.text)
    return "".join(parts)

def __sel_cols(sel: ((int, int), (int, int)), k: int, width: int) -> (int, int):
    """The columns of a preview row a selection covers.

    sel: the selection's anchor and end, (row, column) each.
    k: the row.
    width: the row's width (where a row selected to its end stops).
    returns: the first column and the one past the last (equal: none).
    """
    var a = sel[0]
    var b = sel[1]
    if b[0] < a[0] or (b[0] == a[0] and b[1] < a[1]):
        var c = a
        a = b
        b = c
    if k < a[0] or k > b[0] or a == b:
        return (0, 0)
    var c0 = a[1] if k == a[0] else 0
    var c1 = b[1] if k == b[0] else width
    return (min(c0, width), min(c1, width))

def __col_slice(s: str, c0: int, c1: int) -> str:
    """The part of a text between two display columns (a wide character
    belongs where it starts).

    s: the text.
    c0: the first column.
    c1: the column past the last.
    returns: the part.
    """
    var out: list[str] = []
    var col = 0
    for ch in s:
        if col >= c1:
            break
        if col >= c0:
            out.append(str(ch))
        col += text_width(str(ch))
    return "".join(out)
