"""patedit.stream: the frames (proto.pat) over a byte stream: the stdin
and stdout of a child (`ssh host patedit --attach dir`, or a local
`patedit --attach dir`), a Unix socket (the server's side), or a pipe
(the tests).

- `Wire` is one connection's bytes: what arrived and is not a whole frame
  yet, what is to write and could not be written yet (nothing here
  blocks).
- `Port` is the client's end: it starts the command that reaches the
  server, says hello, sends a heartbeat every second, notices a silent
  connection (no frame for 3 s) or a closed one, and starts the command
  again after a growing delay (0.5 s, doubled, at most 5 s; at once after
  the machine slept). A reader task takes what arrives and wakes the
  editor's loop.
- The descriptors and sockets are std.process's raw ones, the command's
  process too (its Files own the pipes, read here through their
  descriptors).

Neither side's session (sync.pat's endpoints) knows of reconnections:
the port says when a connection resumed, and the endpoint then sends
again at once what was not acknowledged.
"""

from std.sync import Arc, Mutex, Atomic
from std.time import perf_counter, time_ns
from std.crypto import random_bytes
from std.fs import is_file, file_size
from std.process import (
    start_process,
    Process,
    poll_fds,
    read_fd_bytes,
    write_fd,
    set_blocking,
    pipe,
    close_fd,
    open_fd,
    read_at,
    write_at,
    listen_unix_fd,
    connect_unix_fd,
    accept_fd,
    getpid,
    setsid,
    signal_process,
    process_exists,
)
from std.process import exe_path as std_exe_path
from proto import (
    Writer,
    Reader,
    frame,
    unframe,
    split_frames,
    raw_slice,
    K_ACK,
    K_HELLO,
    K_BYE,
    PROTO,
)

# poll's ways (fd_poll): read, write
POLL_IN = 1
POLL_OUT = 4

# a frame is sent at least this often (seconds): the heartbeat
BEAT = 1.0

# once a write failed, how long the reading task has to bring what the
# other end said last (its goodbye, the command's stderr)
LAST_WORDS = 1.0
# a connection that brought no frame for this long is dead
SILENCE = 3.0

# a command started gets this long to answer its hello (ssh connecting)
DIAL_WAIT = 20.0

# the delay before a new attempt: the first, and the longest
RETRY_FIRST = 0.5
RETRY_MOST = 5.0

# a gap this long between two looks at the clock means the machine slept
# (or the program was stopped): a connection down is tried again at once
SLEPT = 5.0

# the heartbeat: an empty acknowledgement (sync.pat takes it as nothing)
HEARTBEAT = "1:A"

# ---- descriptors (std.process's) --------------------------------------

def raw_str(b: list[uint8]) -> str:
    """Bytes as a text, as they are (a frame may be cut anywhere, even
    inside a character: the text is whole only frame by frame).

    b: the bytes.
    returns: the text.
    """
    var n = len(b)
    if n == 0:
        return ""
    var s = ""
    unsafe:
        var buf: ptr[uint8] = alloc(n)
        for k in range(n):
            buf[k] = b[k]
        s = __str_make(buf, n)
        buf.free()
    return s

def raw_bytes(s: str) -> list[uint8]:
    """A text's bytes, as they are.

    s: the text.
    returns: the bytes.
    """
    var out: list[uint8] = []
    for k in range(s.byte_len()):
        out.append(s.byte(k))
    return out

def fd_poll(fds: list[int], events: list[int], timeout_ms: int) -> list[int]:
    """Wait until some descriptors are ready.

    fds: the descriptors (a negative one is left out).
    events: what is awaited of each: POLL_IN, POLL_OUT.
    timeout_ms: the longest wait (0: none, -1: no limit).
    returns: for each, whether it is ready (1, an error or a hangup
        included; 0: not).
    """
    var rd: list[int] = []
    var wr: list[int] = []
    for k in range(len(fds)):
        if events[k] == POLL_OUT:
            wr.append(fds[k])
        else:
            rd.append(fds[k])
    var timeout = -1.0 if timeout_ms < 0 else float(timeout_ms) / 1000.0
    var out: list[int] = []
    match poll_fds(rd, wr, timeout):
        case Ok(ready):
            for k in range(len(fds)):
                var hit = (
                    fds[k] >= 0
                    and (fds[k] in ready[1] if events[k] == POLL_OUT else fds[k] in ready[0])
                )
                out.append(1 if hit else 0)
        case Err(_):
            for k in range(len(fds)):
                out.append(0)
    return out

def fd_read(fd: int, most: int) -> (int, str):
    """Read what a descriptor has.

    fd: the descriptor.
    most: the most bytes to read.
    returns: the count (0 at the end, -1 when nothing is there yet, -2
        on an error) and the bytes (`raw_str`).
    """
    match read_fd_bytes(fd, most):
        case Ok(got):
            match got:
                case Some(b):
                    return (len(b), raw_str(b))
                case None:
                    return (-1, "")
        case Err(_):
            return (-2, "")

def fd_write(fd: int, s: str, off: int) -> int:
    """Write the bytes of a text from an offset, as many as fit.

    fd: the descriptor.
    s: the text.
    off: the first byte to write.
    returns: how many were written (0: the descriptor is full), -1 when
        the other end is gone.
    """
    if s.byte_len() - off <= 0:
        return 0
    match write_fd(fd, s, off):
        case Ok(n):
            return n.unwrap_or(0)
        case Err(_):
            return -1

def fd_close(fd: int):
    """Close a descriptor (none when negative).

    fd: the descriptor.
    """
    if fd >= 0:
        close_fd(fd).unwrap_or(none)

def fd_nonblock(fd: int):
    """Make a descriptor non-blocking.

    fd: the descriptor.
    """
    set_blocking(fd, false).unwrap_or(none)

def make_pipe() -> (int, int):
    """A pipe (closed on exec).

    returns: its read end and its write end (-1, -1 when it cannot be
        made).
    """
    match pipe():
        case Ok(p):
            return p
        case Err(_):
            return (-1, -1)

def listen_unix(path: str) -> int:
    """Listen on a Unix socket (non-blocking).

    path: the socket's path (it must not exist).
    returns: the descriptor, or -1.
    """
    return listen_unix_fd(path).unwrap_or(-1)

def connect_unix(path: str) -> int:
    """Connect to a Unix socket.

    path: the socket's path.
    returns: the descriptor (blocking), or -1 (no server there).
    """
    return connect_unix_fd(path).unwrap_or(-1)

def accept_unix(fd: int) -> int:
    """Take a waiting connection of a listening socket.

    fd: the listening socket.
    returns: the connection (non-blocking), -1 when none waits.
    """
    match accept_fd(fd):
        case Ok(c):
            match c:
                case Some(cfd):
                    fd_nonblock(cfd)
                    return cfd
                case None:
                    return -1
        case Err(_):
            return -1

def exe_path() -> str:
    """This program's absolute path.

    returns: it ("" when unknown).
    """
    return std_exe_path().unwrap_or("")

def detach_session() -> bool:
    """Leave the session and process group this process was started in
    (a server outlives what started it: the hangup of its terminal no
    longer reaches it).

    returns: whether it left.
    """
    return setsid().is_ok()

def signal_pid(pid: int, sig: int) -> bool:
    """Send a signal to a process (0: only see whether it exists).

    pid: the process.
    sig: the signal's number (15 SIGTERM, 9 SIGKILL).
    returns: whether the process exists.
    """
    if pid <= 0:
        return false
    if sig == 0:
        return process_exists(pid)
    return signal_process(pid, sig).is_ok()

def my_pid() -> int:
    """This process's id.

    returns: it.
    """
    return getpid()

# ---- files read and written at an offset (the transfers) -------------

# file_open's ways: read, create a new file (0600), write an existing one
FILE_READ = 0
FILE_NEW = 1
FILE_WRITE = 2

def file_open(path: str, how: int) -> int:
    """Open a file for a transfer (closed on exec; writing never follows
    a link).

    path: the file.
    how: FILE_READ, FILE_NEW (an existing file is an error) or
        FILE_WRITE.
    returns: the descriptor, or -1.
    """
    var r = open_fd(path, "r")
    if how == FILE_NEW:
        r = open_fd(path, "x", 0o600, false)
    elif how == FILE_WRITE:
        r = open_fd(path, "r+", 0o600, false)
    return r.unwrap_or(-1)

def file_read_at(fd: int, off: int, most: int) -> (int, str):
    """Read a file's bytes at an offset.

    fd: the descriptor.
    off: the offset.
    most: the most bytes to read.
    returns: the count (0 at the end, -1 on an error) and the bytes
        (`raw_str`: any bytes, not UTF-8 checked).
    """
    match read_at(fd, off, max(1, most)):
        case Ok(b):
            return (len(b), raw_str(b))
        case Err(_):
            return (-1, "")

def file_write_at(fd: int, s: str, off: int) -> int:
    """Write all of a text's bytes at an offset in a file.

    fd: the descriptor.
    s: the bytes.
    off: the offset.
    returns: 0, or -1.
    """
    if s.byte_len() == 0:
        return 0
    return 0 if write_at(fd, raw_bytes(s), off).is_ok() else -1

def regular_size(path: str) -> int:
    """A regular file's size (a link followed).

    path: the file.
    returns: the size, -1 when the path is not a regular file.
    """
    if not is_file(path):
        return -1
    return file_size(path).unwrap_or(-1)

def random_token() -> str:
    """A random token (16 hex digits).

    returns: it.
    """
    var rb = random_bytes(8)
    var hex = "0123456789abcdef"
    var parts: list[str] = []
    for k in range(8):
        var v = int(rb[k])
        parts.append(hex.byte_slice(v >> 4, (v >> 4) + 1) + hex.byte_slice(v & 15, (v & 15) + 1))
    return "".join(parts)

def wall_clock() -> float:
    """The wall clock, in seconds (it goes on while the machine sleeps,
    where the monotonic clock may not).

    returns: seconds since 1970.
    """
    return float(time_ns()) / 1000000000.0

# ---- a connection's bytes ---------------------------------------------

class Wire:
    """One connection's bytes, both ways (non-blocking descriptors).

    rfd: the descriptor read (-1: none, or read by another task).
    wfd: the descriptor written (-1: none).
    inq: the bytes received that are not a whole frame yet.
    outq: the bytes to write.
    out_at: how many of `outq` are written.
    dead: whether the other end is gone (a read or a write failed).
    last_rx: when a frame last arrived.
    last_tx: when bytes were last queued.
    received: the bytes received in all.
    """
    rfd: int = -1
    wfd: int = -1
    inq: str = ""
    outq: str = ""
    out_at: int = 0
    dead: bool = false
    last_rx: float = 0.0
    last_tx: float = 0.0
    received: int = 0

    def feed(var self, bytes: str):
        """Take bytes received.

        bytes: them.
        """
        self.received += bytes.byte_len()
        self.inq = self.inq + bytes

    def read_now(var self) -> bool:
        """Read what `rfd` has, without waiting.

        returns: whether something came (the end of the stream makes the
            wire dead).
        """
        var any_ = false
        while self.rfd >= 0:
            var r = fd_read(self.rfd, 65536)
            if r[0] > 0:
                self.feed(r[1])
                any_ = true
                continue
            if r[0] == 0 or r[0] == -2:
                self.dead = true
            break
        return any_

    def take(var self, now: float) -> list[str]:
        """The whole frames received.

        now: the time (a frame's arrival makes the connection alive).
        returns: them, in order.
        """
        if self.inq == "":
            return []
        var sp = split_frames(self.inq)
        self.inq = sp[1]
        if len(sp[0]) > 0:
            self.last_rx = now
        return sp[0].clone()

    def send(var self, f: str, now: float):
        """Queue a frame.

        f: the frame.
        now: the time.
        """
        if self.out_at > 0 and self.out_at >= self.outq.byte_len():
            self.outq = ""
            self.out_at = 0
        self.outq = self.outq + f
        self.last_tx = now

    def pending(self) -> int:
        """The bytes queued and not written yet.

        returns: their count.
        """
        return self.outq.byte_len() - self.out_at

    def flush(var self) -> bool:
        """Write what the descriptor takes now.

        returns: false once the other end is gone.
        """
        if self.wfd < 0 or self.dead:
            return not self.dead
        while self.out_at < self.outq.byte_len():
            var n = fd_write(self.wfd, self.outq, self.out_at)
            if n < 0:
                self.dead = true
                return false
            if n == 0:
                break
            self.out_at += n
        if self.out_at >= self.outq.byte_len():
            self.outq = ""
            self.out_at = 0
        elif self.out_at > 1000000:
            # cut anywhere, even inside a character
            self.outq = raw_slice(self.outq, self.out_at, self.outq.byte_len())
            self.out_at = 0
        return true

    def close(var self):
        """Close both descriptors."""
        fd_close(self.rfd)
        if self.wfd != self.rfd:
            fd_close(self.wfd)
        self.rfd = -1
        self.wfd = -1

def hello_frame(token: str) -> str:
    """The client's hello.

    token: the client's token.
    returns: the frame.
    """
    var w = Writer()
    w.s(PROTO)
    w.s(token)
    return frame(K_HELLO, w.text())

def hello_reply(token: str, root: str, resumed: bool) -> str:
    """The server's answer to a hello.

    token: the server's token.
    root: the project's directory.
    resumed: whether the client's session went on.
    returns: the frame.
    """
    var w = Writer()
    w.s(token)
    w.s(root)
    w.b(resumed)
    return frame(K_HELLO, w.text())

def bye_frame(why: str) -> str:
    """The notice that a client is detached.

    why: what the client is told.
    returns: the frame.
    """
    var w = Writer()
    w.s(why)
    return frame(K_BYE, w.text())

# ---- the client's end ---------------------------------------------------

def __wake(fd: int):
    """Write a byte to a wake descriptor (a full pipe already wakes).

    fd: the descriptor (-1: none).
    """
    if fd >= 0:
        fd_write(fd, "\x01", 0)

def __read_loop(
    fd: int,
    efd: int,
    inbox: Arc[Mutex[list[str]]],
    errs: Arc[Mutex[list[str]]],
    eof: Atomic,
    stop: Atomic,
    wake: Atomic,
    note: int,
    owned: bool,
    done: Atomic,
):
    """A connection's reading task: what arrives goes to the inbox (and
    the loop is woken) until the end of the stream or `stop`; the
    descriptors are closed after when the task owns them, and `done` is
    set once it no longer uses them.

    fd: the stream read.
    efd: the child's stderr (-1: none): its last lines say why a
        connection failed.
    inbox: where the bytes go.
    errs: where the stderr's bytes go.
    eof: set at the end of the stream.
    stop: set by the port to end the task.
    wake: the editor's wake descriptor (-1: none).
    note: the port's own wake pipe (its blocking waits).
    owned: whether the task closes the descriptors (a command's are its
        Process's Files', closed by them).
    done: set when the task ends.
    """
    var e = efd
    while stop.load() == 0:
        var r = fd_poll([fd, e], [POLL_IN, POLL_IN], 200)
        if e >= 0 and r[1] != 0:
            if not __take_err(e, errs):
                if owned:
                    fd_close(e)
                e = -1
        if r[0] != 0:
            var got = fd_read(fd, 65536)
            if got[0] > 0:
                if true:
                    var g = inbox.lock()
                    g.append(got[1])
                __wake(wake.load())
                __wake(note)
            elif got[0] == 0 or got[0] == -2:
                # the command's last words come with its end
                while e >= 0 and fd_poll([e], [POLL_IN], 100)[0] != 0 and __take_err(e, errs):
                    pass
                eof.store(1)
                __wake(wake.load())
                __wake(note)
                break
    if owned:
        fd_close(fd)
        fd_close(e)
    done.store(1)

def __take_err(e: int, errs: Arc[Mutex[list[str]]]) -> bool:
    """Read a command's stderr into the last bytes kept.

    e: its stderr.
    errs: the bytes kept (the last 8 reads).
    returns: false at its end.
    """
    var got = fd_read(e, 4096)
    if got[0] > 0:
        var g = errs.lock()
        g.append(got[1])
        while len(g) > 8:
            g.pop(0)
        return true
    return got[0] == -1

class Child:
    """A command the port started.

    proc: its process (its Files own the pipes the port writes and its
        reading task reads: they stay open as long as it is kept).
    done: set when the reading task no longer uses the pipes (set from
        the start when no task reads them).
    """
    proc: Process
    done: Atomic

    def ended(var self) -> bool:
        """Whether the command can be let go: the reading task ended,
        and the process too (collected, without waiting).

        returns: whether both did.
        """
        if self.done.load() == 0:
            return false
        match self.proc.poll():
            case Some(_):
                return true
            case None:
                return false

class Port:
    """The client's end of a stream connection.

    argv: the command that reaches the server (its stdin and stdout carry
        the frames); [] for descriptors given (`adopt`), not dialed again.
    label: what it reaches, for the messages ("lab", "the server").
    token: this client's token, the same across reconnections.
    threaded: whether a task reads the stream (and wakes the loop); else
        each look reads it.
    batch: the options added to `argv` after the first connection, when
        the user is no longer there to answer ssh (its BatchMode).
    wire: the connection's bytes.
    pid: the command's process (0: none).
    child: the command (none for descriptors given).
    zombies: commands stopped and not let go yet (`Child.ended`).
    inbox: what the reading task received.
    errs: the command's stderr, as the reading task received it.
    eof: set by the reading task at the end of the stream.
    stop: tells the reading task to end.
    wake: the editor's wake descriptor (-1: none).
    note_r: the read end of the port's own wake pipe.
    note_w: its write end.
    phase: "down" (no connection), "dialing" (hello sent, no answer
        yet), "up", or "gone" (detached, or the server ended: no more
        attempts).
    server: the server's token, once known.
    root: the project's directory, as the server named it.
    resumed: set when a connection resumed the session (the endpoint
        then sends again what was not acknowledged).
    why: why the connection is down or gone.
    delay: the next attempt's delay.
    next_try: when the next attempt is made.
    attempts: the attempts since the connection went down.
    dialed_at: when the last attempt began.
    broken_at: when a write first failed on this connection (-1.0: none
        did).
    connected_at: when the connection last came up.
    down_at: when it last went down.
    connections: how many times it came up.
    last_look: when `tick` last looked (monotonic clock).
    last_wall: when, on the wall clock.
    """
    argv: list[str] = []
    label: str = "the server"
    token: str = ""
    threaded: bool = true
    batch: list[str] = []
    wire: Wire = Wire()
    pid: int = 0
    child: list[Child] = []
    zombies: list[Child] = []
    inbox: Arc[Mutex[list[str]]] = Arc(Mutex([]))
    errs: Arc[Mutex[list[str]]] = Arc(Mutex([]))
    eof: Atomic = Atomic(0)
    stop: Atomic = Atomic(0)
    wake: Atomic = Atomic(-1)
    note_r: int = -1
    note_w: int = -1
    phase: str = "down"
    server: str = ""
    root: str = ""
    resumed: bool = false
    why: str = ""
    delay: float = 0.0
    next_try: float = 0.0
    attempts: int = 0
    dialed_at: float = 0.0
    broken_at: float = -1.0
    connected_at: float = 0.0
    down_at: float = 0.0
    connections: int = 0
    last_look: float = 0.0
    last_wall: float = 0.0

    def set_wake(var self, fd: int):
        """Where to write when something arrives (the editor's loop waits
        on it).

        fd: the descriptor (-1: none).
        """
        self.wake.store(fd)

    def adopt(var self, rfd: int, wfd: int, efd: int, now: float):
        """Take a new connection's descriptors (the port's to close) and
        say hello.

        rfd: the stream read.
        wfd: the stream written.
        efd: a stderr to read (-1: none).
        now: the time.
        """
        self.pid = 0
        self.__attach(rfd, wfd, efd, Atomic(0), true, now)

    def __attach(var self, rfd: int, wfd: int, efd: int, done: Atomic, owned: bool, now: float):
        """Start a connection on descriptors and say hello.

        rfd: the stream read.
        wfd: the stream written.
        efd: the command's stderr (-1: none).
        done: set when the reading task ends.
        owned: whether the port closes the descriptors (else they are
            the command's Files', closed by them).
        now: the time.
        """
        fd_nonblock(wfd)
        self.wire = Wire()
        self.wire.wfd = wfd
        self.wire.last_rx = now
        self.dialed_at = now
        self.broken_at = -1.0
        self.phase = "dialing"
        if self.threaded:
            if self.note_r < 0:
                var p = make_pipe()
                fd_nonblock(p[0])
                fd_nonblock(p[1])
                self.note_r = p[0]
                self.note_w = p[1]
            self.inbox = Arc(Mutex([]))
            self.errs = Arc(Mutex([]))
            self.eof = Atomic(0)
            self.stop = Atomic(0)
            (spawn __read_loop(rfd, efd, self.inbox.clone(), self.errs.clone(), self.eof.clone(), self.stop.clone(), self.wake.clone(), self.note_w, owned, done.clone())).detach()
        else:
            fd_nonblock(rfd)
            self.wire.rfd = rfd
            done.store(1)
            if owned:
                fd_close(efd)
            elif len(self.child) > 0:
                self.child[0].proc.stderr.close()
        self.wire.send(hello_frame(self.token), now)
        self.wire.flush()

    def dial(var self, now: float):
        """Start the command that reaches the server, and say hello.

        now: the time.
        """
        self.attempts += 1
        var argv = self.argv.clone()
        if self.connections > 0 and len(self.batch) > 0:
            # no one to answer a password prompt now: ssh fails instead
            var a = [argv[0]]
            a.extend(self.batch.clone())
            a.extend(argv[1:len(argv)])
            argv = a
        match start_process(argv):
            case Err(_):
                self.__down(now, "cannot start " + argv[0])
            case Ok(p):
                var rfd = p.stdout.fileno()
                var wfd = p.stdin.fileno()
                var efd = p.stderr.fileno()
                var done = Atomic(0)
                self.pid = p.pid
                self.child.append(Child(move p, done.clone()))
                self.__attach(rfd, wfd, efd, done, false, now)

    def __stderr(self) -> str:
        """The last line the command wrote on its stderr.

        returns: it ("" for none).
        """
        var all_ = ""
        if true:
            var g = self.errs.lock()
            all_ = "".join(g.clone())
        var lines: list[str] = []
        for l in all_.split("\n"):
            if l.trim() != "":
                lines.append(l.trim())
        return lines[len(lines) - 1] if len(lines) > 0 else ""

    def __hang_up(var self):
        """End the connection: the reading task told to stop, the command
        stopped (collected later)."""
        self.stop.store(1)
        if len(self.child) > 0:
            # the pipes are the command's Files': its stdin closed now,
            # the rest once the reading task let go of them
            match self.child.pop():
                case Some(c):
                    c.proc.stdin.close()
                    if not self.threaded:
                        c.proc.stdout.close()
                    # SIGKILL: a command stopped (or stuck on a dead
                    # network) takes no other
                    c.proc.kill()
                    self.zombies.append(move c)
                case None:
                    pass
            self.wire.rfd = -1
            self.wire.wfd = -1
            self.pid = 0
        elif self.threaded:
            fd_close(self.wire.wfd)
            self.wire.wfd = -1
        else:
            self.wire.close()

    def __down(var self, now: float, why: str):
        """The connection is down: hang up, try again after the delay.

        now: the time.
        why: why it went down.
        """
        var err = self.__stderr()
        self.__hang_up()
        if self.phase == "up":
            self.down_at = now
            self.attempts = 0
        self.phase = "down"
        self.why = why if err == "" else why + ": " + err
        self.next_try = now + self.delay
        self.delay = RETRY_FIRST if self.delay <= 0.0 else min(RETRY_MOST, self.delay * 2.0)

    def __closed(var self, now: float):
        """The other end is gone. A write may fail before the reading
        task took what the other end said last (its goodbye, the
        command's stderr): the connection is down once that task reached
        the end and all it brought was looked at, or after `LAST_WORDS`.

        now: the time.
        """
        if self.threaded:
            if self.broken_at < 0.0:
                self.broken_at = now
            var read = self.eof.load() == 1
            if read:
                var g = self.inbox.lock()
                read = len(g) == 0
            if not read and now - self.broken_at < LAST_WORDS:
                return
        self.__down(now, "connection to " + self.label + " closed")

    def gone(var self, why: str):
        """End the connection for good (detached, or the server ended).

        why: what the user is told.
        """
        self.__hang_up()
        self.phase = "gone"
        self.why = why

    def cut(var self, now: float):
        """Drop the connection as a network failure would (the tests): it
        is tried again after the delay.

        now: the time.
        """
        self.__down(now, "connection cut")

    def __hello(var self, content: str, now: float):
        """The server's answer to the hello.

        content: its fields (`token root resumed`).
        now: the time.
        """
        var r = Reader(content)
        var tok = r.s()
        var root = r.s()
        var resumed = r.b()
        if self.server == "":
            self.server = tok
            self.root = root
        elif tok != self.server:
            self.gone("the session ended on " + self.label + " (its server was started again)")
            return
        elif not resumed:
            self.gone("detached: another client took the session on " + self.label)
            return
        else:
            self.resumed = true
        self.phase = "up"
        self.connected_at = now
        self.connections += 1
        self.delay = 0.0
        self.attempts = 0
        self.why = ""

    def tick(var self, now: float):
        """Look at the connection: what arrived, a silence, a closed
        stream, an attempt due, a heartbeat due.

        now: the time (seconds, monotonic).
        """
        var wall = wall_clock()
        if self.last_look > 0.0:
            var gap = max(now - self.last_look, wall - self.last_wall)
            if gap > SLEPT and self.phase == "down":
                # woken from sleep: try again at once
                self.next_try = now
                self.delay = 0.0
        self.last_look = now
        self.last_wall = wall
        if self.phase == "up" or self.phase == "dialing":
            if self.threaded:
                var chunks: list[str] = []
                if true:
                    var g = self.inbox.lock()
                    chunks = g.clone()
                    g.clear()
                for c in chunks:
                    self.wire.feed(c)
                if self.eof.load() == 1 and len(chunks) == 0:
                    self.wire.dead = true
            else:
                self.wire.read_now()
        for k in range(len(self.zombies) - 1, -1, -1):
            if self.zombies[k].ended():
                self.zombies.pop(k)
        if self.phase == "down" and len(self.argv) > 0 and now >= self.next_try:
            self.dial(now)

    def take(var self, now: float) -> list[str]:
        """The frames arrived for the session (the hello, the detach and
        the heartbeats are the port's).

        now: the time.
        returns: them, in order.
        """
        var out: list[str] = []
        if self.phase != "up" and self.phase != "dialing":
            return out
        if not self.threaded:
            self.wire.read_now()
        for f in self.wire.take(now):
            var kc = unframe(f)
            if kc[0] == K_HELLO:
                self.__hello(kc[1], now)
            elif kc[0] == K_BYE:
                self.gone(Reader(kc[1]).s())
                return out
            elif kc[0] == K_ACK and kc[1] == "":
                pass
            else:
                out.append(f)
        if self.phase == "up" or self.phase == "dialing":
            if self.wire.dead:
                self.__closed(now)
            elif self.phase == "up" and now - self.wire.last_rx > SILENCE:
                self.__down(now, f"no answer from {self.label} for {int(SILENCE)} s")
            elif self.phase == "dialing" and now - self.dialed_at > DIAL_WAIT:
                self.__down(now, f"no answer from {self.label}")
        return out

    def send(var self, frames: list[str], now: float):
        """Send frames (dropped while the connection is down: the endpoint
        sends again what was not acknowledged), and the heartbeat when
        due.

        frames: them.
        now: the time.
        """
        if self.phase != "up" and self.phase != "dialing":
            return
        for f in frames:
            self.wire.send(f, now)
        if self.phase == "up" and now - self.wire.last_tx >= BEAT:
            self.wire.send(HEARTBEAT, now)
        if not self.wire.flush():
            self.__closed(now)

    def take_resumed(var self) -> bool:
        """Whether a connection resumed the session since the last call.

        returns: whether one did.
        """
        var r = self.resumed
        self.resumed = false
        return r

    def idle(var self, ms: int):
        """Wait for something to arrive, at most a while (a request's
        answer awaited).

        ms: the longest wait.
        """
        var fd = self.note_r if self.threaded else self.wire.rfd
        if fd < 0 or (self.phase != "up" and self.phase != "dialing"):
            return
        var r = fd_poll([fd], [POLL_IN], ms)
        if self.threaded and r[0] != 0:
            # drain the port's wake pipe
            while fd_read(self.note_r, 256)[0] > 0:
                pass

    def status(self, now: float) -> str:
        """What the reconnecting bar says.

        now: the time.
        returns: it ("" while the connection is up).
        """
        match self.phase:
            case "up":
                return ""
            case "gone":
                return self.why
            case "dialing":
                return f"reconnecting to {self.label}: attempt {self.attempts}"
            case _:
                if len(self.argv) == 0:
                    return f"reconnecting to {self.label} ({self.why})"
                var wait = max(0.0, self.next_try - now)
                return f"reconnecting to {self.label} ({self.why}): attempt {self.attempts + 1} in {wait:.0f} s"

    def close(var self):
        """End the connection for good (the client leaves)."""
        if self.phase != "gone":
            self.gone("closed")
        # the reading tasks end within their poll's timeout: the pipes
        # are closed (with the port) only once they let go of them
        var t0 = perf_counter()
        for k in range(len(self.zombies)):
            while self.zombies[k].done.load() == 0 and perf_counter() - t0 < 2.0:
                fd_poll([], [], 5)
        for k in range(len(self.zombies) - 1, -1, -1):
            if self.zombies[k].ended():
                self.zombies.pop(k)

def new_port(argv: list[str], label: str) -> Port:
    """A port reaching its server through a command.

    argv: the command (its stdin and stdout carry the frames).
    label: what it reaches, for the messages.
    returns: the port (not dialed yet: the first `tick` does).
    """
    var p = Port()
    p.argv = argv.clone()
    p.label = label
    p.token = random_token()
    return p
