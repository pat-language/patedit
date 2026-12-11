"""patedit.proto: the messages between the client (drawing, keys, the
open documents' working copies) and the server (files, terminals, git,
search, the project's state), and their encoding.

A message travels as a frame: its length, then its kind (one letter),
then its content. The content is a sequence of fields, each its length
in bytes, a colon, then its bytes (a netstring without the comma): a
field holds text, a number or a nested sequence. The encoding is exact
for any text and costs a split per field, so a terminal's screen
crosses at the price of a copy.

The kinds:

- `R` (client to server) a request: `seq id op args`. Requests that are
  not state (open a file, start a terminal, save) are numbered by `id`
  and answered by number (`P`).
- `E` (client to server) a document edit: `seq doc version l0 c0 l1 c1
  text`, the text between (l0, c0) and (l1, c1) replaced, making the
  document's `version`.
- `I` (client to server) terminal input: `seq tid n op args`, `n` the
  terminal's input count (keys, paste, resize, scroll, selection).
- `P` (server to client) a reply: `seq id result`.
- `N` (server to client) a notice: `seq op args` (files changed on disk,
  a program's clipboard, a push that ended).
- `S` (server to client) a state's difference: `obj base num throwaway
  sets dels`, from the state `base` the client acknowledged to the state
  `num` (the entries set, the keys removed); the client may forget its
  states older than `throwaway`.
- `A` (either way) acknowledgements: `seq` (the last message of the other
  side's numbered stream taken in order), then each state's name and the
  number taken.

R, E and I share one numbered stream from the client, P and N one from
the server: each message is resent until acknowledged, and taken once,
in order. A state is resent as the difference from the last state
acknowledged, so a lost difference is overtaken by the next one.

A stream transport (stream.pat: ssh, a Unix socket) adds what concerns
the connection, not the session; the endpoints (sync.pat) never see it:

- `H` (either way) hello: from the client first on every connection,
  `proto token` (its random token, the same across its reconnections);
  the server answers `token root resumed` (its own token, the project's
  directory, whether the client's session went on: false when it was
  new to the server, or another client had taken it over).
- `D` (server to client) detached: `why`; the server closes the
  connection after it (another client attached).
- An empty `A` is the heartbeat: each side sends a frame at least every
  second, so a connection silent for 3 s is known dead.
"""

# the terminal modes (the emulator's bits, alacritty's): part of a
# terminal screen's state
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

# the message kinds
K_REQ = "R"
K_EDIT = "E"
K_INPUT = "I"
K_REPLY = "P"
K_NOTE = "N"
K_STATE = "S"
K_ACK = "A"
K_HELLO = "H"
K_BYE = "D"

# the protocol's version, in a hello (a client and a server of different
# versions do not talk)
PROTO = "1"

# the transfers (a file fetched to the user's machine, an image pasted to
# the server) go in parts of this many bytes, one request each
CHUNK = 262144

# the largest file fetched to the user's machine (512 MiB)
FETCH_MAX = 536870912

# the largest image pasted (64 MiB)
PASTE_MAX = 67108864

# patedit's version: a remote host's server binary is kept under
# ~/.cache/patedit/<VERSION>/ (tools/release.sh checks it is the release's)
VERSION = "0.4.0"

# ---- the field encoding ---------------------------------------------------

def raw_slice(s: str, a: int, b: int) -> str:
    """The bytes between two byte offsets of a text, wherever they fall: a
    field may hold any bytes (a part of a file, of an image), where
    `byte_slice` wants both offsets between characters.

    s: the text.
    a: the first byte (0 <= a <= b).
    b: past the last (b <= s.byte_len()).
    returns: the bytes.
    """
    if b <= a or b > s.byte_len():
        return ""
    unsafe:
        return __str_make(s.text_ptr().offset(a), b - a)
    return ""

@clone
class Writer:
    """A message's content being written, field after field.

    parts: the fields' texts so far.
    """
    parts: list[str] = []

    def s(var self, v: str):
        """Add a text.

        v: the text.
        """
        self.parts.append(str(v.byte_len()) + ":")
        self.parts.append(v)

    def i(var self, v: int):
        """Add a number.

        v: the number.
        """
        self.s(str(v))

    def b(var self, v: bool):
        """Add a flag.

        v: the flag.
        """
        self.s("1" if v else "0")

    def w(var self, sub: Writer):
        """Add a nested sequence.

        sub: its fields.
        """
        self.s(sub.text())

    def raw(var self, encoded: str):
        """Add fields already encoded (a sequence's text, spliced in).

        encoded: their text.
        """
        self.parts.append(encoded)

    def text(self) -> str:
        """The content.

        returns: the fields' text.
        """
        return "".join(self.parts)

@clone
class Reader:
    """A message's content being read, field after field (a field read
    past the end is empty).

    src: the content.
    at: the next field's offset.
    """
    src: str
    at: int = 0

    def more(self) -> bool:
        """Whether a field is left.

        returns: whether one is.
        """
        return self.at < self.src.byte_len()

    def s(var self) -> str:
        """The next field's text.

        returns: the text ("" past the end or in a broken content).
        """
        var n = self.src.byte_len()
        var c = self.at
        var len_ = 0
        while c < n and self.src.byte(c) != 58:
            var d = int(self.src.byte(c)) - 48
            if d < 0 or d > 9:
                self.at = n
                return ""
            len_ = len_ * 10 + d
            c += 1
        if c >= n or c + 1 + len_ > n:
            self.at = n
            return ""
        var v = raw_slice(self.src, c + 1, c + 1 + len_)
        self.at = c + 1 + len_
        return v

    def i(var self) -> int:
        """The next field as a number.

        returns: it (0 when not a number).
        """
        return self.s().parse_int().unwrap_or(0)

    def b(var self) -> bool:
        """The next field as a flag.

        returns: it.
        """
        return self.s() == "1"

    def r(var self) -> Reader:
        """The next field as a nested sequence.

        returns: its reader.
        """
        return Reader(self.s())

    def rest(self) -> str:
        """The fields not read yet, as encoded.

        returns: their text.
        """
        return raw_slice(self.src, self.at, self.src.byte_len())

def frame(kind: str, content: str) -> str:
    """A message as it travels: its length, its kind, its content.

    kind: the kind's letter.
    content: the content.
    returns: the frame.
    """
    return str(content.byte_len() + 1) + ":" + kind + content

def unframe(f: str) -> (str, str):
    """A frame's kind and content.

    f: one whole frame.
    returns: the kind's letter and the content ("" and "" for a broken
        frame).
    """
    var c = f.find(":")
    if c < 1:
        return ("", "")
    var n = f.byte_slice(0, c).parse_int().unwrap_or(-1)
    if n < 1 or c + 1 + n != f.byte_len():
        return ("", "")
    return (raw_slice(f, c + 1, c + 2), raw_slice(f, c + 2, f.byte_len()))

def split_frames(buf: str) -> (list[str], str):
    """The whole frames at the start of a byte stream (a stream transport
    reads into a buffer and takes them out).

    buf: the bytes received and not taken yet.
    returns: the whole frames, and the bytes after them (a frame not
        complete yet).
    """
    var out: list[str] = []
    var at = 0
    var n = buf.byte_len()
    while at < n:
        var c = at
        var len_ = 0
        while c < n and buf.byte(c) != 58:
            len_ = len_ * 10 + int(buf.byte(c)) - 48
            c += 1
        if c >= n or c + 1 + len_ > n:
            break
        out.append(raw_slice(buf, at, c + 1 + len_))
        at = c + 1 + len_
    return (out, raw_slice(buf, at, n))

# ---- the data the messages carry ------------------------------------------

@clone
class GitFile:
    """A file in a section of the status.

    path: its path, relative to the project.
    orig: the path it was renamed or copied from ("" for none).
    letter: its status letter in this section (M A D R C T U, or the two
    letters of a conflict).
    section: "staged", "changes", "untracked" or "conflicts".
    """
    path: str
    orig: str
    letter: str
    section: str

class GitStatus:
    """The repository's state.

    repo: whether the project is in a git repository.
    error: why the status could not be read ("" when it was).
    branch: the current branch ("(detached)" when HEAD is detached).
    oid: the commit HEAD names ("" before the first commit).
    upstream: the upstream branch ("" for none).
    ahead: commits ahead of the upstream.
    behind: commits behind it.
    files: the files, by section: conflicts, staged, changes, untracked.
    """
    repo: bool = false
    error: str = ""
    branch: str = ""
    oid: str = ""
    upstream: str = ""
    ahead: int = 0
    behind: int = 0
    files: list[GitFile] = []

    def count(self, section: str) -> int:
        """How many files a section has.

        section: the section.
        returns: the count.
        """
        var n = 0
        for f in self.files:
            if f.section == section:
                n += 1
        return n

@clone
class GitResult:
    """What a git command did.

    status: its exit status (-1: it did not start).
    out: its standard output.
    err: its standard error (or why it did not start).
    """
    status: int
    out: str
    err: str

    def ok(self) -> bool:
        """Whether it succeeded.

        returns: true for status 0.
        """
        return self.status == 0

    def message(self) -> str:
        """Its error's first line.

        returns: the line.
        """
        var e = self.err.trim()
        if e == "":
            e = self.out.trim()
        return e.split("\n")[0]

@clone
class Hit:
    """A line holding matches.

    path: the file's relative path.
    line: the line's index, from 0.
    text: the line (its tabs made spaces, cut at `LINE_MAX` bytes).
    spans: each match's start and end offsets in `text` (those past the
        cut left out).
    count: how many matches the line holds (all of them).
    """
    path: str
    line: int
    text: str
    spans: list[(int, int)]
    count: int

@clone
class SearchState:
    """A search's progress, shared by its task and the editor.

    gen: the search's generation (a newer search replaces it).
    query: its query.
    hits: the matching lines found so far, file after file.
    files: how many files the search covers.
    searched: how many it has read so far.
    skipped: how many it left out (binary, too large, unreadable).
    matches: how many matches the hits hold.
    done: whether it ended (every file read, or the cap reached).
    capped: whether it stopped at `HITS_MAX` lines.
    seconds: how long it took (when done).
    """
    gen: int = 0
    query: str = ""
    hits: list[Hit] = []
    files: int = 0
    searched: int = 0
    skipped: int = 0
    matches: int = 0
    done: bool = true
    capped: bool = false
    seconds: float = 0.0

def put_git_file(w: var Writer, f: GitFile):
    """Write a file of the git status.

    w: the content.
    f: the file.
    """
    w.s(f.path)
    w.s(f.orig)
    w.s(f.letter)
    w.s(f.section)

def get_git_file(r: var Reader) -> GitFile:
    """Read a file of the git status.

    r: the content.
    returns: the file.
    """
    var path = r.s()
    var orig = r.s()
    var letter = r.s()
    var section = r.s()
    return GitFile(path, orig, letter, section)

def put_git_result(w: var Writer, g: GitResult):
    """Write what a git command did.

    w: the content.
    g: the result.
    """
    w.i(g.status)
    w.s(g.out)
    w.s(g.err)

def get_git_result(r: var Reader) -> GitResult:
    """Read what a git command did.

    r: the content.
    returns: the result.
    """
    var st = r.i()
    var out = r.s()
    var err = r.s()
    return GitResult(st, out, err)

def put_hit(w: var Writer, h: Hit):
    """Write a matching line.

    w: the content.
    h: the line.
    """
    w.s(h.path)
    w.i(h.line)
    w.s(h.text)
    w.i(h.count)
    w.i(len(h.spans))
    for sp in h.spans:
        w.i(sp[0])
        w.i(sp[1])

def get_hit(r: var Reader) -> Hit:
    """Read a matching line.

    r: the content.
    returns: the line.
    """
    var path = r.s()
    var line = r.i()
    var text = r.s()
    var count = r.i()
    var n = r.i()
    var spans: list[(int, int)] = []
    for k in range(n):
        var a = r.i()
        var b = r.i()
        spans.append((a, b))
    return Hit(path, line, text, spans, count)
