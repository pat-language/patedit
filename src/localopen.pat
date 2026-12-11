"""patedit.localopen: opening a file or an address on the user's machine,
and the transfers that go with the connection.

One function decides what may be opened (`open_action`), and every path
that opens something on this machine goes through `open_path` or
`open_address`: a binary file of a local project, a link of the
Markdown preview, a file fetched from a remote project.

- Documents and media open with the system's application: the
  lower-cased extensions of `OPEN_EXTS`. Anything else is shown in the
  Finder on macOS (`open -R`), and refused with a message elsewhere.
- Addresses: http, https and mailto only.
- A file of a remote project is fetched over the connection (`Fetch`,
  256 KiB a request, 512 MiB at most, written to disk as it comes) into
  a directory of its own under `open_base()`: `~/Library/Caches/patedit/
  open/` on macOS, `$XDG_CACHE_HOME/patedit/open` elsewhere, directories
  0700, files 0600 and marked as downloaded (macOS's quarantine), copies
  older than 24 h removed. Its name is kept to its last component,
  without bidi controls, control characters, or a leading `-` or `.`.
- An image pasted into a terminal goes the other way (`Upload`): to the
  server's `~/.cache/patedit/paste/<sha256>.png`.

The opener is `$PATEDIT_OPENER` when set (the tests record what it is
given), else `open` on macOS, `xdg-open` elsewhere.
"""

from std.fs import exists, makedirs, chmod, list_dir, mtime, remove
from std.process import env_var, run_process
from std.time import time_ns, perf_counter
from std.crypto import sha256_hex, encode_utf8
from proto import Writer, Reader, raw_slice, CHUNK, FETCH_MAX
from client import Conn, CALL_WAIT
from stream import file_open, file_write_at, fd_close, random_token, FILE_NEW
from clipboard import is_mac

extern "C":
    fn pe_quarantine(path: str) -> int

# the extensions that open with the system's application (lower case)
OPEN_EXTS = [
    "pdf",
    "png",
    "jpg",
    "jpeg",
    "gif",
    "webp",
    "heic",
    "tiff",
    "bmp",
    "svg",
    "mp4",
    "mov",
    "m4a",
    "mp3",
    "wav",
    "csv",
    "txt",
    "docx",
    "xlsx",
    "pptx",
    "html",
]

# the requests a transfer keeps in flight
WINDOW = 4

# fetched copies older than this are removed (seconds)
OPEN_KEEP = 86400.0

def __bidi(c: int) -> bool:
    """Whether a character is a bidi control (it can make a name read as
    another).

    c: its code point.
    returns: whether it is one (U+202A to U+202E, U+2066 to U+2069).
    """
    return (c >= 0x202A and c <= 0x202E) or (c >= 0x2066 and c <= 0x2069)

def clean_name(name: str) -> str:
    """A file name as written on this machine: its last component, without
    bidi controls or control characters, without a leading `-` or `.`.

    name: the name (or a path).
    returns: it cleaned, "file" when nothing is left.
    """
    var parts = name.split("/")
    var base = parts[len(parts) - 1]
    var out: list[str] = []
    for ch in base:
        var c = int(ch)
        if c >= 32 and c != 127 and not __bidi(c) and not (c >= 128 and c < 160):
            out.append(str(ch))
    var s = "".join(out)
    while s.starts_with("-") or s.starts_with("."):
        s = s.byte_slice(1, s.byte_len())
    return s if s != "" else "file"

def ext_of(name: str) -> str:
    """A file's extension, lower-cased, as `open_action` judges it.

    name: the name (or a path): cleaned first.
    returns: the extension ("" for none).
    """
    var parts = clean_name(name).split(".")
    if len(parts) < 2:
        return ""
    return parts[len(parts) - 1].lower()

def open_action(name: str, mac: bool) -> str:
    """What may be done with a file on this machine: the one rule, for
    local and fetched files alike.

    name: its name (or path).
    mac: whether this machine is a Mac.
    returns: "open" (the system's application), "reveal" (shown in the
        Finder) or "refuse".
    """
    if OPEN_EXTS.contains(ext_of(name)):
        return "open"
    return "reveal" if mac else "refuse"

def address_ok(url: str) -> bool:
    """Whether an address may be opened.

    url: the address.
    returns: whether it is http, https or mailto.
    """
    var u = url.lower()
    return u.starts_with("http://") or u.starts_with("https://") or u.starts_with("mailto:")

def opener() -> str:
    """The system's opener.

    returns: `$PATEDIT_OPENER`, else `open` (macOS) or `xdg-open`.
    """
    var o = env_var("PATEDIT_OPENER").unwrap_or("")
    if o != "":
        return o
    return "open" if is_mac() else "xdg-open"

def __run(argv: list[str]) -> str:
    """Run the opener.

    argv: it and its arguments.
    returns: "" when it succeeded, else why not.
    """
    match run_process(argv):
        case Ok(o):
            if o.status == 0:
                return ""
            var why = o.err.trim()
            return argv[0] + " failed" + (": " + why if why != "" else f" (status {o.status})")
        case Err(e):
            return e.message()

def open_path(path: str, label: str) -> str:
    """Open a file of this machine as `open_action` allows: with the
    system's application, shown in the Finder, or refused.

    path: its absolute path.
    label: how the message names it.
    returns: the message to show.
    """
    var mac = is_mac()
    match open_action(path, mac):
        case "open":
            var err = __run([opener(), path])
            if err == "":
                return "opened " + label + " with the system's application"
            return "cannot open " + label + ": " + err
        case "reveal":
            var err = __run([opener(), "-R", path])
            if err == "":
                return "not opened: " + label + " is shown in the Finder (only documents and media open)"
            return "cannot show " + label + ": " + err
        case _:
            return "not opened: " + label + " (only documents and media open)"

def open_address(url: str) -> str:
    """Open a web or mail address in the system's browser or mail.

    url: the address.
    returns: the message to show.
    """
    if not address_ok(url):
        return "not opened: only http, https and mailto addresses open"
    var err = __run([opener(), url])
    return "opened " + url if err == "" else "cannot open " + url + ": " + err

def open_base() -> str:
    """Where fetched copies go: `~/Library/Caches/patedit/open` on macOS,
    `$XDG_CACHE_HOME/patedit/open` (default `~/.cache`) elsewhere.

    returns: the directory.
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    if is_mac():
        return home + "/Library/Caches/patedit/open"
    var xdg = env_var("XDG_CACHE_HOME").unwrap_or("")
    return (xdg if xdg != "" else home + "/.cache") + "/patedit/open"

def __private_dir(d: str) -> bool:
    """Make a directory (and its parents), the directory itself 0700.

    d: the directory.
    returns: whether it is there.
    """
    if not exists(d):
        makedirs(d).unwrap_or(none)
    chmod(d, 0o700).unwrap_or(none)
    return exists(d)

def remove_older(dir: str, age: float):
    """Remove what a directory holds that is older than an age.

    dir: the directory.
    age: the age, in seconds.
    """
    var now = float(time_ns()) / 1e9
    match list_dir(dir):
        case Ok(names):
            for n in names:
                var p = dir + "/" + n
                if now - mtime(p).unwrap_or(now) > age:
                    run_process(["rm", "-rf", "--", p])
        case Err(_):
            pass

def fetch_dest(base: str, name: str) -> str:
    """A fresh place for a fetched copy: a directory of its own under the
    base (0700, the base's copies older than 24 h removed first).

    base: the copies' directory ("" for `open_base()`).
    name: the file's name (cleaned here).
    returns: the copy's path ("" when the directory cannot be made).
    """
    var b = base if base != "" else open_base()
    # the base's parent is patedit's own: private too
    var parts = b.split("/")
    var parent = "/".join(parts[0:len(parts) - 1])
    if parent != "" and not __private_dir(parent):
        return ""
    if not __private_dir(b):
        return ""
    remove_older(b, OPEN_KEEP)
    var d = b + "/" + str(time_ns()) + "-" + random_token().byte_slice(0, 8)
    if not __private_dir(d):
        return ""
    return d + "/" + clean_name(name)

def quarantine(path: str) -> bool:
    """Mark a file as downloaded (macOS: `com.apple.quarantine`, so the
    system asks before running it or what it holds).

    path: the file.
    returns: whether it is marked (true where there is no such mark).
    """
    unsafe:
        return pe_quarantine(path) >= 0
    return false

class Fetch:
    """A file of the server being copied to this machine, a few requests
    in flight, each part written as it comes (in order).

    src: its absolute path on the server.
    dest: the copy's path here.
    label: how the messages name it.
    size: its size (-1 before the first answer).
    asked: the requests in flight: their number and offset, in order.
    next_off: the next offset to ask for.
    got: the bytes written.
    fd: the copy's descriptor (-1 before the first part).
    error: why it failed ("" while it did not).
    done: whether the copy is whole.
    last: when the last answer came (seconds, the link's clock).
    forget: the requests whose answers are no longer wanted (a failure),
        for the caller to drop (`Conn.drop_replies`).
    """
    src: str
    dest: str
    label: str
    size: int = -1
    asked: list[(int, int)] = []
    next_off: int = 0
    got: int = 0
    fd: int = -1
    error: str = ""
    done: bool = false
    last: float = -1.0
    forget: list[int] = []

    def ended(self) -> bool:
        """Whether it ended (whole, or failed).

        returns: whether it did.
        """
        return self.done or self.error != ""

    def __fail(var self, why: str):
        """End it on an error, the partial copy removed.

        why: the error.
        """
        self.error = why
        self.forget = []
        for a in self.asked:
            self.forget.append(a[0])
        self.asked = []
        if self.fd >= 0:
            fd_close(self.fd)
            self.fd = -1
        if exists(self.dest):
            remove(self.dest).unwrap_or(none)

    def __take(var self, off: int, r: var Reader):
        """Take an answer: `error size bytes` for a request at an offset.

        off: the request's offset.
        r: the answer.
        """
        var err = r.s()
        var size = r.i()
        var bytes = r.s()
        if err != "":
            self.__fail(err)
            return
        if self.size < 0:
            if size > FETCH_MAX:
                self.__fail(f"{size} bytes: over the 512 MiB limit")
                return
            self.size = size
        elif size != self.size:
            self.__fail("it changed while it was copied")
            return
        if self.fd < 0:
            self.fd = file_open(self.dest, FILE_NEW)
            if self.fd < 0:
                self.__fail("cannot write " + self.dest)
                return
            quarantine(self.dest)
        if bytes.byte_len() == 0 and off < self.size:
            self.__fail("it changed while it was copied")
            return
        if file_write_at(self.fd, bytes, off) != 0:
            self.__fail("cannot write " + self.dest)
            return
        self.got += bytes.byte_len()
        if self.got >= self.size:
            fd_close(self.fd)
            self.fd = -1
            self.done = true

    def step(var self, conn: var Conn) -> bool:
        """Take the answers that came, in order, and ask for what is due
        (nothing waits here: the caller pumps the connection).

        conn: the connection.
        returns: whether it ended.
        """
        if self.ended():
            return true
        var now = conn.link.now()
        if self.last < 0.0:
            self.last = now
        while len(self.asked) > 0 and not self.ended():
            match conn.take_reply(self.asked[0][0]):
                case Some(s):
                    var off = self.asked[0][1]
                    self.asked.pop(0)
                    var r = Reader(s)
                    self.__take(off, r)
                    self.last = now
                case None:
                    break
        if self.ended():
            return true
        while len(self.asked) < WINDOW and (
            (self.size < 0 and self.next_off == 0) or (self.size >= 0 and self.next_off < self.size)
        ):
            var w = Writer()
            w.s(self.src)
            w.i(self.next_off)
            w.i(CHUNK)
            self.asked.append((conn.request("fetch", w), self.next_off))
            self.next_off += CHUNK
        if conn.link.stream() and not conn.link.virtual and now - self.last > CALL_WAIT:
            self.__fail("no answer from the server")
        return self.ended()

def new_fetch(src: str, base: str, label: str) -> Fetch:
    """A copy of a server's file to start.

    src: its absolute path there.
    base: the copies' directory ("" for `open_base()`).
    label: how the messages name it.
    returns: the fetch (failed at once when no place can be made).
    """
    var f = Fetch(src, "", label)
    f.dest = fetch_dest(base, src)
    if f.dest == "":
        f.error = "cannot make a directory under " + (base if base != "" else open_base())
    return f

def run_to_end(conn: var Conn, f: var Fetch):
    """Run a fetch to its end, pumping the connection (the tests; the
    editor steps it frame by frame).

    conn: the connection.
    f: the fetch.
    """
    var start = perf_counter()
    while not f.step(conn):
        conn.pump()
        if f.step(conn):
            break
        conn.link.idle(10)
        if perf_counter() - start > 120.0:
            f.error = "too slow"
            break
    conn.drop_replies(f.forget)
    f.forget = []

def paste_name(png: str) -> str:
    """The name a pasted image takes on the server.

    png: its bytes.
    returns: `<sha256>.png`.
    """
    return sha256_hex(encode_utf8(png)) + ".png"

class Upload:
    """An image pasted into a terminal, being copied to the server's
    `~/.cache/patedit/paste/<sha256>.png`, a few parts in flight.

    data: its bytes (PNG).
    sha: their SHA-256 (hex).
    tid: the terminal it is typed into once there.
    asked: the requests in flight (their numbers).
    next_off: the next offset to send.
    path: where it is on the server (once there).
    error: why it failed ("" while it did not).
    done: whether it is there (every answer taken).
    forget: the requests whose answers are no longer wanted (a failure).
    """
    data: str
    sha: str
    tid: int
    asked: list[int] = []
    next_off: int = 0
    path: str = ""
    error: str = ""
    done: bool = false
    forget: list[int] = []

    def ended(self) -> bool:
        """Whether it ended.

        returns: whether it did.
        """
        return self.done or self.error != ""

    def step(var self, conn: var Conn) -> bool:
        """Take the answers that came and send what is due.

        conn: the connection.
        returns: whether it ended.
        """
        while len(self.asked) > 0 and not self.ended():
            match conn.take_reply(self.asked[0]):
                case Some(s):
                    self.asked.pop(0)
                    var r = Reader(s)
                    var err = r.s()
                    var path = r.s()
                    if err != "":
                        self.error = err
                        self.forget = self.asked.clone()
                        self.asked = []
                    elif r.b():
                        # there (the last part, or the same image pasted
                        # before): the parts in flight are answered alike
                        self.path = path
                case None:
                    break
        if self.path != "" and len(self.asked) == 0:
            self.done = true
        if self.ended():
            return true
        if self.path != "":
            return false
        var n = self.data.byte_len()
        while len(self.asked) < WINDOW and self.next_off < n:
            var end = min(n, self.next_off + CHUNK)
            var w = Writer()
            w.s(self.sha)
            w.i(n)
            w.i(self.next_off)
            w.s(raw_slice(self.data, self.next_off, end))
            self.asked.append(conn.request("paste_put", w))
            self.next_off = end
        return self.ended()

def upload_to_end(conn: var Conn, u: var Upload):
    """Run an upload to its end, pumping the connection (the tests).

    conn: the connection.
    u: the upload.
    """
    var start = perf_counter()
    while not u.step(conn):
        conn.pump()
        if u.step(conn):
            break
        conn.link.idle(10)
        if perf_counter() - start > 120.0:
            u.error = "too slow"
            break
    conn.drop_replies(u.forget)
    u.forget = []

def new_upload(png: str, tid: int) -> Upload:
    """An image to copy to the server.

    png: its bytes.
    tid: the terminal its path is typed into.
    returns: the upload.
    """
    return Upload(png, sha256_hex(encode_utf8(png)), tid)
