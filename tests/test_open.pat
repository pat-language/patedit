"""Opening on the user's machine: the one rule for what opens (each
extension, case, bidi controls, a leading `-`, a name with `/`), a
remote file fetched over the in-process and pipe links (lossy included)
then opened, shown in the Finder or refused, and the images pasted into
a terminal going to the server's `paste/<sha256>.png`."""

from std.time import perf_counter
from std.fs import read_file, write_file, exists, list_dir
from std.process import run_process, env_var, set_env
from patty.term import headless, Terminal
from patedit.app import App, Options, new_app_on
from patedit.client import Conn
from patedit.transport import Loss, Link, local_link, pipe_link
from patedit.stream import file_open, file_read_at, fd_close, FILE_READ
from patedit.localopen import (
    OPEN_EXTS,
    clean_name,
    ext_of,
    open_action,
    address_ok,
    new_fetch,
    run_to_end,
    new_upload,
    upload_to_end,
    paste_name,
)
from patedit.clipboard import is_mac
from patedit.watcher import watch_start
from util import scratch, sandbox, frames, sleep_ms, wait_screen

def __bytes_of(path: str) -> str:
    """A file's bytes, as they are.

    path: the file.
    returns: them.
    """
    var fd = file_open(path, FILE_READ)
    var out = ""
    var off = 0
    while fd >= 0:
        var r = file_read_at(fd, off, 1048576)
        if r[0] <= 0:
            break
        out = out + r[1]
        off += r[0]
    fd_close(fd)
    return out

def __sh(cmd: str) -> str:
    """A shell command's output.

    cmd: the command.
    returns: its output, trimmed.
    """
    return run_process(["/bin/sh", "-c", cmd]).unwrap().out.trim()

def __mode(path: str) -> str:
    """A file's permissions (GNU's `stat`, else the BSDs' and macOS's:
    GNU's takes `-f` for the file system and prints it).

    path: the file.
    returns: them, in octal.
    """
    return __sh("stat -c %a " + path + " 2>/dev/null || stat -f %Lp " + path)

def test_open_policy():
    """Only the listed documents and media open, whatever the case of
    their extension; anything else is shown in the Finder on a Mac and
    refused elsewhere. A name loses its bidi controls, its leading `-`
    and `.`, and everything up to its last `/` before it is judged."""
    for e in OPEN_EXTS:
        assert open_action("a." + e, true) == "open", e
        assert open_action("a." + e.upper(), false) == "open", e
        assert open_action("/some/dir/Mixed." + e, true) == "open", e
    assert open_action("Report.PdF", true) == "open"
    var others = [
        "x.terminal",
        "x.command",
        "x.jar",
        "x.webloc",
        "x.fileloc",
        "x.url",
        "x.pkg",
        "x.app",
        "x.dmg",
        "x.mobileconfig",
        "x.workflow",
        "x.scpt",
        "x.sh",
        "x.py",
        "x.docm",
        "x.xlsm",
        "x.pptm",
        "x.pdf.command",
        "Makefile",
        "pdf",
        ".pdf",
        "x.pdf.",
    ]
    for n in others:
        assert open_action(n, true) == "reveal", n
        assert open_action(n, false) == "refuse", n
    # bidi controls: "x<RLO>fdp.terminal" reads as "x" + "lanimret.pdf"
    var rlo = "x‮fdp.terminal"
    assert clean_name(rlo) == "xfdp.terminal"
    assert ext_of(rlo) == "terminal"
    assert open_action(rlo, true) == "reveal"
    assert clean_name("a‪b‫c‬d‭e⁦f⁧g⁨h⁩.pdf") == "abcdefgh.pdf"
    assert open_action("doc⁧.pdf", false) == "open"
    # a leading - (an option to the opener) and . (hidden)
    assert clean_name("-R.pdf") == "R.pdf"
    assert clean_name("--.-x.pdf") == "x.pdf"
    assert clean_name("---") == "file"
    # a name with / keeps its last component
    assert clean_name("../../etc/x.pdf") == "x.pdf"
    assert clean_name("dir/") == "file"
    assert clean_name("a/b\ac\x1b.pdf") == "bc.pdf"
    assert ext_of("../x.terminal/y.PDF") == "pdf"
    # addresses: http, https and mailto
    assert (
        address_ok("https://example.org/")
        and address_ok("HTTP://example.org")
        and address_ok("mailto:a@example.org")
    )
    assert not address_ok("ftp://example.org/")
    assert not address_ok("file:///etc/passwd")
    assert not address_ok("javascript:alert(1)")
    assert not address_ok("/Applications/Calculator.app")

def __fetch_all(conn: var Conn, root: str, base: str, name: str) -> (str, str):
    """Fetch a project's file.

    conn: the connection.
    root: the project.
    base: the copies' directory.
    name: the file's name.
    returns: the copy's path ("" on an error) and the error.
    """
    var f = new_fetch(root + "/" + name, base, name)
    run_to_end(conn, f)
    if f.done:
        return (f.dest, "")
    return ("", f.error)

def __fetches(conn: var Conn, root: str, base: str):
    """The fetches every link must carry: a file of several parts with
    every byte value, an empty one, a missing one, a directory.

    conn: the connection.
    root: the project (blob.bin, empty.txt, dir/).
    base: the copies' directory.
    """
    var got = __fetch_all(conn, root, base, "blob.bin")
    assert got[1] == "", got[1]
    assert got[0].starts_with(base + "/") and got[0].ends_with("/blob.bin"), got[0]
    assert __bytes_of(got[0]) == __bytes_of(root + "/blob.bin")
    # private: the copy 0600, its directory and the base 0700
    var dir = got[0].byte_slice(0, got[0].byte_len() - 9)
    assert __mode(got[0]) == "600"
    assert __mode(dir) == "700"
    assert __mode(base) == "700"
    if is_mac():
        assert __sh("xattr -p com.apple.quarantine " + got[0]).starts_with("0081;")
    var e = __fetch_all(conn, root, base, "empty.txt")
    assert e[1] == "" and __bytes_of(e[0]) == "", e[1]
    assert __fetch_all(conn, root, base, "missing.pdf")[1] == "not a file"
    assert __fetch_all(conn, root, base, "dir")[1] == "not a file"
    # nothing left waiting
    assert len(conn.replies) == 0

def test_fetch_through_the_links():
    """A file goes whole to this machine, in parts, through the link in
    process, through pipes, and through pipes that lose, repeat and delay
    frames; a missing file and a directory are errors."""
    var root = scratch([("empty.txt", ""), ("dir/a.txt", "a\n")])
    # 1 MB and a bit: five parts, every byte value
    __sh("head -c 1100000 /dev/urandom > " + root + "/blob.bin")
    watch_start(root, 0)
    var base = scratch([]) + "/open"
    var c1 = Conn(local_link(root))
    __fetches(c1, root, base)
    var c2 = Conn(pipe_link(root, Loss()))
    __fetches(c2, root, base)
    var c3 = Conn(pipe_link(root, Loss(7, 0.2, 0.1, 0.3, 0.2)))
    __fetches(c3, root, base)
    assert c3.link.dropped > 0 and c3.link.duplicated > 0
    # copies older than a day go when the next one is made
    var old = base + "/0-old"
    __sh("mkdir -p " + old + " && touch -t 202001010000 " + old)
    __fetch_all(c1, root, base, "empty.txt")
    assert not exists(old)

def test_paste_upload_naming():
    """An image pasted goes to the server's cache as
    `patedit/paste/<sha256>.png`, whole, through each link; the same image
    again names the same file; images older than 7 days are removed."""
    sandbox()
    var root = scratch([("a.txt", "a\n")])
    __sh("head -c 600000 /dev/urandom > " + root + "/shot.png")
    var png = __bytes_of(root + "/shot.png")
    watch_start(root, 0)
    var dir = env_var("XDG_CACHE_HOME").unwrap() + "/patedit/paste"
    var sha = __sh(
        "(shasum -a 256 " + root + "/shot.png 2>/dev/null || sha256sum " + root + "/shot.png) | cut -d' ' -f1",
    )
    assert paste_name(png) == sha + ".png"
    var conns = [
        Conn(local_link(root)),
        Conn(pipe_link(root, Loss())),
        Conn(pipe_link(root, Loss(5, 0.2, 0.1, 0.3, 0.2))),
    ]
    for k in range(3):
        if exists(dir + "/" + sha + ".png"):
            run_process(["rm", dir + "/" + sha + ".png"])
        var u = new_upload(png, 1)
        upload_to_end(conns[k], u)
        assert u.done and u.error == "", u.error
        assert u.path == dir + "/" + sha + ".png", u.path
        assert __bytes_of(u.path) == png
        # again: the same file, already there
        var again = new_upload(png, 1)
        upload_to_end(conns[k], again)
        assert again.done and again.path == u.path
        assert len(conns[k].replies) == 0
    assert __mode(dir) == "700"
    assert not exists(u_part(dir, sha))
    # an image older than 7 days goes with the next paste
    __sh("touch -t 202001010000 " + dir + "/" + sha + ".png")
    write_file(root + "/b.png", "another image")
    var other = new_upload(__bytes_of(root + "/b.png"), 1)
    upload_to_end(conns[0], other)
    assert other.done
    assert not exists(dir + "/" + sha + ".png")
    assert exists(other.path)
    # a name that is not a SHA-256 is refused
    var bad = new_upload(png, 1)
    bad.sha = "../../x"
    upload_to_end(conns[0], bad)
    assert bad.error == "not a SHA-256"
    assert len(conns[0].replies) == 0

def u_part(dir: str, sha: str) -> str:
    """An upload's partial file.

    dir: the paste directory.
    sha: the image's SHA-256.
    returns: its path.
    """
    return dir + "/" + sha + ".png.part"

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

def __until_idle(a: var App, t: var Terminal):
    """Run frames until the transfers ended (30 s at most).

    a: the editor.
    t: the terminal.
    """
    var start = perf_counter()
    frames(a, t)
    while (len(a.fetches) > 0 or len(a.uploads) > 0) and perf_counter() - start < 30.0:
        frames(a, t)
        sleep_ms(10)

def test_remote_files_open_here():
    """In a remote project (a stream link), a binary file opened is fetched
    here and opened (a PDF), or never opened (a `.terminal`: shown in the
    Finder on a Mac, refused elsewhere), always quarantined on a Mac;
    addresses other than http, https and mailto are refused; an image
    pasted into a terminal types its path on the server."""
    var root = scratch([("notes.txt", "hello\n")])
    __sh("printf '%%PDF-1.4\\000\\001' > " + root + "/report.pdf")
    __sh("printf '<?xml\\000' > " + root + "/x.terminal")
    __sh("head -c 300000 /dev/urandom > " + root + "/shot.png")
    var log = root + "/opened.log"
    write_file(root + "/opener.sh", "#!/bin/sh\necho \"$*\" >> " + log + "\n")
    run_process(["chmod", "+x", root + "/opener.sh"])
    watch_start(root, 0)
    var a = __editor_on(root, pipe_link(root, Loss(3, 0.1, 0.05, 0.2, 0.1)))
    var base = scratch([]) + "/open"
    a.open_dir = base
    set_env("PATEDIT_OPENER", root + "/opener.sh")
    var t = headless(200, 30)
    frames(a, t)
    assert a.open_file("report.pdf") == -1
    __until_idle(a, t)
    var lines = read_file(log).unwrap().trim().split("\n")
    assert (
        len(lines) == 1
        and lines[0].starts_with(base + "/")
        and lines[0].ends_with("/report.pdf")
    ), lines[0]
    assert __bytes_of(lines[0]) == __bytes_of(root + "/report.pdf")
    assert a.message.contains("opened report.pdf"), a.message
    assert a.open_file("x.terminal") == -1
    __until_idle(a, t)
    lines = read_file(log).unwrap().trim().split("\n")
    if not is_mac():
        assert len(lines) == 1
        assert a.message.contains("not opened: x.terminal"), a.message
    else:
        assert len(lines) == 2
        assert (
            lines[1].starts_with("-R " + base + "/")
            and lines[1].ends_with("/x.terminal")
        ), lines[1]
        assert a.message.contains("shown in the Finder"), a.message
        assert __sh("xattr -p com.apple.quarantine " + lines[1].byte_slice(3, lines[1].byte_len())).starts_with(
            "0081;",
        )
    # addresses
    a.open_external("https://example.org/", "https://example.org/")
    assert read_file(log).unwrap().contains("https://example.org/\n")
    a.open_external("ftp://example.org/", "ftp://example.org/")
    assert a.message.contains("only http, https and mailto")
    assert not read_file(log).unwrap().contains("ftp:")
    # an image pasted into the shell: its path, there
    a.side_visible = false
    a.default_terms()
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo IMG=")
    frames(a, t)
    var png = __bytes_of(root + "/shot.png")
    a.paste_image(png)
    __until_idle(a, t)
    t.send("enter")
    var want = env_var("XDG_CACHE_HOME").unwrap() + "/patedit/paste/" + paste_name(png)
    assert wait_screen(a, t, "IMG=" + want, 30000), t.screen()
    assert __bytes_of(want) == png
    a.close_terms()

def test_local_files_follow_the_same_rule():
    """In a local project, a binary file opens with the system's
    application when it is a document or media, and is shown in the Finder
    (a Mac) or refused otherwise; nothing is copied."""
    var root = scratch([("notes.txt", "hello\n")])
    __sh("printf '%%PDF-1.4\\000\\001' > " + root + "/-slides.pdf")
    __sh("printf 'x\\000' > " + root + "/run.command")
    var log = root + "/opened.log"
    write_file(root + "/opener.sh", "#!/bin/sh\necho \"$*\" >> " + log + "\n")
    run_process(["chmod", "+x", root + "/opener.sh"])
    watch_start(root, 0)
    var a = __editor_on(root, local_link(root))
    set_env("PATEDIT_OPENER", root + "/opener.sh")
    var t = headless(100, 30)
    frames(a, t)
    assert a.open_file("-slides.pdf") == -1
    assert len(a.fetches) == 0
    assert read_file(log).unwrap() == root + "/-slides.pdf\n"
    assert a.open_file("run.command") == -1
    if is_mac():
        assert read_file(log).unwrap().ends_with("-R " + root + "/run.command\n")
        assert a.message.contains("shown in the Finder")
    else:
        assert a.message.contains("not opened: run.command")
        assert read_file(log).unwrap() == root + "/-slides.pdf\n"
