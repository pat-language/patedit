"""Key-to-frame latency and full redraws of the editor, headless: in a
small text file (no highlighting: the protocol's share shows; in a
Rust file tree-sitter's parse of each change dominates), a large Rust
file, then with a busy terminal shown beside it (`ls -R` printing in
the shell tab). Each key is one typed character, timed from the key to
the end of the frames it causes; a full redraw is a resize (every cell
drawn again). Medians and 90th percentiles, in milliseconds. The state
files go to a fresh directory under /tmp.

    cd bench/latency && pat build --release && ./target/release/patedit_latency
"""

from std.fs import write_file, realpath
from std.process import set_env, run_process
from patty.term import Terminal, headless
from patedit.app import App, Options, new_app
from patedit.watcher import watch_start, watch_stop
from patedit.files import mkdir_p

def __frames(a: var App, t: var Terminal):
    """Run a frame and the redraws it asks for (as the tests' `frames`).

    a: the editor.
    t: the headless terminal.
    """
    t.frame()
    a.frame(t)
    var k = 0
    while a.redraw and k < 3:
        t.frame()
        a.frame(t)
        k += 1

def __stats(xs: list[float]) -> str:
    """The median and the 90th percentile of some times.

    xs: seconds.
    returns: them in milliseconds.
    """
    var s = sorted(xs)
    var med = s[len(s) / 2] * 1000.0
    var p90 = s[len(s) * 9 / 10] * 1000.0
    return f"median {med:.3f} ms, p90 {p90:.3f} ms (n={len(s)})"

def __keys(a: var App, t: var Terminal, n: int) -> list[float]:
    """Type characters in the editor, each timed to its frames' end.

    a: the editor.
    t: the terminal.
    n: how many.
    returns: the times.
    """
    var out: list[float] = []
    for i in range(n):
        var t0 = perf_counter()
        t.send_text("x" if i % 2 == 0 else "y")
        __frames(a, t)
        out.append(perf_counter() - t0)
    return out

def __redraws(a: var App, t: var Terminal, n: int) -> list[float]:
    """Full redraws: the screen resized by a column, back and forth.

    a: the editor.
    t: the terminal.
    n: how many.
    returns: the times.
    """
    var out: list[float] = []
    for i in range(n):
        var t0 = perf_counter()
        t.resize(160 + i % 2, 48)
        __frames(a, t)
        out.append(perf_counter() - t0)
    return out

def main():
    """Measure."""
    var dir = "/tmp/patedit-bench-" + str(int(perf_counter() * 1000.0))
    mkdir_p(dir + "/p")
    set_env("XDG_CONFIG_HOME", dir + "/config")
    set_env("XDG_STATE_HOME", dir + "/state")
    var lines: list[str] = []
    for i in range(200000):
        lines.append(f"fn f{i}(x: u64) -> u64 {{ let y = x * {i} + 7; y ^ (y >> 3) }} // line {i}")
    var root = realpath(dir + "/p").unwrap_or(dir + "/p")
    write_file(root + "/big.rs", "\n".join(lines) + "\n")
    write_file(root + "/small.txt", "\n".join(lines[0:200]) + "\n")
    watch_start(root, 1000)
    var o = Options()
    o.agent = "sh"
    o.agent_resume = "sh"
    o.shell = "sh"
    var a = new_app(root, o)
    a.default_terms()
    var t = headless(160, 48)
    t.ctrl_c_quits = false
    t.tab_focus = false
    # the frames run back to back: a headless frame with nothing to read
    # would wait `wait_ms` for input, a pause the real loop spends asleep
    # until the next key, not between a key and its frame
    t.wait_ms = 0
    __frames(a, t)
    a.open_file("small.txt")
    a.focus = "main"
    __frames(a, t)
    __keys(a, t, 50)
    print("small text file (200 lines, no highlighting), keys: " + __stats(__keys(a, t, 400)))
    a.open_file("big.rs")
    a.focus = "main"
    __frames(a, t)
    t.send("ctrl+end")
    t.send("up")
    t.send("up")
    t.send("up")
    __frames(a, t)
    __keys(a, t, 50)
    print("large file (200000 lines), keys: " + __stats(__keys(a, t, 400)))
    print("large file, full redraws: " + __stats(__redraws(a, t, 100)))
    # the shell tab shown and flooding its screen
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    __frames(a, t)
    # a steady flood: `yes` alone outruns the emulator, whose backlog then
    # grows without bound in either version, so each key times that
    # backlog rather than the editor
    t.send_text("while :; do ls -R /usr/share | head -500; sleep 0.05; done")
    t.send("enter")
    for i in range(5):
        __frames(a, t)
    a.focus = "main"
    __frames(a, t)
    __keys(a, t, 20)
    print(
        "busy terminal (ls -R, 500 lines every 50 ms), keys in the file: " + __stats(__keys(a, t, 400)),
    )
    print("busy terminal, full redraws: " + __stats(__redraws(a, t, 100)))
    a.close_terms()
    watch_stop()
    run_process(["rm", "-rf", dir])
