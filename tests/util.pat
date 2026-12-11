"""Helpers for the headless tests: a scratch project, an editor over it,
frames until a condition holds."""

from std.fs import write_file
from std.crypto import random_bytes
from std.process import run_process, env_var, set_env
from patty.term import Terminal, headless
from patedit.app import App, Options, new_app
from patedit.server import state_dir_of
from patedit.watcher import watch_start
from patedit.files import mkdir_p
from std.fs import realpath

def __random_name(prefix: str) -> str:
    """A prefix and ten random hex digits.

    prefix: TODO
    returns: TODO
    """
    var rb = random_bytes(5)
    var hex = "0123456789abcdef"
    var name = prefix
    for k in range(5):
        var v = int(rb[k])
        name = name + hex.byte_slice(v >> 4, (v >> 4) + 1) + hex.byte_slice(v & 15, (v & 15) + 1)
    return name

def sandbox():
    """Point `$XDG_CONFIG_HOME` and `$XDG_STATE_HOME` at a fresh directory
    under /tmp/patedit-tests, once per test (each test is its own
    process), so the agents' list and the state files stay out of the
    user's own, `$PATEDIT_OPENER` at `true` and `$PATEDIT_OPEN_SOCKET` at
    no socket, so no test starts the system's application for a binary
    file."""
    var base = "/tmp/patedit-tests/"
    if env_var("XDG_STATE_HOME").unwrap_or("").starts_with(base):
        return
    var dir = base + __random_name("env")
    mkdir_p(dir)
    set_env("XDG_CONFIG_HOME", dir + "/config")
    set_env("XDG_STATE_HOME", dir + "/state")
    # a binary file opened hands itself to no real application, and over
    # ssh to no forwarded socket of the user's machine
    set_env("PATEDIT_OPENER", "true")
    set_env("PATEDIT_OPEN_SOCKET", dir + "/no-open.sock")

def state_of(root: str) -> str:
    """A project's state directory, in the test's sandbox.

    root: the project.
    returns: the directory.
    """
    sandbox()
    return state_dir_of(root)

def scratch(files: list[(str, str)]) -> str:
    """A fresh project directory with some files (under
    /tmp/patedit-tests, where runs older than ten minutes are removed).

    files: each file's relative path and text.
    returns: its absolute path.
    """
    # under one directory, the runs older than ten minutes removed
    var base = "/tmp/patedit-tests"
    mkdir_p(base)
    run_process(
        [
            "find",
            base,
            "-mindepth",
            "1",
            "-maxdepth",
            "1",
            "-mmin",
            "+10",
            "-exec",
            "rm",
            "-rf",
            "{}",
            "+",
        ],
    )
    # tests run in parallel: a random name each (short: the status bar
    # shows it)
    var dir = base + "/" + __random_name("p")
    mkdir_p(dir)
    for f in files:
        var p = dir + "/" + f[0]
        var parts = p.split("/")
        mkdir_p("/".join(parts[0:len(parts) - 1]))
        write_file(p, f[1])
    return realpath(dir).unwrap_or(dir)

def editor(root: str, start_terms: bool = false) -> App:
    """An editor over a project, its watcher scanning when asked, its
    configuration and state in the test's sandbox.

    root: the project.
    start_terms: whether the agent and shell tabs are made (running sh).
    returns: the editor.
    """
    sandbox()
    watch_start(root, 0)
    var o = Options()
    o.agent = "sh"
    o.agent_resume = "sh"
    o.shell = "sh"
    var a = new_app(root, o)
    if start_terms:
        a.default_terms()
    return a

def frames(a: var App, t: var Terminal, n: int = 1):
    """Run frames.

    a: the editor.
    t: the headless terminal.
    n: how many.
    """
    t.ctrl_c_quits = false
    t.tab_focus = false
    for i in range(n):
        assert t.frame()
        a.frame(t)
        var k = 0
        while a.redraw and k < 3:
            assert t.frame()
            a.frame(t)
            k += 1

def wait_screen(a: var App, t: var Terminal, text: str, ms: int = 5000) -> bool:
    """Run frames until the screen shows a text (a terminal's program
    answering).

    a: the editor.
    t: the headless terminal.
    text: the text awaited.
    ms: how long to wait at most.
    returns: whether it showed.
    """
    var waited = 0
    while waited < ms:
        frames(a, t)
        if t.screen().contains(text):
            return true
        sleep_ms(20)
        waited += 20
    return false

def sleep_ms(ms: int):
    """Sleep, blocking (the tests wait for a terminal's program or the
    file system's clock).

    ms: the milliseconds.
    """
    block_on(sleep(float(ms) / 1000.0))
