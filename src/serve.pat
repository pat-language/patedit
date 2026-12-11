"""patedit.serve: a project's server in a process of its own, and what a
connection runs on the server's machine.

- `patedit --serve <dir>` holds the project (files, terminals, agents,
  state) and listens on `~/.cache/patedit/run/<key>.sock`, `<key>` the
  first 16 hex digits of the SHA-256 of the project's canonical path (a
  socket's path is limited to about 100 bytes; the directory is the
  user's alone, 0700, as the socket reaches a shell). It runs until the
  session is quit; a client that detaches or disconnects never ends it.
  `<key>.dir` beside the socket names the project, `<key>.pid` the
  server, `<key>.log` keeps its errors.
- `patedit --attach <dir>` joins its stdin and stdout to that socket,
  starting the server first when none runs: `ssh host patedit --attach
  dir` is a client's connection.
- `patedit --list` prints the projects of this machine for `patedit
  host:` to choose from: those whose server runs, then those opened
  before, most recent first.

One client at a time: a new attach takes the session over, and the
previous client is told it was detached.
"""

from std.fs import exists, read_file, write_file, list_dir, remove, realpath, mtime, chmod
from std.process import env_var, run_process
from std.crypto import sha256_hex, encode_utf8
from std.time import perf_counter
from proto import Reader, unframe, K_HELLO, K_ACK
from stream import (
    Wire,
    fd_poll,
    fd_read,
    fd_write,
    fd_close,
    fd_nonblock,
    make_pipe,
    listen_unix,
    connect_unix,
    accept_unix,
    exe_path,
    ignore_sigpipe,
    detach_session,
    my_pid,
    bye_frame,
    POLL_IN,
    POLL_OUT,
    BEAT,
    SILENCE,
    HEARTBEAT,
)
from server import Server, new_server, serve_start, serve_wake, serve_stop, state_dir_of
from termproc import any_syncing
from files import mkdir_p, write_atomic

# a connection that has not said hello after this long is closed
HELLO_WAIT = 10.0

# the longest a Unix socket's path may be (macOS: 104 bytes with its NUL)
SOCKET_PATH_MAX = 103

def cache_dir() -> str:
    """patedit's cache: `$XDG_CACHE_HOME/patedit`, by default
    `~/.cache/patedit` (the deployed binaries, the servers' sockets).

    returns: the directory.
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    var xdg = env_var("XDG_CACHE_HOME").unwrap_or("")
    return (xdg if xdg != "" else home + "/.cache") + "/patedit"

def run_dir() -> str:
    """Where the servers' sockets are.

    returns: the directory.
    """
    return cache_dir() + "/run"

def project_key(root: str) -> str:
    """A project's key: the first 16 hex digits of its path's SHA-256.

    root: the project's canonical path.
    returns: the key.
    """
    return sha256_hex(encode_utf8(root)).byte_slice(0, 16)

def socket_path(root: str) -> str:
    """The socket of a project's server.

    root: the project's canonical path.
    returns: the socket's path.
    """
    return run_dir() + "/" + project_key(root) + ".sock"

def expand_home(dir: str) -> str:
    """A path with a leading `~` made the home directory.

    dir: the path.
    returns: it expanded.
    """
    var home = env_var("HOME").unwrap_or("")
    if dir == "~":
        return home
    if dir.starts_with("~/"):
        return home + dir.byte_slice(1, dir.byte_len())
    return dir

def server_runs(root: str) -> bool:
    """Whether a server of a project answers on its socket.

    root: the project's canonical path.
    returns: whether one does.
    """
    var fd = connect_unix(socket_path(root))
    if fd < 0:
        return false
    fd_close(fd)
    return true

def __sleep_ms(ms: int):
    """Wait a while (a poll on nothing).

    ms: milliseconds.
    """
    var none_: list[int] = []
    fd_poll(none_, none_, ms)

# ---- the server -----------------------------------------------------------

def __drain(fd: int):
    """Empty a wake pipe.

    fd: its read end (non-blocking).
    """
    while fd_read(fd, 4096)[0] > 0:
        pass

def __remove_files(key: str):
    """Remove a server's socket and the files beside it (its log kept
    when it holds something).

    key: the project's key.
    """
    for ext in [".sock", ".dir", ".pid"]:
        var p = run_dir() + "/" + key + ext
        if exists(p):
            remove(p)
    # the log, when the server said nothing
    var log = run_dir() + "/" + key + ".log"
    if exists(log) and read_file(log).unwrap_or("x") == "":
        remove(log)

def serve_main(dir: str) -> int:
    """Run a project's server until its session is quit
    (`patedit --serve`).

    dir: the project's directory.
    returns: the exit status (0: quit, or a server already runs).
    """
    ignore_sigpipe()
    detach_session()
    var root = realpath(expand_home(dir)).unwrap_or("")
    if root == "":
        eprint("patedit: no such directory: " + dir)
        return 2
    if not mkdir_p(run_dir()):
        eprint("patedit: cannot make " + run_dir())
        return 1
    # the socket gives a shell: the user's alone
    chmod(run_dir(), 0o700)
    var key = project_key(root)
    var sock = socket_path(root)
    if sock.byte_len() > SOCKET_PATH_MAX:
        eprint("patedit: the socket's path is too long: " + sock)
        return 1
    if server_runs(root):
        return 0
    if exists(sock):
        # a server that ended without removing its socket
        remove(sock)
    var lfd = listen_unix(sock)
    if lfd < 0:
        # another server started meanwhile
        if server_runs(root):
            return 0
        eprint("patedit: cannot listen on " + sock)
        return 1
    chmod(sock, 0o600)
    write_atomic(run_dir() + "/" + key + ".dir", root)
    write_atomic(run_dir() + "/" + key + ".pid", str(my_pid()))
    serve_start(root)
    var wake = make_pipe()
    fd_nonblock(wake[0])
    fd_nonblock(wake[1])
    serve_wake(wake[1])
    var srv = new_server(root)
    serve_loop(srv, lfd, wake[0])
    srv.close_terms()
    serve_stop()
    fd_close(lfd)
    __remove_files(key)
    return 0

def serve_loop(srv: var Server, lfd: int, wake_r: int):
    """Serve the clients that connect until the session is quit.

    srv: the server.
    lfd: the listening socket.
    wake_r: the wake pipe's read end (the terminals and the watcher
        write to it).
    """
    var cur = Wire()
    var has_cur = false
    var pend: list[Wire] = []
    var pend_at: list[float] = []
    while true:
        var fds = [lfd, wake_r]
        var evs = [POLL_IN, POLL_IN]
        if has_cur:
            fds.append(cur.rfd)
            evs.append(POLL_IN)
        for w in pend:
            fds.append(w.rfd)
            evs.append(POLL_IN)
        # a held synchronized update is applied within 150 ms; a client's
        # heartbeat goes every second
        var timeout = 50 if any_syncing() else 250
        fd_poll(fds, evs, timeout)
        var now = perf_counter()
        while len(pend) < 8:
            var c = accept_unix(lfd)
            if c < 0:
                break
            var w = Wire()
            w.rfd = c
            w.wfd = c
            w.last_rx = now
            pend.append(w)
            pend_at.append(now)
        __drain(wake_r)
        # a connection's hello: it becomes the client (the previous one
        # told it was detached)
        var k = 0
        while k < len(pend):
            pend[k].read_now()
            var fs = pend[k].take(now)
            if len(fs) > 0 and unframe(fs[0])[0] == K_HELLO:
                if has_cur:
                    cur.send(bye_frame("detached: another client attached"), now)
                    cur.flush()
                    cur.close()
                cur = pend.pop(k).unwrap()
                pend_at.pop(k)
                has_cur = true
                cur.send(srv.hello(unframe(fs[0])[1]), now)
                for f in fs[1:len(fs)]:
                    __from_client(srv, f)
                continue
            if pend[k].dead or now - pend_at[k] > HELLO_WAIT:
                pend[k].close()
                pend.pop(k)
                pend_at.pop(k)
                continue
            k += 1
        if has_cur:
            cur.read_now()
            for f in cur.take(now):
                __from_client(srv, f)
            if cur.dead or now - cur.last_rx > SILENCE:
                cur.close()
                has_cur = false
        # the world goes on with no client: what it would send is lost, as
        # on a dropped connection, and sent again to a client that resumes
        var out = srv.step(now)
        if has_cur:
            for f in out:
                cur.send(f, now)
            if now - cur.last_tx >= BEAT:
                cur.send(HEARTBEAT, now)
            if not cur.flush():
                cur.close()
                has_cur = false
        if srv.quit_asked:
            # the quit's answer reaches the client before the end
            var waited = 0
            while has_cur and cur.pending() > 0 and waited < 2000:
                fd_poll([cur.wfd], [POLL_OUT], 50)
                if not cur.flush():
                    break
                waited += 50
            if has_cur:
                cur.close()
            for j in range(len(pend)):
                pend[j].close()
            return

def __from_client(srv: var Server, f: str):
    """A frame from the client: the session's (a heartbeat is nothing, a
    second hello is ignored).

    srv: the server.
    f: the frame.
    """
    var kc = unframe(f)
    if kc[0] == K_HELLO or (kc[0] == K_ACK and kc[1] == ""):
        return
    srv.receive(f)

# ---- the attach -------------------------------------------------------------

def start_server(root: str) -> bool:
    """Start a project's server, detached, and wait until it answers.

    root: the project's canonical path.
    returns: whether it answers (within 10 s).
    """
    var exe = exe_path()
    if exe == "":
        return false
    mkdir_p(run_dir())
    var log = run_dir() + "/" + project_key(root) + ".log"
    run_process(
        ["/bin/sh", "-c", "exec \"$0\" --serve \"$1\" </dev/null >>\"$2\" 2>&1 &", exe, root, log],
    )
    var waited = 0
    while waited < 10000:
        if server_runs(root):
            return true
        __sleep_ms(20)
        waited += 20
    return false

def __write_all(fd: int, s: str) -> bool:
    """Write all of a text to a blocking descriptor.

    fd: the descriptor.
    s: the text.
    returns: false when the other end is gone.
    """
    var at = 0
    while at < s.byte_len():
        var n = fd_write(fd, s, at)
        if n < 0:
            return false
        if n == 0:
            fd_poll([fd], [POLL_OUT], 1000)
        at += n
    return true

def attach_main(dir: str) -> int:
    """Join stdin and stdout to a project's server, starting it when none
    runs (`patedit --attach`), until either side ends.

    dir: the project's directory (`~` is the home directory).
    returns: the exit status (2: no such directory, 1: no server).
    """
    ignore_sigpipe()
    var root = realpath(expand_home(dir)).unwrap_or("")
    if root == "":
        eprint("patedit: no such directory: " + dir)
        return 2
    var sock = socket_path(root)
    var fd = connect_unix(sock)
    if fd < 0:
        if not start_server(root):
            eprint("patedit: the server of " + root + " did not start (" + run_dir() + ")")
            return 1
        fd = connect_unix(sock)
        if fd < 0:
            eprint("patedit: cannot reach the server of " + root)
            return 1
    while true:
        var r = fd_poll([0, fd], [POLL_IN, POLL_IN], -1)
        if r[0] != 0:
            var got = fd_read(0, 65536)
            if got[0] == 0 or got[0] == -2:
                break
            if got[0] > 0 and not __write_all(fd, got[1]):
                break
        if r[1] != 0:
            var got = fd_read(fd, 65536)
            if got[0] == 0 or got[0] == -2:
                break
            if got[0] > 0 and not __write_all(1, got[1]):
                break
    fd_close(fd)
    return 0

# ---- the project list ---------------------------------------------------------

@clone
class Project:
    """A project of this machine, for `patedit host:`.

    root: its directory.
    running: whether its server runs.
    at: when it was last opened (its state file's time, seconds since
        1970; 0 for none).
    """
    root: str
    running: bool
    at: float

def list_projects() -> list[Project]:
    """The projects of this machine: those whose server runs, then those
    opened before (their state kept), most recent first; a project whose
    directory is gone is left out.

    returns: them.
    """
    var running: list[Project] = []
    var seen: set[str] = set()
    for f in sorted(list_dir(run_dir()).unwrap_or([])):
        if not f.ends_with(".dir"):
            continue
        var root = read_file(run_dir() + "/" + f).unwrap_or("").trim()
        if root != "" and not seen.contains(root) and server_runs(root):
            seen.add(root)
            running.append(
                Project(root, true, mtime(state_dir_of(root) + "/state.json").unwrap_or(0.0)),
            )
    var past: list[(float, str)] = []
    var probe = state_dir_of("/")
    var base = probe.byte_slice(0, probe.byte_len() - 1)
    for name in list_dir(base).unwrap_or([]):
        var root = name.replace("%", "/")
        var st = base + name + "/state.json"
        if root.starts_with("/") and not seen.contains(root) and exists(st) and exists(root):
            past.append((-mtime(st).unwrap_or(0.0), root))
    var out = running.clone()
    for p in sorted(past):
        out.append(Project(p[1], false, -p[0]))
    return out

def list_main() -> int:
    """Print this machine's projects, one a line: `running <tab> dir` or
    `past <tab> seconds since 1970 <tab> dir` (`patedit --list`).

    returns: 0.
    """
    for p in list_projects():
        if p.running:
            print("running\t" + p.root)
        else:
            print(f"past\t{int(p.at)}\t" + p.root)
    return 0
