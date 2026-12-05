"""Synchronized output in the terminal tabs: a redraw a program wraps in
DEC mode 2026 is never drawn half done; Claude Code is told to wrap its
redraws (it does so only in terminals it knows by name)."""

from std.time import perf_counter
from patty.term import headless, Terminal
from patedit.app import App
from util import scratch, editor, frames, wait_screen, sleep_ms

def __partial_frames(a: var App, t: var Terminal, tag: str, n: int) -> (int, int):
    """Frames drawn while a program redraws a two-line box n times, each
    redraw written in two parts 50 ms apart; a partial frame shows a
    box's top without its bottom.

    a: the editor (its shell tab focused, running the redraws).
    t: the terminal.
    tag: the run's mark in the box's text.
    n: the redraws.
    returns: the frames drawn, and the partial ones among them.
    """
    var drawn = 0
    var partial = 0
    var start = perf_counter()
    while perf_counter() - start < 0.15 * n + 1.0:
        frames(a, t)
        drawn += 1
        var s = t.screen()
        for i in range(1, n + 1):
            if s.contains(f"TOP{tag}-{i}.") and not s.contains(f"BOTTOM{tag}-{i}."):
                partial += 1
        if s.contains(f"BOTTOM{tag}-{n}."):
            break
        sleep_ms(5)
    return (drawn, partial)

def __redraws(sync: bool, tag: str, n: int) -> str:
    """A shell loop redrawing a box n times, each in two writes.

    sync: wrap each redraw in DEC mode 2026.
    tag: the run's mark in the box's text.
    n: the redraws.
    returns: the command.
    """
    var b = "\\033[?2026h" if sync else ""
    var e = "\\033[?2026l" if sync else ""
    return f"clear; for i in $(seq 1 {n}); do printf '{b}\\033[H\\033[2JTOP{tag}-%s.' $i; sleep 0.05; printf '\\r\\nBOTTOM{tag}-%s.{e}' $i; sleep 0.05; done"

def test_synchronized_redraws_are_whole():
    """A box redrawn 8 times in two parts: wrapped in DEC mode 2026, no
    frame shows a half-drawn box; unwrapped, frames catch it half drawn
    (the count is printed). The agent's environment asks Claude Code for
    synchronized output."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(100, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.term_active = 1
    a.focus = "term"
    frames(a, t)
    t.send_text("echo sync-$CLAUDE_CODE_FORCE_SYNC_OUTPUT-env")
    t.send("enter")
    assert wait_screen(a, t, "sync-1-env")
    t.send_text(__redraws(true, "S", 8))
    t.send("enter")
    var s = __partial_frames(a, t, "S", 8)
    print(f"synchronized: {s[0]} frames, {s[1]} partial")
    assert s[1] == 0
    t.send_text(__redraws(false, "U", 8))
    t.send("enter")
    var u = __partial_frames(a, t, "U", 8)
    print(f"unsynchronized: {u[0]} frames, {u[1]} partial")
    assert u[1] > 0
    a.close_terms()
