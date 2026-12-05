"""patedit.opener: opening a remote file on the user's machine.

`patedit --open-server` listens on a Unix socket on the user's machine;
`RemoteForward` in their ssh configuration carries it to the server,
where patedit sends the files (and web addresses) to open. One request
per connection:

    patedit-open 1\\n
    file\\n<name>\\n<size>\\n<size bytes>     or     url\\n<address>\\n

answered by `ok\\n` or `error: <why>\\n`.
"""

from std.fs import read_bytes, write_bytes, makedirs, remove, exists, list_dir, mtime, chmod, file_size
from std.net import listen_unix, connect_unix
from std.process import env_var, run_process
from std.time import time_ns
from std.crypto import decode_utf8

# the largest file sent (2 GiB)
OPEN_MAX = 2147483648

def safe_name(name: str) -> str:
    """A file name kept to its last component, without a leading dot or
    control characters.

    name: the name sent.
    returns: the name to write, "file" when nothing is left.
    """
    var parts = name.split("/")
    var base = parts[len(parts) - 1]
    while base.starts_with("."):
        base = base[1:]
    var out = ""
    for c in base:
        if int(c) >= 32 and int(c) != 127:
            out += str(c)
    return out if out != "" else "file"

def opener() -> str:
    """The system's opener.

    returns: `$PATEDIT_OPENER`, else `open` (macOS) or `xdg-open`.
    """
    var o = env_var("PATEDIT_OPENER").unwrap_or("")
    if o != "":
        return o
    return "open" if exists("/usr/bin/open") else "xdg-open"

def __newline(buf: list[uint8], start: int) -> int:
    """The position of the first newline at or after `start`.

    buf: the bytes.
    start: where to look from.
    returns: it, or -1.
    """
    for i in range(start, len(buf)):
        if buf[i] == uint8(10):
            return i
    return -1

def __copies_dir() -> str:
    """Where the files received are written, the copies of earlier days
    removed.

    returns: `$TMPDIR/patedit-open` (`/tmp` without TMPDIR).
    """
    var tmp = env_var("TMPDIR").unwrap_or("")
    if tmp == "":
        tmp = "/tmp"
    while tmp.ends_with("/") and len(tmp) > 1:
        tmp = tmp[0:len(tmp) - 1]
    var base = tmp + "/patedit-open"
    var now = float(time_ns()) / 1e9
    match list_dir(base):
        case Ok(names):
            for n in names:
                if now - mtime(base + "/" + n).unwrap_or(now) > 86400.0:
                    match run_process(["rm", "-rf", base + "/" + n]):
                        case Ok(p):
                            pass
                        case Err(e):
                            pass
        case Err(e):
            pass
    return base

async def __request(c: Conn) -> str throws IoError, ValueError:
    """Read one request: the file written under the copies' directory,
    then the file or the address opened.

    c: the connection.
    returns: what was opened.
    throws IoError: the connection failed.
    throws ValueError: a request refused (the reason).
    """
    var buf: list[uint8] = []
    var pos = 0
    var lines: list[str] = []
    while true:
        var nl = __newline(buf, pos)
        if nl < 0:
            var more = await c.read_bytes(65536)
            if len(more) == 0:
                raise ValueError("request cut short")
            buf.extend(move more)
            continue
        lines.append(decode_utf8(buf[pos:nl]))
        pos = nl + 1
        if len(lines) == 1 and lines[0] != "patedit-open 1":
            raise ValueError("not a patedit-open request")
        if len(lines) == 3 and lines[1] != "file":
            break
        if len(lines) == 4:
            break
    var kind = lines[1]
    var what = lines[2]
    var target = ""
    if kind == "url":
        if not (what.starts_with("http://") or what.starts_with("https://") or what.starts_with("mailto:")):
            raise ValueError("only http, https and mailto addresses open")
        target = what
    elif kind == "file":
        var size = lines[3].parse_int().unwrap_or(-1)
        if size < 0:
            raise ValueError("bad size")
        if size > OPEN_MAX:
            raise ValueError(f"{size} bytes: larger than the 2 GiB limit")
        var data = buf[pos:len(buf)]
        while len(data) < size:
            var more = await c.read_bytes(min(1048576, size - len(data)))
            if len(more) == 0:
                break
            data.extend(move more)
        if len(data) != size:
            raise ValueError(f"received {len(data)} of {size} bytes")
        var dir = __copies_dir() + "/" + str(time_ns())
        if makedirs(dir).is_err():
            raise ValueError(f"cannot create {dir}")
        target = dir + "/" + safe_name(what)
        if write_bytes(target, data).is_err():
            raise ValueError(f"cannot write {target}")
    else:
        raise ValueError(f"unknown kind {kind}")
    var o = opener()
    match run_process([o, target]):
        case Ok(p):
            if p.status != 0:
                raise ValueError(f"{o} {target}: exit status: {p.status}")
        case Err(e):
            raise ValueError(f"{o}: {e.message()}")
    return target

async def __serve(l: Listener, limit: int) -> int throws IoError:
    """Answer the connections one after the other.

    l: the listening socket.
    limit: stop after this many (0: never).
    returns: how many were answered.
    throws IoError: accept failed.
    """
    var n = 0
    while limit == 0 or n < limit:
        var c = await l.accept()
        n += 1
        var reply = ""
        try:
            var t = await __request(c)
            eprint(f"opened {t}")
            reply = "ok\n"
        except ValueError as e:
            eprint(f"refused: {e.message()}")
            reply = f"error: {e.message()}\n"
        except IoError as e:
            eprint(f"refused: {e.message()}")
            reply = f"error: {e.message()}\n"
        try:
            await c.write(reply)
        except IoError:
            pass
        c.close()
    return n

def __serve_blocking(l: Listener, limit: int) -> int:
    """`__serve` on an event loop of its own.

    l: the listening socket.
    limit: stop after this many (0: never).
    returns: how many were answered, -1 when accept failed.
    """
    try:
        return block_on(__serve(l, limit))
    except IoError:
        return -1

def open_serve(sock: str, limit: int = 0) -> str:
    """Listen on a Unix socket and open what comes. A socket file left by a
    server that is gone is replaced; one a server answers on is an error.

    sock: the socket's path.
    limit: 0 serves here until killed; n > 0 serves n connections on a
        task of the pool and returns once listening (the tests).
    returns: "" (served, or listening), else why it cannot.
    """
    try:
        var probe = block_on(connect_unix(sock))
        probe.close()
        return f"a server already listens on {sock}"
    except IoError:
        pass
    if exists(sock):
        remove(sock).unwrap_or(none)
    match listen_unix(sock):
        case Ok(l):
            chmod(sock, 0o600).unwrap_or(none)
            if limit > 0:
                (spawn __serve_blocking(l, limit)).detach()
                return ""
            eprint(f"patedit: opening what comes on {sock}")
            __serve_blocking(l, 0)
            return ""
        case Err(e):
            return "cannot " + e.message()

async def __send(sock: str, kind: str, what: str, name: str) -> str throws IoError, ValueError:
    """One request and its answer.

    sock: the server's socket.
    kind: "file" or "url".
    what: the file's path or the address.
    name: the file's name shown there.
    returns: the server's answer.
    throws IoError: the socket or the file failed.
    throws ValueError: the file is too large.
    """
    var c = await connect_unix(sock)
    if kind == "file":
        var data = read_bytes(what)?
        if len(data) > OPEN_MAX:
            raise ValueError(f"{len(data)} bytes: larger than the 2 GiB limit")
        await c.write(f"patedit-open 1\nfile\n{safe_name(name)}\n{len(data)}\n")
        await c.write_bytes(data)
    else:
        await c.write("patedit-open 1\nurl\n" + what.replace("\n", "") + "\n")
    var reply = ""
    while true:
        var part = await c.read(4096)
        if part == "":
            break
        reply += part
    c.close()
    return reply

def open_send(sock: str, kind: str, what: str, name: str) -> str:
    """Send a file (kind "file": its path, shown under `name`) or an
    address (kind "url") to the server on a socket.

    sock: the server's socket.
    kind: "file" or "url".
    what: the file's path or the address.
    name: the file's name shown there.
    returns: "" once it is opened, else why not.
    """
    try:
        var r = block_on(__send(sock, kind, what, name)).trim_end()
        if r == "ok":
            return ""
        if r.starts_with("error: "):
            return r[7:]
        return r if r != "" else "no answer"
    except IoError as e:
        return e.message()
    except ValueError as e:
        return e.message()
