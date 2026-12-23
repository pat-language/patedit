"""Remote patedit without a network: the stream transport through pipes
(lossy, cut and mended), `--serve` and `--attach` through a Unix socket
in a temporary directory (attach, detach, attach again, a takeover, quit
ending the server), and the project list."""

from std.fs import read_file, write_file, exists, realpath, file_mode
from std.process import run_process, env_var, set_env
from patty.term import headless, Terminal
from patedit.app import App, Options, new_app_on
from patedit.transport import Loss, Link, local_link, pipe_link, stream_link
from patedit.stream import (
    new_port,
    hello_frame,
    listen_unix,
    fd_close,
    signal_pid,
    wall_clock,
    SILENCE,
)
from patedit.serve import socket_path, run_dir, project_key, list_projects
from patedit.remote import parse_target, parse_projects, narrow, system_name, shell_quote
from patedit.watcher import watch_start, watch_scan
from patedit.files import mkdir_p
from util import scratch, sandbox, frames, sleep_ms

def __editor_on(root: str, link: own Link) -> App:
    """An editor over a project through a link, its terminals running sh.

    root: the project.
    link: the link.
    returns: the editor.
    """
    sandbox()
    var o = Options()
    o.agent = "sh"
    o.agent_resume = "sh"
    o.shell = "sh"
    return new_app_on(root, o, move link)

def __until(a: var App, t: var Terminal, what: str, ms: int = 10000) -> bool:
    """Run frames until the screen shows a text.

    a: the editor.
    t: the terminal.
    what: the text.
    ms: the longest wait.
    returns: whether it showed.
    """
    var waited = 0
    while waited < ms:
        frames(a, t)
        if t.screen().contains(what):
            return true
        sleep_ms(10)
        waited += 10
    return false

def __settle(a: var App, t: var Terminal):
    """Run frames until every message the client sent is acknowledged
    (at most 10 s).

    a: the editor.
    t: the terminal.
    """
    var k = 0
    frames(a, t)
    while not a.conn.settled() and k < 1000:
        frames(a, t)
        sleep_ms(10)
        k += 1

def __cut_session(link: own Link, root: str) -> (str, str, str, int):
    """A session with a cut in its middle: type in a file and in the
    shell, cut the link, type in both again, mend it, save.

    link: the link.
    root: the project (a.txt).
    returns: the shell's screen, the document's text, the file on disk,
        the connections made.
    """
    var a = __editor_on(root, move link)
    a.default_terms()
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.focus = "main"
    a.open_file("a.txt")
    frames(a, t)
    t.send("ctrl+end")
    t.send_text("before the cut")
    frames(a, t)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo one-$((6*7))")
    t.send("enter")
    assert __until(a, t, "one-42")
    __settle(a, t)
    a.conn.link.cut()
    frames(a, t)
    if a.conn.link.stream():
        assert not a.conn.link.connected()
        assert t.screen().contains("reconnecting"), t.screen()
    # typed while cut: held, sent once the link is mended
    t.send_text("echo two-$((7*8))")
    t.send("enter")
    frames(a, t)
    a.focus = "main"
    a.set_active(a.doc_index("a.txt"), true)
    frames(a, t)
    t.send("enter")
    t.send_text("during the cut")
    frames(a, t, 3)
    a.conn.link.mend()
    a.term_active = 1
    a.focus = "term"
    assert __until(a, t, "two-56")
    a.focus = "main"
    a.set_active(a.doc_index("a.txt"), true)
    t.send("ctrl+s")
    __settle(a, t)
    var k = 0
    while k < 500 and a.docs[a.doc_index("a.txt")].dirty():
        frames(a, t)
        k += 1
    var screen = "\n".join(a.terms[1].screen)
    var doc = a.docs[a.doc_index("a.txt")].text()
    var disk = read_file(root + "/a.txt").unwrap_or("?")
    var n = a.conn.link.connections()
    a.close_terms()
    return (screen, doc, disk, n)

def test_stream_through_pipes_lossy_cut_and_mended():
    """Through real pipes, a link that loses, repeats and delays frames
    and is cut in the middle of a session ends where a perfect link in
    process does: the shell's output, the document typed before, during
    and after the cut, the file saved; the session resumed on the second
    connection (no full restart)."""
    var files = [("a.txt", "alpha\n")]
    var p = scratch(files)
    watch_start(p, 0)
    var good = __cut_session(local_link(p), p)
    var q = scratch(files)
    var bad = __cut_session(pipe_link(q, Loss(11, 0.2, 0.1, 0.3, 0.2)), q)
    assert good[0].contains("one-42") and good[0].contains("two-56"), good[0]
    assert good[1] == "alpha\nbefore the cut\nduring the cut", good[1]
    assert good[2] == good[1], good[2]
    assert bad[1] == good[1], "documents differ:\n" + good[1] + "\n----\n" + bad[1]
    assert bad[2] == good[2], "files differ:\n" + good[2] + "\n----\n" + bad[2]
    assert bad[0].contains("one-42") and bad[0].contains("two-56"), bad[0]
    assert bad[3] == 2, f"connections: {bad[3]}"

def test_terminal_input_held_then_refused_past_the_bound():
    """While the link is cut, terminal input is held up to 16 KB; past
    that it is refused with a message, and what was held arrives once
    the link is mended; Alt+Q waits for the connection."""
    var p = scratch([("a.txt", "a\n")])
    watch_start(p, 0)
    var a = __editor_on(p, pipe_link(p, Loss()))
    a.default_terms()
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    a.conn.link.cut()
    frames(a, t)
    t.send_text("echo held-$((5*5))")
    t.send("enter")
    frames(a, t)
    assert a.conn.refused == 0 and a.conn.held > 0
    var big = "x" * 20000
    t.send_paste(big)
    frames(a, t, 2)
    assert t.screen().contains("terminal input refused"), t.screen()
    # Alt+Q would not reach the server: refused while cut
    a.run("quit", t)
    assert not a.quitting
    a.conn.link.mend()
    assert __until(a, t, "held-25")
    a.close_terms()

def test_a_failed_write_keeps_the_last_words():
    """A command that stops reading, then says why it ends: the write
    that fails first does not hide what it said."""
    var p = new_port(
        ["/bin/sh", "-c", "exec <&-; sleep 0.3; echo cannot reach it >&2; exit 255"],
        "nowhere",
    )
    p.tick(100.0)
    var k = 0
    var broken = false
    while p.phase == "dialing" and k < 5000:
        p.send([hello_frame("again")], 100.0)
        broken = broken or p.wire.dead
        p.take(100.0)
        p.tick(100.0)
        sleep_ms(2)
        k += 1
    assert broken and p.phase == "down"
    assert p.why == "connection to nowhere closed: cannot reach it", p.why
    p.close()

def test_retries_grow_to_5_s_and_go_at_once_after_sleep():
    """A command that cannot reach the server is started again after 0,
    0.5, 1, 2, 4, 5, 5 s (its stderr's last line said); after a jump of
    the wall clock (the machine slept) it is started again at once."""
    var p = new_port(["/bin/sh", "-c", "echo cannot reach it >&2; exit 255"], "nowhere")
    var now = 100.0
    var delays: list[float] = []
    var k = 0
    while len(delays) < 7 and k < 5000:
        p.tick(now)
        p.send([], now)
        p.take(now)
        if p.phase == "down":
            delays.append(p.next_try - now)
            assert p.why.contains("cannot reach it"), p.why
            if len(delays) < 7:
                now = p.next_try
        else:
            sleep_ms(2)
        k += 1
    assert delays == [0.0, 0.5, 1.0, 2.0, 4.0, 5.0, 5.0], str(delays)
    # asleep: the monotonic clock may stand still, the wall clock not
    assert p.phase == "down" and p.next_try == now + 5.0
    p.last_look = now
    p.last_wall = wall_clock() - 10.0
    p.tick(now + 0.1)
    assert p.phase == "dialing"
    p.close()

def __bin() -> str:
    """patedit's binary, built from the sources (`pat build`).

    returns: its path.
    """
    var r = run_process(["pat", "build"], cwd = "..").unwrap()
    assert r.status == 0, r.out + r.err
    var b = realpath("../target/debug/patedit").unwrap_or("")
    assert b != ""
    return b

def __attach(bin: str, root: str) -> Link:
    """A link through a local `patedit --attach` (the server started when
    none runs), connected.

    bin: patedit's binary.
    root: the project.
    returns: the link.
    """
    var l = stream_link(new_port([bin, "--attach", root], "the local server"))
    var k = 0
    while not l.connected() and k < 2000:
        l.exchange([])
        assert not l.gone(), l.status()
        l.idle(10)
        k += 1
    assert l.connected(), l.status()
    return l

def __server_pid(root: str) -> int:
    """The pid of a project's server, from its pid file.

    root: the project.
    returns: it (0: none).
    """
    var f = run_dir() + "/" + project_key(root) + ".pid"
    return read_file(f).unwrap_or("0").trim().parse_int().unwrap_or(0)

def test_serve_attach_detach_takeover_quit():
    """`--attach` starts `--serve` for a project, detached, on a socket in
    the cache directory; a client that leaves only detaches; a new
    client joins the running session (the shell and its output, the
    unsaved edit); a second attach takes over and the first is told it
    was detached; quitting ends the server (no process, no socket)."""
    sandbox()
    set_env("XDG_CACHE_HOME", env_var("XDG_STATE_HOME").unwrap() + "/../cache")
    var bin = __bin()
    var root = scratch([("a.txt", "alpha\n"), ("b.txt", "beta\n")])
    # the first client: a shell that prints, an unsaved edit
    var a = __editor_on(root, __attach(bin, root))
    assert exists(socket_path(root))
    # the socket reaches a shell: the user's alone
    assert file_mode(run_dir()).unwrap() & 0o777 == 0o700
    var pid = __server_pid(root)
    assert pid > 0 and signal_pid(pid, 0)
    var t = headless(100, 30)
    assert not a.resume_session(t)
    a.default_terms()
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo first-$((6*7))")
    t.send("enter")
    assert __until(a, t, "first-42")
    a.focus = "main"
    a.open_file("a.txt")
    frames(a, t)
    t.send("ctrl+end")
    t.send_text("unsaved words")
    __settle(a, t)
    a.save_state()
    # it leaves: the session goes on
    a.conn.link.close()
    assert signal_pid(pid, 0)
    # a new client joins it
    var b = __editor_on(root, __attach(bin, root))
    var t2 = headless(100, 30)
    assert b.resume_session(t2)
    assert len(b.terms) == 2, f"{len(b.terms)} terminals"
    b.term_active = 1
    b.focus = "term"
    assert __until(b, t2, "first-42"), t2.screen()
    var i = b.doc_index("a.txt")
    assert i >= 0
    assert b.docs[i].text() == "alpha\nunsaved words", b.docs[i].text()
    assert b.docs[i].dirty()
    assert read_file(root + "/a.txt").unwrap_or("") == "alpha\n"
    # the shell still answers
    t2.send_text("echo second-$((7*8))")
    t2.send("enter")
    assert __until(b, t2, "second-56")
    # a second attach takes over: the first is told
    var c = __editor_on(root, __attach(bin, root))
    var t3 = headless(100, 30)
    var k = 0
    while not b.conn.link.gone() and k < 1000:
        frames(b, t2)
        sleep_ms(10)
        k += 1
    assert b.conn.link.gone()
    assert b.conn.link.status().contains("detached"), b.conn.link.status()
    assert c.resume_session(t3)
    c.term_active = 1
    c.focus = "term"
    assert __until(c, t3, "second-56"), t3.screen()
    # quit: the terminals end, then the server
    c.close_terms()
    c.quit_server()
    c.conn.link.close()
    k = 0
    while (signal_pid(pid, 0) or exists(socket_path(root))) and k < 1000:
        sleep_ms(10)
        k += 1
    assert not signal_pid(pid, 0), "the server still runs"
    assert not exists(socket_path(root))

def test_project_list():
    """`--list` names the projects whose server runs first, then those
    opened before, most recent first (a project whose directory is gone
    left out); the client reads that list, and typing narrows it."""
    sandbox()
    set_env("XDG_CACHE_HOME", env_var("XDG_STATE_HOME").unwrap() + "/../cache")
    var old = scratch([("x.txt", "x\n")])
    var recent = scratch([("y.txt", "y\n")])
    var live = scratch([("z.txt", "z\n")])
    var state = env_var("XDG_STATE_HOME").unwrap() + "/patedit/"
    for pr in [
        (old, "202001010000"),
        (recent, "202401010000"),
        (live, "202201010000"),
        ("/no/such/dir", "202501010000"),
    ]:
        var d = state + pr[0].replace("/", "%")
        mkdir_p(d)
        write_file(d + "/state.json", "{}")
        run_process(["touch", "-t", pr[1], d + "/state.json"])
    # a server that runs: its socket answers
    mkdir_p(run_dir())
    var fd = listen_unix(socket_path(live))
    assert fd >= 0
    write_file(run_dir() + "/" + project_key(live) + ".dir", live)
    var ps = list_projects()
    fd_close(fd)
    var roots: list[str] = []
    for p in ps:
        roots.append(p.root)
    assert roots == [live, recent, old], str(roots)
    assert ps[0].running and not ps[1].running
    # as the client reads `--list`
    var text = (
        "running\t"
        + live
        + "\npast\t1704067200\t"
        + recent
        + "\npast\t1577836800\t"
        + old
        + "\n"
    )
    var rp = parse_projects(text)
    assert len(rp) == 3 and rp[0].running and rp[1].at == 1704067200
    var last = old.split("/")[len(old.split("/")) - 1]
    var only = narrow(rp, last.upper())
    assert len(only) == 1 and only[0].root == old
    assert len(narrow(rp, "")) == 3
    assert len(narrow(rp, "patedit-tests nothing-like-this")) == 0

def test_targets_and_systems():
    """`host:dir` and `host:` are remote, paths are local; a host's
    `uname -sm` names its server binary; a directory is quoted for the
    remote shell."""
    assert parse_target("lab:~/devel/x") == Some(("lab", "~/devel/x"))
    assert parse_target("lab:") == Some(("lab", ""))
    assert parse_target("/tmp/a:b") == None
    assert parse_target("./a:b") == None
    assert parse_target("sub/dir:x") == None
    assert parse_target("plain") == None
    assert system_name("Linux x86_64\n") == "x86_64-linux"
    assert system_name("Linux aarch64") == "aarch64-linux"
    assert system_name("Darwin arm64") == "arm64-darwin"
    assert system_name("Darwin x86_64") == ""
    assert shell_quote("it's") == "'it'\\''s'"
