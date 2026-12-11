"""patedit.remote: `patedit host:dir` on the client's side: the target
on the command line, the server binary deployed on the host, the command
a connection runs, and the host's project list to choose from.

Deployment. At each connection the client runs `ssh host 'uname -sm;
...'`: the host's system, and the SHA-256 of the binary in
`~/.cache/patedit/<version>/` (written beside it once it was checked).
When the binary is missing, or is not the one the client carries (a
development build of the same version), the client copies it through
ssh, the host checks its SHA-256 against the client's, and the binary
is made executable. Nothing needs root, and nothing is written outside
`~/.cache/patedit/`.

The client carries the server binaries of its own version, beside it:
`servers/patedit-<system>` (x86_64-linux, aarch64-linux, arm64-darwin)
with `servers/SHA256SUMS`, as tools/release.sh packs them; a client
whose own system is the host's sends itself. `--server-binary PATH` (or
`$PATEDIT_SERVER_BINARY`) names another one, for development: its
SHA-256 is computed.
"""

from std.fs import exists, read_file, read_bytes, realpath
from std.process import run_process, env_var
from std.crypto import sha256_hex
from proto import VERSION
from std.time import time_ns
from patty.term import Terminal
from patty.style import Style, BOLD, REVERSE, DIM
from stream import exe_path

# ssh's options for every connection: no escape character (the stream is
# binary), no pseudo-terminal, a bounded wait to connect
SSH_OPTS = ["-T", "-e", "none", "-o", "ConnectTimeout=10"]

# ... and once the editor draws (no one can answer a prompt then)
SSH_BATCH = ["-o", "BatchMode=yes"]

def parse_target(arg: str) -> Option[(str, str)]:
    """A remote target on the command line: `host:dir` or `host:`.

    arg: the argument.
    returns: the host and the directory ("" for the project list), None
        for a local path (one starting with `/`, `.` or `~`, or with a
        `/` before its first colon).
    """
    if arg.starts_with("/") or arg.starts_with(".") or arg.starts_with("~"):
        return None
    var c = arg.find(":")
    if c < 1:
        return None
    var host = arg.byte_slice(0, c)
    if host.contains("/"):
        return None
    return Some((host, arg.byte_slice(c + 1, arg.byte_len())))

def shell_quote(s: str) -> str:
    """A word quoted for a POSIX shell.

    s: the word.
    returns: it in single quotes.
    """
    return "'" + s.replace("'", "'\\''") + "'"

def system_name(uname: str) -> str:
    """The binary's name part for a system as `uname -sm` says it.

    uname: e.g. "Linux x86_64", "Darwin arm64".
    returns: "x86_64-linux", "aarch64-linux", "arm64-darwin" ("" for a
        system patedit has no server for).
    """
    match uname.trim():
        case "Linux x86_64":
            return "x86_64-linux"
        case "Linux aarch64":
            return "aarch64-linux"
        case "Linux arm64":
            return "aarch64-linux"
        case "Darwin arm64":
            return "arm64-darwin"
        case _:
            return ""

def remote_dir() -> str:
    """Where a host keeps the server binary of this version (its shell
    expands the `~`).

    returns: the directory.
    """
    return "~/.cache/patedit/" + VERSION

def __file_sha(path: str) -> str:
    """A file's SHA-256.

    path: the file.
    returns: its hex digest ("" when it cannot be read).
    """
    match read_bytes(path):
        case Ok(b):
            return sha256_hex(b)
        case Err(_):
            return ""

@clone
class ServerBinary:
    """The server binary for a host.

    path: its file on this machine.
    sha: its SHA-256.
    """
    path: str
    sha: str

def find_server_binary(system: str, override: str) -> Result[ServerBinary, str]:
    """The server binary for a system: the one named (`--server-binary`,
    `$PATEDIT_SERVER_BINARY`), the one carried beside the client
    (`servers/patedit-<system>`, its SHA-256 from `servers/SHA256SUMS`),
    or the client itself when it is of that system.

    system: the binary's name part (`system_name`).
    override: the binary named ("" for none).
    returns: the binary, or why there is none.
    """
    if override != "":
        var p = realpath(override).unwrap_or("")
        if p == "":
            return Err("no such server binary: " + override)
        return Ok(ServerBinary(p, __file_sha(p)))
    var exe = exe_path()
    var dir = "/".join(exe.split("/")[0:len(exe.split("/")) - 1])
    var name = "patedit-" + system
    var carried = dir + "/servers/" + name
    if exists(carried):
        var sha = ""
        for line in read_file(dir + "/servers/SHA256SUMS").unwrap_or("").split("\n"):
            var parts = line.split(" ")
            if len(parts) >= 2 and parts[len(parts) - 1] == name:
                sha = parts[0]
        return Ok(ServerBinary(carried, sha if sha != "" else __file_sha(carried)))
    match run_process(["uname", "-sm"]):
        case Ok(o):
            if system_name(o.out) == system and exe != "":
                return Ok(ServerBinary(exe, __file_sha(exe)))
        case Err(_):
            pass
    return Err(
        f"this client carries no server for {system} (servers/{name} beside it, or --server-binary)",
    )

@clone
class Probe:
    """What the host said of itself.

    system: its system (`system_name`; "" when unknown).
    sha: the SHA-256 of its deployed binary ("" for none).
    """
    system: str
    sha: str

def probe(host: str) -> Result[Probe, str]:
    """Ask a host its system and the deployed binary's SHA-256 (one ssh).

    host: the ssh host.
    returns: the answer, or ssh's error.
    """
    var d = remote_dir()
    var cmd = (
        "uname -sm; test -x "
        + d
        + "/patedit && cat "
        + d
        + "/patedit.sha256 2>/dev/null; true"
    )
    var argv = ["ssh"]
    argv.extend(SSH_OPTS.clone())
    argv.extend([host, cmd])
    match run_process(argv):
        case Ok(o):
            if o.status != 0:
                var e = o.err.trim()
                return Err("ssh " + host + ": " + (e if e != "" else f"exit status {o.status}"))
            var lines = o.out.split("\n")
            var sys = system_name(lines[0]) if len(lines) > 0 else ""
            if sys == "":
                return Err(
                    host + " runs " + (lines[0].trim() if len(lines) > 0 else "?") + ": patedit has no server for it",
                )
            var sha = lines[1].trim() if len(lines) > 1 else ""
            return Ok(Probe(sys, sha))
        case Err(e):
            return Err("ssh: " + e.message())

def upload(host: str, bin: ServerBinary) -> Result[none, str]:
    """Copy a server binary to a host through ssh: it is checked there
    against its SHA-256, made executable, and put in place (its SHA-256
    written beside it).

    host: the ssh host.
    bin: the binary.
    returns: Ok, or what failed.
    """
    var d = remote_dir()
    var script = (
        "set -e; d="
        + d
        + "; mkdir -p \"$d\"; cat > \"$d/patedit.new\"; "
        + "s=$( (sha256sum \"$d/patedit.new\" 2>/dev/null || shasum -a 256 \"$d/patedit.new\") | cut -d' ' -f1); "
        + "if [ \"$s\" = "
        + bin.sha
        + " ]; then chmod 755 \"$d/patedit.new\"; "
        + "mv \"$d/patedit.new\" \"$d/patedit\"; echo \"$s\" > \"$d/patedit.sha256\"; echo ok; "
        + "else rm -f \"$d/patedit.new\"; echo \"checksum $s\"; fi"
    )
    var argv = ["/bin/sh", "-c", "exec ssh \"$@\" < \"$0\"", bin.path]
    argv.extend(SSH_OPTS.clone())
    argv.extend([host, script])
    match run_process(argv):
        case Ok(o):
            var out = o.out.trim()
            if o.status == 0 and out == "ok":
                return Ok(none)
            if out.starts_with("checksum"):
                return Err("the copy on " + host + " has " + out + ", not " + bin.sha)
            return Err(
                "copy to " + host + " failed: " + (o.err.trim() if o.err.trim() != "" else out),
            )
        case Err(e):
            return Err("ssh: " + e.message())

def deploy(host: str, override: str) -> Result[str, str]:
    """Make sure a host has this version's server binary: probe it, copy
    the binary when it is missing or another (`upload`).

    host: the ssh host.
    override: the binary named for development ("" for the carried one).
    returns: the binary's path on the host (its shell expands it), or
        what failed.
    """
    match probe(host):
        case Err(e):
            return Err(e)
        case Ok(p):
            match find_server_binary(p.system, override):
                case Err(e):
                    return Err(e)
                case Ok(bin):
                    if p.sha != bin.sha:
                        eprint("patedit: copying the server (" + p.system + ") to " + host + " ...")
                        match upload(host, bin):
                            case Err(e):
                                return Err(e)
                            case Ok(_):
                                pass
                    return Ok(remote_dir() + "/patedit")

def attach_argv(host: str, bin: str, dir: str) -> list[str]:
    """The command a connection runs: ssh to the host, the server binary's
    `--attach` there.

    host: the ssh host.
    bin: the binary's path on the host.
    dir: the project's directory there.
    returns: the command.
    """
    var argv = ["ssh"]
    argv.extend(SSH_OPTS.clone())
    argv.extend([host, bin + " --attach " + shell_quote(dir)])
    return argv

# ---- the project list -----------------------------------------------------

@clone
class RemoteProject:
    """A project of a host.

    root: its directory there.
    running: whether its server runs.
    at: when it was last opened (seconds since 1970; 0 unknown).
    """
    root: str
    running: bool
    at: int

def parse_projects(text: str) -> list[RemoteProject]:
    """The projects `patedit --list` printed.

    text: its output.
    returns: them, in its order.
    """
    var out: list[RemoteProject] = []
    for line in text.split("\n"):
        var p = line.split("\t")
        if len(p) == 2 and p[0] == "running":
            out.append(RemoteProject(p[1], true, 0))
        elif len(p) == 3 and p[0] == "past":
            out.append(RemoteProject(p[2], false, p[1].parse_int().unwrap_or(0)))
    return out

def narrow(projects: list[RemoteProject], query: str) -> list[RemoteProject]:
    """The projects a query keeps: those whose path holds each of its
    words (case ignored), in their order.

    projects: the projects.
    query: what was typed.
    returns: them.
    """
    var words: list[str] = []
    for w in query.lower().split(" "):
        if w != "":
            words.append(w)
    var out: list[RemoteProject] = []
    for p in projects:
        var low = p.root.lower()
        var all_ = true
        for w in words:
            if not low.contains(w):
                all_ = false
        if all_:
            out.append(p.clone())
    return out

def host_projects(host: str, bin: str) -> Result[list[RemoteProject], str]:
    """A host's projects (its `patedit --list`).

    host: the ssh host.
    bin: the server binary's path there.
    returns: them, or what failed.
    """
    var argv = ["ssh"]
    argv.extend(SSH_OPTS.clone())
    argv.extend([host, bin + " --list"])
    match run_process(argv):
        case Ok(o):
            if o.status != 0:
                return Err("ssh " + host + ": " + o.err.trim())
            return Ok(parse_projects(o.out))
        case Err(e):
            return Err("ssh: " + e.message())

def __age(at: int, now: int) -> str:
    """How long ago a time was, shortly.

    at: the time (seconds since 1970; 0 unknown).
    now: now.
    returns: e.g. "3 min", "2 h", "5 d" ("" unknown).
    """
    if at <= 0:
        return ""
    var d = max(0, now - at)
    if d < 3600:
        return f"{d / 60} min"
    if d < 86400:
        return f"{d / 3600} h"
    return f"{d / 86400} d"

def pick_project(t: var Terminal, host: str, projects: list[RemoteProject]) -> str:
    """Let the user choose one of a host's projects: typing narrows the
    list, Up and Down move, Enter opens, Esc leaves.

    t: the terminal drawn on.
    host: the host (the title).
    projects: its projects, in order.
    returns: the directory chosen ("" for none).
    """
    var query = ""
    var sel = 0
    var now = time_ns() / 1000000000
    while t.frame():
        var shown = narrow(projects, query)
        for e in t.take_events("key"):
            if e.action == "release":
                continue
            var spec = e.spec()
            if spec == "esc" or spec == "ctrl+c" or spec == "alt+q":
                return ""
            if spec == "enter":
                if sel < len(shown):
                    return shown[sel].root
            elif spec == "up":
                sel = max(0, sel - 1)
            elif spec == "down":
                sel = min(max(0, len(shown) - 1), sel + 1)
            elif spec == "backspace":
                if query != "":
                    var cs: list[str] = []
                    for ch in query:
                        cs.append(str(ch))
                    cs.pop(len(cs) - 1)
                    query = "".join(cs)
                    sel = 0
            elif e.text != "" and (e.mods & 6) == 0:
                query = query + e.text
                sel = 0
        for e in t.take_events("paste"):
            query = query + e.text.replace("\n", " ")
            sel = 0
        shown = narrow(projects, query)
        sel = min(sel, max(0, len(shown) - 1))
        var sz = t.size()
        t.put(
            0,
            0,
            f"patedit {host}: a project to open (type to narrow, Enter opens, Esc leaves)",
            Style(attrs = BOLD),
        )
        t.put(0, 1, "> " + query)
        if len(shown) == 0:
            t.put(
                2,
                3,
                "no project" + (" matches" if query != "" else " on " + host + " yet: patedit " + host + ":DIR opens one"),
                Style(attrs = DIM),
            )
        for k in range(min(len(shown), max(0, sz[1] - 3))):
            var p = shown[k]
            var mark = "running " if p.running else "        "
            var age = __age(p.at, now)
            var line = mark + p.root + ("  " + age if age != "" else "")
            t.put(0, 3 + k, line, Style(attrs = REVERSE) if k == sel else Style())
    return ""
