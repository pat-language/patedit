"""Random keys and clicks: no panic, and undoing everything gives the
text back."""

from patty.term import headless
from util import scratch, editor, frames

def test_random_editing():
    """2000 pseudo-random keys and clicks over a text with wide characters,
    emoji, combining marks and tabs."""
    var text = "def f(x):\n\treturn x  # 日本語\n\nété 🎉👍🏽 fin\n"
    var root = scratch([("f.pat", text)])
    var a = editor(root)
    var t = headless(70, 20)
    a.term_visible = false
    frames(a, t)
    a.open_file("f.pat")
    a.focus = "main"
    var keys = [
        "left",
        "right",
        "up",
        "down",
        "home",
        "end",
        "shift+left",
        "shift+right",
        "shift+up",
        "shift+down",
        "ctrl+left",
        "ctrl+right",
        "backspace",
        "delete",
        "enter",
        "tab",
        "shift+tab",
        "ctrl+x",
        "ctrl+v",
        "ctrl+c",
        "ctrl+z",
        "ctrl+y",
        "ctrl+a",
        "pageup",
        "pagedown",
        "ctrl+home",
        "ctrl+end",
        "alt+backspace",
        "ctrl+delete",
        "ctrl+_",
        "a",
        "é",
        "日",
        "🎉",
        "space",
        "(",
        ":",
    ]
    var seed = 12345
    for step in range(2000):
        seed = (seed * 1103515245 + 12345) % 2147483648
        var k = seed % (len(keys) + 3)
        if k < len(keys):
            t.send(keys[k])
        else:
            var r = a.main_rect
            t.send_mouse("press", "left", r.x + seed % max(1, r.w), r.y + (seed / 7) % max(1, r.h))
            t.send_mouse(
                "release",
                "left",
                r.x + seed % max(1, r.w),
                r.y + (seed / 7) % max(1, r.h),
            )
        frames(a, t)
        assert a.active == 0
        var d = a.docs[0].cur
        assert d.line >= 0 and d.line < a.docs[0].line_count()
        assert d.col >= 0 and d.col <= a.docs[0].line(d.line).byte_len()
    while a.docs[0].undo():
        pass
    assert a.docs[0].text() == text

def test_random_app():
    """1500 pseudo-random keys, clicks, drags and wheel turns anywhere:
    panes, tabs, the tree, the palette."""
    var root = scratch(
        [("a.pat", "def f():\n    pass\n"), ("src/b.rs", "fn main() {}\n"), ("src/c/d.py", "x = 1\n"), ("e.txt", "日本\n")],
    )
    var a = editor(root)
    a.default_terms()
    var t = headless(90, 26)
    frames(a, t)
    var keys = [
        "alt+1",
        "alt+2",
        "alt+3",
        "alt+s",
        "alt+j",
        "alt+h",
        "alt+l",
        "alt+w",
        "ctrl+p",
        "esc",
        "enter",
        "down",
        "up",
        "left",
        "right",
        "ctrl+w",
        "ctrl+f",
        "ctrl+g",
        "a",
        "1",
        "backspace",
        "space",
        "f7",
        "ctrl+s",
        "alt+x",
        "tab",
    ]
    var seed = 4242
    for step in range(1500):
        seed = (seed * 1103515245 + 12345) % 2147483648
        var k = seed % (len(keys) + 4)
        var x = (seed / 3) % 90
        var y = (seed / 11) % 26
        if k < len(keys):
            t.send(keys[k])
        elif k == len(keys):
            t.send_mouse("press", "left", x, y)
            t.send_mouse("release", "left", x, y)
        elif k == len(keys) + 1:
            t.send_mouse("press", "left", x, y)
            t.send_mouse("drag", "left", (x + 7) % 90, (y + 3) % 26)
            t.send_mouse("release", "left", (x + 7) % 90, (y + 3) % 26)
        elif k == len(keys) + 2:
            t.send_mouse("press", "wheel_down", x, y)
        else:
            t.send_mouse("press", "wheel_up", x, y)
        frames(a, t)
        if a.quitting:
            a.quitting = false
        assert a.active < len(a.docs)
