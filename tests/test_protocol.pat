"""The client and the server joined by the protocol: the frames' encoding,
the numbered streams and states over a link that loses, delays,
reorders and repeats frames, a whole session replayed through such a
link to the state a perfect link reaches, and the client's modules
reaching the server only through the connection."""

from std.fs import read_file, write_file, exists, list_dir
from patty.term import headless, Terminal
from patedit.app import App, Options, new_app_on
from patedit.proto import Writer, Reader, frame, unframe, split_frames
from patedit.sync import Endpoint, RTO
from patedit.transport import Loss, Link, test_link, local_link
from patedit.watcher import watch_start, watch_scan
from util import scratch, sandbox, frames, sleep_ms

def test_fields_and_frames():
    """Fields hold any text (colons, digits, line breaks, nothing); frames
    carry their length, and a stream splits back into them."""
    var w = Writer()
    w.s("a:b")
    w.s("")
    w.i(-42)
    w.b(true)
    var sub = Writer()
    sub.s("x\ny")
    w.w(sub)
    w.s("é日")
    var r = Reader(w.text())
    assert r.s() == "a:b"
    assert r.s() == ""
    assert r.i() == -42
    assert r.b()
    var s2 = r.r()
    assert s2.s() == "x\ny"
    assert r.s() == "é日"
    assert not r.more()
    assert r.s() == ""
    var f1 = frame("R", w.text())
    var f2 = frame("A", "1:7")
    var kc = unframe(f1)
    assert kc[0] == "R" and kc[1] == w.text()
    var sp = split_frames(f1 + f2 + f1.byte_slice(0, 5))
    assert len(sp[0]) == 2 and sp[0][0] == f1 and sp[0][1] == f2
    assert sp[1] == f1.byte_slice(0, 5)

def __shuffle(fs: list[str], k: int) -> list[str]:
    """Frames reordered: each pair swapped, the k-th dropped, the first
    repeated at the end.

    fs: the frames.
    k: the one dropped.
    returns: them.
    """
    var out: list[str] = []
    var i = 0
    while i + 1 < len(fs):
        if i + 1 != k:
            out.append(fs[i + 1])
        if i != k:
            out.append(fs[i])
        i += 2
    if i < len(fs) and i != k:
        out.append(fs[i])
    if len(fs) > 0:
        out.append(fs[0])
    return out

def test_streams_and_states_survive_loss():
    """Messages of the numbered stream arrive once and in order through
    reordering, a loss (resent after the timeout) and a repeat; a state
    reaches the other end as its last value, its differences based on
    what was acknowledged."""
    var srv = Endpoint()
    var cli = Endpoint()
    var got: list[str] = []
    for k in range(6):
        var w = Writer()
        w.i(k)
        srv.push("N", w)
    srv.put("st", "a", "1")
    srv.put("st", "b", "2")
    var now = 0.0
    var fs = __shuffle(srv.frames(now, RTO), 3)
    for f in fs:
        for m in cli.receive(f):
            got.append(Reader(m[1]).s())
    # one lost: the rest held until it comes again
    for f in cli.frames(now, RTO):
        srv.receive(f)
    now += RTO
    srv.put("st", "a", "3")
    srv.unput("st", "b")
    for f in srv.frames(now, RTO):
        for m in cli.receive(f):
            got.append(Reader(m[1]).s())
    for f in cli.frames(now, RTO):
        srv.receive(f)
    assert got == ["0", "1", "2", "3", "4", "5"], str(got)
    assert cli.copy_get("st", "a") == "3"
    assert cli.copy_get("st", "b") == ""
    assert len(srv.out.pending) == 0
    # a difference lost: the next one overtakes it
    srv.put("st", "c", "4")
    srv.frames(now, RTO)
    srv.put("st", "d", "5")
    for f in srv.frames(now, RTO):
        cli.receive(f)
    assert cli.copy_get("st", "c") == "4" and cli.copy_get("st", "d") == "5"

def __editor_on(root: str, link: own Link) -> App:
    """An editor over a project through a link, as util's `editor` makes
    one.

    root: the project.
    link: the link.
    returns: the editor.
    """
    sandbox()
    watch_start(root, 0)
    var o = Options()
    o.agent = "sh"
    o.agent_resume = "sh"
    o.shell = "sh"
    return new_app_on(root, o, move link)

def __wait(a: var App, t: var Terminal, text: str) -> bool:
    """Run frames until the screen shows a text.

    a: the editor.
    t: the terminal.
    text: the text.
    returns: whether it showed within 10 seconds.
    """
    var waited = 0
    while waited < 10000:
        frames(a, t)
        if t.screen().contains(text):
            return true
        sleep_ms(20)
        waited += 20
    return false

def __quiet(a: var App, t: var Terminal):
    """Run frames until the shown terminal's screen and the documents stay
    the same for 50 exchanges in a row (longer than a resend's timeout on
    the test link's clock).

    a: the editor.
    t: the terminal.
    """
    var same = 0
    var last = ""
    var k = 0
    while same < 50 and k < 2000:
        frames(a, t)
        var now = "\n".join(a.terms[a.term_active].screen) + "\0" + __docs(a)
        if now == last:
            same += 1
        else:
            same = 0
            last = now
        sleep_ms(5)
        k += 1

def __docs(a: App) -> str:
    """The open documents' names and texts.

    a: the editor.
    returns: them, one after the other.
    """
    var parts: list[str] = []
    for d in a.docs:
        parts.append(d.name + "=" + d.text())
    return "\n--\n".join(parts)

def __session(link: own Link, root: str) -> (str, str, str, str):
    """The scripted session: open files, type, save, a file changed on
    disk (reloaded), typed again and saved, a shell that prints, a
    resize.

    link: the link the editor talks through.
    root: the project (a.txt, b.txt, c.txt).
    returns: the shell's screen, the documents' texts, the files on disk,
        the link's tally (sent, dropped, duplicated, delayed).
    """
    var a = __editor_on(root, move link)
    a.default_terms()
    var t = headless(100, 30)
    t.ctrl_c_quits = false
    frames(a, t)
    a.start_terms(t, [], false)
    # files: open, type, save
    a.focus = "main"
    a.open_file("a.txt")
    frames(a, t)
    t.send("ctrl+end")
    t.send_text("typed in a")
    t.send("enter")
    t.send_text("second line")
    frames(a, t)
    t.send("ctrl+s")
    frames(a, t)
    a.open_file("b.txt")
    frames(a, t)
    t.send_text("b: ")
    frames(a, t)
    t.send("ctrl+s")
    frames(a, t)
    # changed on disk while open (no unsaved edits): reloaded
    sleep_ms(20)
    write_file(root + "/b.txt", "b changed on disk\nby an agent\n")
    write_file(root + "/c.txt", "c changed too\n")
    watch_scan()
    var k = 0
    while k < 500 and a.docs[a.doc_index("b.txt")].text() != "b changed on disk\nby an agent\n":
        frames(a, t)
        k += 1
    a.set_active(a.doc_index("b.txt"), true)
    t.send("ctrl+end")
    t.send_text("and typed after")
    frames(a, t)
    t.send("ctrl+s")
    frames(a, t)
    # a shell that prints, resized first
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.resize(90, 28)
    frames(a, t, 2)
    t.send_text(
        "for i in 1 2 3 4 5 6 7 8 9 10 11 12; do echo row-$i-$((i*i)); done; echo end-$((6*7))",
    )
    t.send("enter")
    assert __wait(a, t, "end-42")
    __quiet(a, t)
    var screen = "\n".join(a.terms[1].screen)
    var docs = __docs(a)
    var disk: list[str] = []
    for f in ["a.txt", "b.txt", "c.txt"]:
        disk.append(f + "=" + read_file(root + "/" + f).unwrap_or("?"))
    var tally = f"{a.conn.link.sent} {a.conn.link.dropped} {a.conn.link.duplicated} {a.conn.link.delayed}"
    a.close_terms()
    return (screen, docs, "\n".join(disk), tally)

def test_lossy_session_reaches_the_same_state():
    """A session replayed through a link that drops, delays, reorders and
    repeats frames (a fixed seed) ends with the same terminal screen,
    document texts and saved files as through a perfect link: what was
    not acknowledged is sent again, a state's lost difference is
    overtaken."""
    var files = [("a.txt", "alpha\n"), ("b.txt", "beta\n"), ("c.txt", "gamma\n")]
    var p = scratch(files)
    var good = __session(local_link(p), p)
    var q = scratch(files)
    var loss = Loss(7, 0.2, 0.1, 0.3, 0.2)
    var bad = __session(test_link(q, move loss), q)
    print("perfect link: " + good[3])
    print("lossy link: " + bad[3])
    assert good[0].contains("end-42")
    assert good[0].contains("row-12-144")
    assert good[2].contains("a.txt=alpha\ntyped in a\nsecond line")
    assert good[2].contains("b.txt=b changed on disk\nby an agent\nand typed after")
    assert good[0] == bad[0], "screens differ:\n" + good[0] + "\n----\n" + bad[0]
    assert good[1] == bad[1], "documents differ:\n" + good[1] + "\n----\n" + bad[1]
    assert good[2] == bad[2], "files differ:\n" + good[2] + "\n----\n" + bad[2]
    var tb = bad[3].split(" ")
    assert tb[1].parse_int().unwrap_or(0) > 0 and tb[2].parse_int().unwrap_or(0) > 0
    assert tb[3].parse_int().unwrap_or(0) > 0

def __imports(path: str) -> list[str]:
    """The modules a source file imports.

    path: the file.
    returns: their names.
    """
    var out: list[str] = []
    for line in read_file(path).unwrap_or("").split("\n"):
        if line.starts_with("from ") or line.starts_with("import "):
            out.append(line.split(" ")[1])
    return out

def test_client_reaches_the_server_only_by_messages():
    """The client's modules import none of the server's: files, terminals'
    processes, git, search, the watcher, the agents and the project's
    state are reached through the connection (client.pat), whose link
    (transport.pat) is the one module holding the server, privately."""
    var src = "../src/"
    assert exists(src + "app.pat")
    var server_side = [
        "server",
        "native",
        "termproc",
        "watcher",
        "files",
        "git",
        "search",
        "agents",
        "ignore",
        "serve",
    ]
    var client_side = [
        "app",
        "termtab",
        "doc",
        "textbuf",
        "editview",
        "highlight",
        "wrap",
        "palette",
        "keys",
        "theme",
        "themes",
        "tune",
        "gitpanel",
        "help",
        "mdrender",
        "agentform",
        "diff",
        "matcher",
        "json",
        "clipboard",
        "localopen",
        "treesit",
        "client",
        "proto",
        "sync",
        "stream",
        "remote",
    ]
    for m in client_side:
        for i in __imports(src + m + ".pat"):
            assert not server_side.contains(i), m + ".pat imports " + i
    # every module is on one side, or is the link, or the entry
    for f in list_dir(src).unwrap_or([]):
        if f.ends_with(".pat"):
            var m = f.byte_slice(0, f.byte_len() - 4)
            assert (
                client_side.contains(m)
                or server_side.contains(m)
                or m == "transport"
                or m == "main"
            ), f
    # the editor's file I/O is its own machine's (a socket, an opener)
    var app = read_file(src + "app.pat").unwrap_or("")
    assert app.contains("from std.fs import exists\n")
    assert not app.contains("read_file(") and not app.contains("write_file(")
    var tr = read_file(src + "transport.pat").unwrap_or("")
    assert tr.contains("    private servers: list[Server]")
