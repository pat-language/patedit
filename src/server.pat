"""patedit.server: the side of patedit that owns the project: its files
on disk (reading, saving, watching), the terminals and their programs,
the agents, git, the search, and the project's state under
`~/.local/state/patedit/`.

It is driven by frames (proto.pat): `receive` takes what the client
sent, `step` looks at the world (the watcher, the terminals, git, the
search) and returns the frames to send. It keeps for the client:

- the numbered states `tree` (each file `f`, each empty directory `d`),
  `git` (the status, entry by entry), `search` (the results, line by
  line), `terms` (the tabs' titles and exit codes), `term:<tid>` (the
  shown terminal's screen, row by row) and `doc:<id>` (an open
  document's text and state on disk);
- each open document's working copy, which the client's edits keep in
  step, so a save writes the version the client named;
- the notices: files changed on disk (with their text), a program's
  clipboard, a push or pull that ended.

The client and the server live in one process for local use
(transport.pat); nothing here draws or reads keys.
"""

from std.fs import read_file, write_file, exists, read_bytes, rename, remove, chmod, list_dir, mtime
from std.process import env_var, run_process
from std.time import time_ns
from std.crypto import sha256_hex
from std.json import Json
from proto import (
    Writer,
    Reader,
    K_REPLY,
    K_NOTE,
    GitFile,
    GitStatus,
    GitResult,
    put_git_file,
    get_git_file,
    put_git_result,
    put_hit,
    CHUNK,
    FETCH_MAX,
    PASTE_MAX,
)
from sync import Endpoint, RTO
from stream import hello_reply, random_token, file_open, file_read_at, file_write_at, fd_close, regular_size, FILE_READ, FILE_NEW, FILE_WRITE
from termproc import TermProc, any_syncing
from textbuf import TextBuf, text_buf
from files import stat, mkdir_p, write_atomic, is_binary
from watcher import (
    watch_events,
    watch_files,
    watch_dirs,
    watch_baseline,
    watch_scan,
    watch_start,
    watch_stop,
)
from git import (
    GitJob,
    no_job,
    start_job,
    job_result,
    push_args,
    failure_kind,
    last_lines,
    ref_range,
    read_status,
    git_dir,
    diff_sides,
    stage,
    unstage,
    stage_all,
    unstage_all,
    discard,
    discard_many,
    commit,
)
from search import search_start, search_poll, search_stop
from agents import Agent, agent_list, agents_file, add_agent, session_commands, new_uuid, first_word
from native import set_term_colors, set_wake_fd
from json import parse, jfield, jitems, jstr_or

# a file larger than this opens read-only, with a note instead of its text
OPEN_MAX = 64000000

# pasted images older than this are removed (seconds: 7 days)
PASTE_KEEP = 604800.0

def paste_dir() -> str:
    """Where the images pasted into the terminals go:
    `$XDG_CACHE_HOME/patedit/paste`, by default `~/.cache/patedit/paste`.

    returns: the directory.
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    var xdg = env_var("XDG_CACHE_HOME").unwrap_or("")
    return (xdg if xdg != "" else home + "/.cache") + "/patedit/paste"

def __hex64(s: str) -> bool:
    """Whether a text is a SHA-256 in hex (64 lower-case digits).

    s: the text.
    returns: whether it is.
    """
    if s.byte_len() != 64:
        return false
    for k in range(64):
        var c = int(s.byte(k))
        if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
            return false
    return true

def fetch_part(path: str, off: int, most: int) -> Writer:
    """A part of a file, for the client to copy to the user's machine.

    path: the file's absolute path.
    off: the part's offset.
    most: its most bytes (at most `CHUNK`).
    returns: `error size bytes` (error "" when read).
    """
    var w = Writer()
    var size = regular_size(path)
    var err = ""
    if size < 0:
        err = "not a file"
    elif size > FETCH_MAX:
        err = f"{size} bytes: over the 512 MiB limit"
    var bytes = ""
    if err == "" and off < size:
        var fd = file_open(path, FILE_READ)
        if fd < 0:
            err = "cannot read it"
        else:
            var r = file_read_at(fd, off, max(0, min(most, CHUNK)))
            fd_close(fd)
            if r[0] < 0:
                err = "cannot read it"
            else:
                bytes = r[1]
    w.s(err)
    w.i(size)
    w.s(bytes)
    return w

def paste_part(sha: str, total: int, off: int, bytes: str) -> Writer:
    """Write a part of an image pasted into a terminal; the last part
    checks the whole image's SHA-256 and gives it its name,
    `<sha256>.png` (an image pasted before is there already). Images
    older than 7 days are removed then.

    sha: the image's SHA-256 (hex).
    total: its size.
    off: the part's offset.
    bytes: the part.
    returns: `error path there` (there: the image is whole on disk).
    """
    var w = Writer()
    var dir = paste_dir()
    var path = dir + "/" + sha + ".png"
    var err = ""
    var there = false
    if not __hex64(sha):
        err = "not a SHA-256"
    elif total <= 0 or total > PASTE_MAX:
        err = f"{total} bytes: over the 64 MiB limit"
    elif off < 0 or off + bytes.byte_len() > total:
        err = "a part out of the image"
    elif exists(path):
        there = true
    else:
        mkdir_p(dir)
        chmod(dir, 0o700).unwrap_or(none)
        var part = path + ".part"
        if off == 0 and exists(part):
            remove(part).unwrap_or(none)
        var fd = file_open(part, FILE_NEW if off == 0 else FILE_WRITE)
        if fd < 0 or file_write_at(fd, bytes, off) != 0:
            err = "cannot write " + part
        if fd >= 0:
            fd_close(fd)
        if err == "" and off + bytes.byte_len() == total:
            match read_bytes(part):
                case Ok(b):
                    if len(b) == total and sha256_hex(b) == sha:
                        rename(part, path).unwrap_or(none)
                        there = exists(path)
                    if not there:
                        err = "the image arrived damaged"
                case Err(_):
                    err = "cannot read " + part
            if not there:
                remove(part).unwrap_or(none)
            var now = float(time_ns()) / 1e9
            for n in list_dir(dir).unwrap_or([]):
                if now - mtime(dir + "/" + n).unwrap_or(now) > PASTE_KEEP:
                    remove(dir + "/" + n).unwrap_or(none)
    w.s(err)
    w.s(path if there else "")
    w.b(there)
    return w

class SDoc:
    """An open document's working copy on the server.

    id: the document's number (the client's).
    path: its file's absolute path.
    buf: its lines at `version`.
    version: the version the client's edits made.
    base: the file's text on disk as last read or written (CR LF made LF).
    stat: the file's state then (files.stat).
    ext: the changes made on disk outside patedit since it opened (its
        `doc:<id>` state's `ext`; `text` holds the latest one's text).
    """
    id: int
    path: str
    buf: TextBuf
    version: int = 0
    base: str = ""
    stat: str = ""
    ext: int = 0

class Server:
    """The server of a project.

    root: the project's directory (absolute).
    ep: the connection's end.
    terms: the terminal tabs' programs.
    watched: the terminals whose screen the client shows.
    docs: the open documents' working copies.
    tree_sent: whether the tree was published.
    git_st: the repository's status, as last read.
    git_dirty: whether it must be read again (the watcher saw a change).
    refreshed_at: when it was last read.
    checked_at: when the git directory was last looked at.
    gdir: the repository's git directory ("" before it is known).
    stamp: its index's and HEAD's state when last read.
    job: the push, pull or fetch running in the background.
    search_gen: the search's generation (search.pat), -1 before any.
    search_have: the matching lines published.
    search_done: whether the search ended.
    token: this server's token (a client that reconnects knows it is
        the same server).
    client: the token of the client whose session this is ("" before
        the first hello).
    orphans: the working copies a client left (another took the session
        over): a document opened again takes its unsaved edits.
    quit_asked: whether the session was quit (a server of its own then
        ends).
    """
    root: str
    ep: Endpoint = Endpoint()
    terms: list[TermProc] = []
    watched: set[int] = set()
    docs: list[SDoc] = []
    tree_sent: bool = false
    git_st: GitStatus = GitStatus()
    git_dirty: bool = true
    refreshed_at: float = -100.0
    checked_at: float = -100.0
    gdir: str = ""
    stamp: str = ""
    job: GitJob = no_job()
    search_gen: int = -1
    search_have: int = 0
    search_done: bool = true
    token: str = ""
    client: str = ""
    orphans: list[SDoc] = []
    quit_asked: bool = false

    def abs_path(self, rel: str) -> str:
        """A project file's absolute path.

        rel: its relative path (an absolute one stays).
        returns: the absolute path.
        """
        if rel.starts_with("/"):
            return rel
        return self.root + "/" + rel

    # ---- the connection -------------------------------------------------

    def receive(var self, f: str):
        """Take a frame from the client: acknowledgements, and the
        requests, edits and terminal input it frees, in order.

        f: the frame.
        """
        for m in self.ep.receive(f):
            var r = Reader(m[1])
            match m[0]:
                case "R":
                    var id = r.i()
                    var op = r.s()
                    var args = r.r()
                    var res = self.request(op, args)
                    var w = Writer()
                    w.i(id)
                    w.w(res)
                    self.ep.push(K_REPLY, w)
                case "E":
                    self.edit(r)
                case "I":
                    self.input(r)
                case _:
                    pass

    def hello(var self, content: str) -> str:
        """A client's hello: the session goes on when it is the session's
        client (a reconnection: what was not acknowledged is sent again
        at once); else the client takes it over (the streams start
        again, the states go whole, the open documents' working copies
        wait for it to open them again).

        content: the hello's fields (`proto token`).
        returns: the answer's frame.
        """
        var r = Reader(content)
        r.s()
        var tok = r.s()
        if tok == self.client and tok != "":
            self.ep.rewind()
            return hello_reply(self.token, self.root, true)
        if self.client != "":
            for d in self.docs:
                if d.buf.text() != d.base:
                    var o = SDoc(
                        d.id,
                        d.path,
                        text_buf(d.buf.text()),
                        d.version,
                        d.base,
                        d.stat,
                        d.ext,
                    )
                    self.orphans.append(o)
                self.ep.forget(f"doc:{d.id}")
            self.docs = []
        self.client = tok
        self.watched = set()
        self.ep.restart()
        return hello_reply(self.token, self.root, false)

    def __session(self) -> Writer:
        """What a client attaching to a session that runs needs: the
        terminals running, the documents with unsaved edits.

        returns: `nterms (tid name kind command resume cwd shell cols rows
            exit)* nunsaved (path)*`.
        """
        var w = Writer()
        w.i(len(self.terms))
        for p in self.terms:
            w.i(p.tid)
            w.s(p.name)
            w.s(p.kind)
            w.s(p.command)
            w.s(p.resume)
            w.s(p.cwd)
            w.s(p.shell)
            w.i(p.cols)
            w.i(p.rows)
            w.i(p.exit_code)
        w.i(len(self.orphans))
        for o in self.orphans:
            w.s(o.path)
        return w

    def step(var self, now: float) -> list[str]:
        """Look at the world: the files on disk, git, the search, the
        terminals; return what the client is to be sent.

        now: the time (seconds; the connection's clock).
        returns: the frames.
        """
        self.poll_files()
        self.git_tick(now)
        self.git_poll_job()
        self.search_tick()
        self.poll_terms()
        return self.ep.frames(now, RTO)

    def note(var self, op: str, w: Writer):
        """Send a notice.

        op: what it is ("fs", "clip", "job").
        w: its fields.
        """
        var n = Writer()
        n.s(op)
        n.w(w)
        self.ep.push(K_NOTE, n)

    # ---- the files on disk ---------------------------------------------

    def publish_tree(var self):
        """Make the `tree` state the watcher's listing: each file `f`, each
        empty directory `d`."""
        var want: dict[str, str] = {}
        for f in watch_files():
            want[f] = "f"
        for d in watch_dirs():
            want[d] = "d"
        for k in self.ep.state_keys("tree"):
            if not want.contains(k):
                self.ep.unput("tree", k)
        for k in want.keys():
            self.ep.put("tree", k, want[k])
        if len(want) == 0:
            # an empty project still has its state
            self.ep.put("tree", "", "")
            self.ep.unput("tree", "")
        self.tree_sent = true

    def poll_files(var self):
        """Take the watcher's news: the tree's listing, the open documents'
        texts on disk, a notice of the files changed (with their texts)."""
        if not self.tree_sent:
            self.publish_tree()
        var evs = watch_events()
        if len(evs) == 0:
            return
        self.git_dirty = true
        var listing = false
        var w = Writer()
        var n = 0
        for ev in evs:
            if ev.byte_len() < 3:
                continue
            var kind = ev.byte_slice(0, 1)
            var rel = ev.byte_slice(2, ev.byte_len())
            if kind == "R":
                listing = true
                continue
            if kind == "D":
                listing = true
                w.s(kind)
                w.s(rel)
                w.b(false)
                w.s("")
                n += 1
                continue
            if kind == "A":
                listing = true
            var path = self.abs_path(rel)
            var st = stat(path)
            if st == "" or is_binary(path):
                continue
            if st.split(" ")[1].parse_int().unwrap_or(0) > OPEN_MAX:
                continue
            var text = ""
            match read_file(path):
                case Ok(s):
                    text = s.replace("\r\n", "\n")
                case Err(e):
                    continue
            var open_ = false
            for k in range(len(self.docs)):
                if self.docs[k].path == path:
                    open_ = true
                    self.__new_base(k, text, st, true)
            w.s(kind)
            w.s(rel)
            w.b(open_)
            w.s("" if open_ else text)
            n += 1
        if listing:
            self.publish_tree()
        if n > 0:
            var nw = Writer()
            nw.i(n)
            nw.raw(w.text())
            self.note("fs", nw)

    def __new_base(var self, k: int, text: str, st: str, outside: bool):
        """An open document's file as now on disk: its `doc:<id>` state
        says the state on disk (`stat`), and a text changed outside
        patedit (`ext` counts them, `text` is the latest); a save's text is
        the client's own, not sent back.

        k: the document's index.
        text: the text (CR LF made LF).
        st: its state.
        outside: whether the change was made outside (else a save).
        """
        if text == self.docs[k].base and st == self.docs[k].stat:
            return
        var name = f"doc:{self.docs[k].id}"
        if outside and text != self.docs[k].base:
            self.docs[k].ext += 1
            self.ep.put(name, "text", text)
            self.ep.put(name, "ext", str(self.docs[k].ext))
        elif not outside:
            self.ep.unput(name, "text")
        self.docs[k].base = text
        self.docs[k].stat = st
        self.ep.put(name, "stat", st)

    def __doc_at(self, id: int) -> int:
        """Where an open document is.

        id: its number.
        returns: its index, -1 when not open.
        """
        for k in range(len(self.docs)):
            if self.docs[k].id == id:
                return k
        return -1

    def edit(var self, r: var Reader):
        """Apply an edit to an open document's working copy.

        r: the edit's fields (`doc version l0 c0 l1 c1 text`).
        """
        var id = r.i()
        var v = r.i()
        var l0 = r.i()
        var c0 = r.i()
        var l1 = r.i()
        var c1 = r.i()
        var text = r.s()
        var k = self.__doc_at(id)
        if k < 0 or v != self.docs[k].version + 1:
            return
        var first = self.docs[k].buf.line(l0)
        var last = self.docs[k].buf.line(l1)
        var joined = first.byte_slice(0, c0) + text + last.byte_slice(c1, last.byte_len())
        self.docs[k].buf.replace_lines(l0, l1 + 1, joined.split("\n"))
        self.docs[k].version = v

    def __open(var self, a: var Reader) -> Writer:
        """Open a file for the client: its text, whether it is read-only,
        its state on disk; a text file is kept as a working copy.

        a: `id path user preview want_baseline` (want_baseline: also the
            watcher's first text of it).
        returns: `status text readonly stat has_baseline baseline
            [unsaved working]`, the status "ok", "binary" (a binary file
            the user opened: the client hands it to an application) or
            "missing"; `unsaved` (true, or absent) with the working copy
            a client left with unsaved edits.
        """
        var id = a.i()
        var path = a.s()
        var rel = a.s()
        var user = a.b()
        var preview = a.b()
        var want = a.b()
        var w = Writer()
        var st = stat(path)
        if user and not preview and st != "" and not st.ends_with(" d") and is_binary(path):
            w.s("binary")
            return w
        if st == "" or st.ends_with(" d"):
            w.s("missing")
            return w
        var text = ""
        var readonly = false
        var size = st.split(" ")[1].parse_int().unwrap_or(0)
        if size > OPEN_MAX:
            text = "(file too large to open: " + str(size) + " bytes)"
            readonly = true
        elif is_binary(path):
            text = "(binary file: Enter or a double click opens it with the system's application)"
            readonly = true
        else:
            match read_file(path):
                case Ok(s):
                    text = s
                case Err(e):
                    text = "(cannot read: " + e.message() + ")"
                    readonly = true
        w.s("ok")
        w.s(text)
        w.b(readonly)
        w.s(st)
        var bl: Option[str] = None
        if want:
            bl = watch_baseline(rel)
        match bl:
            case Some(b):
                w.b(true)
                w.s(b)
            case None:
                w.b(false)
                w.s("")
        if not readonly:
            var lf = text.replace("\r\n", "\n")
            var k = self.__doc_at(id)
            if k >= 0:
                self.__close_doc(id)
            self.docs.append(SDoc(id, path, text_buf(lf), 0, lf, st))
            var e: dict[str, str] = {"stat": st, "ext": "0"}
            self.ep.state_known(f"doc:{id}", e)
            # the unsaved edits a client left: the client makes them its
            # own (one edit, so the document is unsaved and undo removes
            # it)
            for j in range(len(self.orphans)):
                if self.orphans[j].path == path:
                    w.b(true)
                    w.s(self.orphans[j].buf.text())
                    self.orphans.pop(j)
                    break
        return w

    def __close_doc(var self, id: int):
        """Forget an open document's working copy.

        id: its number.
        """
        var k = self.__doc_at(id)
        if k < 0:
            return
        self.docs.pop(k)
        self.ep.forget(f"doc:{id}")

    def __save(var self, a: var Reader) -> Writer:
        """Write a version of an open document to its file.

        a: `doc version crlf`.
        returns: `ok stat`.
        """
        var id = a.i()
        var v = a.i()
        var crlf = a.b()
        var w = Writer()
        var k = self.__doc_at(id)
        if k < 0 or self.docs[k].version != v:
            w.b(false)
            w.s("")
            return w
        var lf = self.docs[k].buf.text()
        var text = lf.replace("\n", "\r\n") if crlf else lf
        var path = self.docs[k].path
        if not write_atomic(path, text):
            w.b(false)
            w.s("")
            return w
        var st = stat(path)
        self.__new_base(k, lf, st, false)
        w.b(true)
        w.s(st)
        return w

    def __make_path(var self, rel: str, folder: bool) -> str:
        """Make a file (empty) or a folder in the project, its parents too.

        rel: its relative path (checked by the client).
        folder: a folder (else a file).
        returns: what went wrong ("" when made).
        """
        var path = self.abs_path(rel)
        if stat(path) != "":
            return rel + " already exists"
        var parts = rel.split("/")
        var parent = "/".join(parts[0:len(parts) - 1])
        if folder:
            if not mkdir_p(path):
                return "cannot make " + rel
        else:
            if parent != "" and not mkdir_p(self.abs_path(parent)):
                return "cannot make " + parent
            if not write_atomic(path, ""):
                return "cannot make " + rel
        watch_scan()
        self.poll_files()
        return ""

    # ---- git ------------------------------------------------------------

    def git_tick(var self, now: float):
        """Read the repository's status again when the watcher saw a change
        (at most twice a second), or when its index or HEAD changed (looked
        at every 2 seconds).

        now: the time.
        """
        if self.git_dirty and now - self.refreshed_at >= 0.5:
            self.git_refresh(now)
            return
        if self.gdir != "" and now - self.checked_at >= 2.0:
            self.checked_at = now
            if self.__git_stamp() != self.stamp:
                self.git_refresh(now)

    def __git_stamp(self) -> str:
        """The state of the repository's index and HEAD files.

        returns: their stats.
        """
        return stat(self.gdir + "/index") + "|" + stat(self.gdir + "/HEAD")

    def git_refresh(var self, now: float):
        """Read the repository's status and publish it.

        now: the time.
        """
        self.git_dirty = false
        self.refreshed_at = now
        self.checked_at = now
        self.git_st = read_status(self.root)
        if self.git_st.repo and self.gdir == "":
            self.gdir = git_dir(self.root)
        if self.gdir != "":
            self.stamp = self.__git_stamp()
        self.publish_git()

    def publish_git(var self):
        """Make the `git` state the status: its fields, then a file per
        entry (`f<k>`, in the status's order), and the job's note."""
        var g = "git"
        self.ep.put(g, "repo", "1" if self.git_st.repo else "0")
        self.ep.put(g, "error", self.git_st.error)
        self.ep.put(g, "branch", self.git_st.branch)
        self.ep.put(g, "oid", self.git_st.oid)
        self.ep.put(g, "upstream", self.git_st.upstream)
        self.ep.put(g, "ahead", str(self.git_st.ahead))
        self.ep.put(g, "behind", str(self.git_st.behind))
        self.ep.put(g, "n", str(len(self.git_st.files)))
        self.ep.put(g, "busy", self.job.note if self.job.busy() else "")
        for k in range(len(self.git_st.files)):
            var w = Writer()
            put_git_file(w, self.git_st.files[k])
            self.ep.put(g, f"f{k}", w.text())
        var k = len(self.git_st.files)
        while self.ep.has(g, f"f{k}"):
            self.ep.unput(g, f"f{k}")
            k += 1

    def git_poll_job(var self):
        """Take a finished push, pull or fetch: read the status again and
        send a notice saying how it went (with git's arguments, to run
        again in a terminal, when it wanted credentials)."""
        if not self.job.busy():
            return
        match job_result(self.job):
            case Some(r):
                var kind = self.job.kind
                var args = self.job.args.clone()
                self.job = no_job()
                self.git_refresh(self.refreshed_at + 1.0)
                var retry: list[str] = []
                var msg = ""
                if r.ok():
                    msg = kind + "ed"
                    match kind:
                        case "push":
                            var rr = ref_range(r.err)
                            msg = "pushed" + (": " + rr if rr != "" else "")
                            if args.contains("-u"):
                                msg = msg + " (upstream set)"
                        case "pull":
                            msg = "pulled: " + last_lines(r.out + "\n" + r.err, 1)
                        case _:
                            msg = (
                                "fetched"
                                + (": " + last_lines(r.err, 1) if r.err.trim() != "" else "")
                            )
                else:
                    match failure_kind(r.err + "\n" + r.out):
                        case "auth":
                            retry = args
                            msg = (
                                kind
                                + ": credentials needed ("
                                + last_lines(r.err, 1)
                                + "): a runs it in a terminal tab"
                            )
                        case "rejected":
                            msg = "push rejected: the remote has commits this branch lacks; pull (P) first"
                        case "diverged":
                            msg = "pull: the branches diverged (no fast-forward); merge or rebase in a terminal"
                        case _:
                            msg = kind + " failed: " + last_lines(r.err + "\n" + r.out, 2)
                var w = Writer()
                w.s(msg)
                w.i(len(retry))
                for a in retry:
                    w.s(a)
                self.note("job", w)
            case None:
                pass

    def __git_op(var self, a: var Reader, now: float) -> Writer:
        """Run a git command the Git tab asked for, then read the status.

        a: `act` and its arguments.
        now: the time.
        returns: what git did (proto's GitResult).
        """
        var act = a.s()
        var r = GitResult(-1, "", "unknown git action " + act)
        match act:
            case "stage":
                r = stage(self.root, a.s())
            case "unstage":
                var p = a.s()
                r = unstage(self.root, p, a.b())
            case "stage_all":
                r = stage_all(self.root)
            case "unstage_all":
                r = unstage_all(self.root, a.b())
            case "discard":
                r = discard(self.root, get_git_file(a))
            case "discard_many":
                var n = a.i()
                var fs: list[GitFile] = []
                for k in range(n):
                    fs.append(get_git_file(a))
                r = discard_many(self.root, fs)
            case "commit":
                r = commit(self.root, a.s())
            case _:
                pass
        self.git_refresh(now)
        var w = Writer()
        put_git_result(w, r)
        return w

    def __git_remote(var self, kind: str) -> Writer:
        """Start a push, pull or fetch in the background.

        kind: "push", "pull" or "fetch".
        returns: `started message` (the note while it runs, or why it did
            not start).
        """
        var w = Writer()
        if self.job.busy():
            w.b(false)
            w.s("git: " + self.job.note)
            return w
        if not self.git_st.repo:
            w.b(false)
            w.s("not a git repository")
            return w
        var args: list[str] = []
        var note = ""
        match kind:
            case "push":
                var pa = push_args(self.root, self.git_st)
                if len(pa[0]) == 0:
                    w.b(false)
                    w.s("push: " + pa[1])
                    return w
                args = pa[0]
                note = "pushing…" if pa[1] == "" else "pushing (" + pa[1] + ")…"
            case "pull":
                args = ["pull", "--ff-only"]
                note = "pulling…"
            case _:
                args = ["fetch"]
                note = "fetching…"
        self.job = start_job(self.root, kind, args, note)
        self.ep.put("git", "busy", note)
        w.b(true)
        w.s(note)
        return w

    # ---- the search -------------------------------------------------------

    def __search(var self, sid: int, query: str):
        """Search the listed files for a query, the search in progress
        ending; the `search` state starts over.

        sid: the client's number for this search.
        query: the query.
        """
        for k in self.ep.state_keys("search"):
            self.ep.unput("search", k)
        self.search_gen = search_start(self.root, watch_files(), query)
        self.search_have = 0
        self.search_done = query == ""
        self.ep.put("search", "sid", str(sid))
        self.ep.put("search", "done", "1" if self.search_done else "0")
        self.ep.put("search", "n", "0")

    def search_tick(var self):
        """Publish the matching lines found since the last step, and the
        search's progress."""
        if self.search_gen < 0 or self.search_done:
            return
        var s = search_poll(self.search_gen, self.search_have)
        if s.gen != self.search_gen:
            return
        for h in s.hits:
            var w = Writer()
            put_hit(w, h)
            self.ep.put("search", f"h{self.search_have}", w.text())
            self.search_have += 1
        var g = "search"
        self.ep.put(g, "n", str(self.search_have))
        self.ep.put(g, "files", str(s.files))
        self.ep.put(g, "searched", str(s.searched))
        self.ep.put(g, "skipped", str(s.skipped))
        self.ep.put(g, "matches", str(s.matches))
        self.ep.put(g, "capped", "1" if s.capped else "0")
        self.ep.put(g, "done", "1" if s.done else "0")
        self.search_done = s.done

    # ---- the terminals ----------------------------------------------------

    def __term_at(self, tid: int) -> int:
        """Where a terminal tab is.

        tid: its number.
        returns: its index, -1 when there is none.
        """
        for k in range(len(self.terms)):
            if self.terms[k].tid == tid:
                return k
        return -1

    def poll_terms(var self):
        """The terminals' news: programs that ended, titles, what a program
        put on the clipboard, and the shown terminals' screens."""
        var g = "terms"
        for k in range(len(self.terms)):
            var tid = self.terms[k].tid
            self.terms[k].poll()
            self.ep.put(g, f"x{tid}", str(self.terms[k].exit_code))
            self.ep.put(g, f"t{tid}", self.terms[k].title())
            var c = self.terms[k].take_clipboard()
            if c != "":
                var w = Writer()
                w.i(tid)
                w.s(c)
                self.note("clip", w)
        self.ep.put(g, "y", "1" if any_syncing() else "0")
        var shown = self.watched.clone()
        for tid in shown:
            var k = self.__term_at(tid)
            if k >= 0 and self.terms[k].changed():
                self.__publish_screen(k)

    def __publish_screen(var self, k: int):
        """Make a terminal's `term:<tid>` state its screen: a row per entry
        (`r<i>`), their count, the cursor, the modes, the scroll.

        k: the terminal's index.
        """
        var name = f"term:{self.terms[k].tid}"
        var sc = self.terms[k].screen()
        var rows = sc[0]
        for i in range(len(rows)):
            self.ep.put(name, f"r{i}", rows[i])
        var i = len(rows)
        while self.ep.has(name, f"r{i}"):
            self.ep.unput(name, f"r{i}")
            i += 1
        self.ep.put(name, "n", str(len(rows)))
        self.ep.put(name, "c", str(sc[1]))
        self.ep.put(name, "m", str(sc[2]))
        self.ep.put(name, "s", str(self.terms[k].scrolled))

    def input(var self, r: var Reader):
        """Apply terminal input: `tid n op args`.

        r: the input's fields.
        """
        var tid = r.i()
        var n = r.i()
        var op = r.s()
        var a = r.r()
        if op == "watch":
            self.watched = set()
            self.watched.add(tid)
            var j = self.__term_at(tid)
            if j >= 0:
                self.terms[j].gen = -1
            return
        var k = self.__term_at(tid)
        if k < 0:
            return
        match op:
            case "bytes":
                self.terms[k].write(a.s())
            case "nul":
                self.terms[k].write_nul()
            case "resize":
                var c = a.i()
                self.terms[k].fit(c, a.i())
            case "scroll":
                var d = a.i()
                self.terms[k].scroll(d, a.b())
            case "select":
                var act = a.i()
                var col = a.i()
                self.terms[k].select(act, col, a.i())
            case _:
                pass

    def __term_start(var self, a: var Reader) -> Writer:
        """Start (or restart) a terminal tab's program.

        a: `tid name kind command resume cwd shell cols rows history
            resuming` (history: a saved history's file in the state
            directory, "" for none).
        returns: `ok error`.
        """
        var tid = a.i()
        var name = a.s()
        var kind = a.s()
        var command = a.s()
        var resume = a.s()
        var cwd = a.s()
        var shell = a.s()
        var cols = a.i()
        var rows = a.i()
        var hist = a.s()
        var resuming = a.b()
        self.__term_close(tid)
        var prelude = ""
        if hist != "":
            var f = state_dir_of(self.root) + "/" + hist
            if exists(f):
                prelude = read_file(f).unwrap_or("")
            if prelude != "":
                prelude = prelude + "\x1b[0m\x1b[2m──── restored session ────\x1b[0m\r\n"
        var p = TermProc(tid, name, kind, command, resume, cwd, shell)
        var ok = p.start(cols, rows, prelude, resuming)
        self.terms.append(p)
        var w = Writer()
        w.b(ok)
        return w

    def __term_close(var self, tid: int):
        """End a terminal tab's program and forget it.

        tid: its number.
        """
        var k = self.__term_at(tid)
        if k < 0:
            return
        self.terms[k].close()
        self.terms.pop(k)
        self.ep.forget(f"term:{tid}")
        self.ep.unput("terms", f"x{tid}")
        self.ep.unput("terms", f"t{tid}")

    def close_terms(var self):
        """End every terminal's program."""
        for k in range(len(self.terms)):
            self.terms[k].close()

    # ---- the project's state ----------------------------------------------

    def __save_state(var self, a: var Reader):
        """Write the state file and what goes beside it: each terminal's
        history, the texts last looked at of the files changed since.

        a: `json nterms (tid log)* nseen (file text)*`.
        """
        var dir = state_dir_of(self.root)
        if not mkdir_p(dir):
            return
        var json = a.s()
        var nt = a.i()
        for k in range(nt):
            var tid = a.i()
            var log = a.s()
            var j = self.__term_at(tid)
            write_file(dir + "/" + log, self.terms[j].history() if j >= 0 else "")
        var ns = a.i()
        for k in range(ns):
            var f = a.s()
            write_file(dir + "/" + f, a.s())
        write_atomic(dir + "/state.json", json)

    def __load_state(self) -> Writer:
        """Read the state file back.

        returns: `json nchanged (path seen)*` ("" for no state file): the
            changed files listed whose text looked at is kept and differs
            from the disk's.
        """
        var w = Writer()
        var dir = state_dir_of(self.root)
        var path = dir + "/state.json"
        var text = read_file(path).unwrap_or("") if exists(path) else ""
        w.s(text)
        var chg = Writer()
        var n = 0
        if text != "":
            try:
                var st = parse(text)
                for c in jitems(jfield(st, "changed")):
                    var rel = jstr_or(jfield(c, "path"), "")
                    var f = dir + "/" + jstr_or(jfield(c, "seen"), "")
                    if rel != "" and exists(f) and exists(self.abs_path(rel)):
                        var old = read_file(f).unwrap_or("")
                        var now = read_file(self.abs_path(rel)).unwrap_or("").replace("\r\n", "\n")
                        if old != now:
                            chg.s(rel)
                            chg.s(old)
                            n += 1
            except ValueError as e:
                pass
        w.i(n)
        w.raw(chg.text())
        return w

    # ---- the requests -------------------------------------------------------

    def request(var self, op: str, a: var Reader) -> Writer:
        """Answer a request.

        op: what is asked.
        a: its arguments.
        returns: the answer's fields.
        """
        var w = Writer()
        match op:
            case "open":
                return self.__open(a)
            case "close":
                self.__close_doc(a.i())
            case "save":
                return self.__save(a)
            case "binary":
                var p = self.abs_path(a.s())
                var st = stat(p)
                w.b(st != "" and not st.ends_with(" d") and is_binary(p))
            case "read":
                var p = self.abs_path(a.s())
                var there = exists(p)
                w.b(there)
                w.s(read_file(p).unwrap_or("") if there else "")
            case "stat":
                w.s(stat(self.abs_path(a.s())))
            case "baseline":
                match watch_baseline(a.s()):
                    case Some(b):
                        w.b(true)
                        w.s(b)
                    case None:
                        w.b(false)
                        w.s("")
            case "make_path":
                var rel = a.s()
                w.s(self.__make_path(rel, a.b()))
            case "git_refresh":
                self.git_refresh(self.refreshed_at + 1.0)
            case "git_op":
                return self.__git_op(a, self.refreshed_at + 1.0)
            case "git_sides":
                var s = diff_sides(self.root, get_git_file(a))
                w.s(s[0])
                w.s(s[1])
                w.s(s[2])
                w.s(s[3])
            case "git_remote":
                return self.__git_remote(a.s())
            case "search":
                var sid = a.i()
                self.__search(sid, a.s())
            case "agents":
                var first = a.s()
                var ags = agent_list(first, a.s())
                w.i(len(ags))
                for ag in ags:
                    w.s(ag.command)
                    w.s(ag.resume)
                    w.s(ag.name)
                    w.s(ag.label())
            case "agent_cmds":
                var cmd = a.s()
                var c = session_commands(cmd, a.s(), new_uuid())
                w.s(c[0])
                w.s(c[1])
                w.s(first_word(cmd))
            case "add_agent":
                var start = a.s()
                var resume = a.s()
                var conf = agents_file()
                w.s(add_agent(conf, Agent(start, resume, a.s())))
                w.s(conf)
            case "agents_file":
                var conf = agents_file()
                if not exists(conf):
                    var parts = conf.split("/")
                    mkdir_p("/".join(parts[0:len(parts) - 1]))
                    write_file(
                        conf,
                        "# patedit agents: `name: start command | resume command` per line\n# ({session}: the tab's session id, e.g.\n# my claude: claude --session-id {session} | claude --resume {session})\n",
                    )
                w.s(conf)
            case "term_start":
                return self.__term_start(a)
            case "term_close":
                self.__term_close(a.i())
            case "term_selection":
                var k = self.__term_at(a.i())
                w.s(self.terms[k].selection() if k >= 0 else "")
            case "close_terms":
                self.close_terms()
            case "colors":
                var n = a.i()
                var cs: list[int] = []
                for k in range(n):
                    cs.append(a.i())
                set_term_colors(cs)
            case "save_state":
                self.__save_state(a)
            case "load_state":
                return self.__load_state()
            case "session":
                return self.__session()
            case "quit":
                self.quit_asked = true
            case "fetch":
                var p = self.abs_path(a.s())
                var off = a.i()
                return fetch_part(p, off, a.i())
            case "paste_put":
                var sha = a.s()
                var total = a.i()
                var off = a.i()
                return paste_part(sha, total, off, a.s())
            case _:
                pass
        return w

def new_server(root: str) -> Server:
    """The server of a project (its watcher started by `serve_start`).

    root: the project's directory (absolute).
    returns: the server.
    """
    var s = Server(root)
    s.token = random_token()
    return s

def state_dir_of(root: str) -> str:
    """Where a project's state is kept:
    `$XDG_STATE_HOME/patedit/<project, its slashes as %>`
    (`~/.local/state/...` by default).

    root: the project's absolute path.
    returns: the directory.
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    var base = env_var("XDG_STATE_HOME").unwrap_or(home + "/.local/state")
    return base + "/patedit/" + root.replace("/", "%")

def serve_start(root: str):
    """Start watching a project (a scan now, then one a second).

    root: the project's directory.
    """
    watch_start(root, 1000)

def serve_wake(fd: int):
    """Where to write when a terminal or the watcher has news (the loop
    waits on it).

    fd: the descriptor (the drawing terminal's wake pipe).
    """
    set_wake_fd(fd)

def serve_stop():
    """End the background tasks (the watcher, a search) before the process
    ends."""
    search_stop()
    watch_stop()
