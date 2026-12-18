"""The color tuner: its transform (identity at the centre, the corners,
the hue steps, the gamut) and the tuner in the editor (the mouse's
moves, the keys, saving a tuned theme to the user's file)."""

from std.fs import read_file
from std.time import perf_counter
from patty.term import headless
from patty.input import escaped
from patty.style import rgb
from patedit.theme import Theme, all_themes, theme_named, load_themes, themes_file
from patedit.tune import tune, to_lch, from_lch, Lch, contrast_ratio, HUE_STEP, group_of
from util import scratch, editor, frames, sandbox

def __near(a: int, b: int) -> bool:
    """Whether two colors are within 1 per channel.

    a: one color.
    b: the other.
    returns: true when close.
    """
    for k in [16, 8, 0]:
        var d = ((a >> k) & 255) - ((b >> k) & 255)
        if d > 1 or d < -1:
            return false
    return true

def __colors(th: Theme) -> list[int]:
    """A theme's 40 colors.

    th: the theme.
    returns: the colors.
    """
    var out = [th.bg, th.fg, th.panel, th.line, th.sel, th.muted, th.accent]
    for c in th.syntax:
        out.append(c)
    for c in th.ansi:
        out.append(c)
    return out

def __hue_diff(a: float, b: float) -> float:
    """The angle between two hues, in degrees.

    a: one hue (radians).
    b: the other.
    returns: 0 to 180.
    """
    var d = (a - b) * 180.0 / 3.141592653589793
    while d > 180.0:
        d -= 360.0
    while d < -180.0:
        d += 360.0
    return d if d >= 0.0 else -d

def test_centre_is_identity():
    """At the centre every color of every theme comes back within one
    unit per channel, through OKLCH and through the transform itself."""
    for th in all_themes():
        var same = tune(th, 0.0000001, -0.0000001, 0)
        var a = __colors(th)
        var b = __colors(same)
        for k in range(len(a)):
            assert __near(from_lch(to_lch(a[k])), a[k])
            if not __near(a[k], b[k]):
                print(th.name, k, a[k], b[k])
            assert __near(a[k], b[k])
        # a whole turn of the wheel is the theme again
        var turned = tune(th, 0.0, 0.0, 360 / HUE_STEP)
        assert __colors(turned) == a

def test_corners():
    """Top: more text contrast; bottom: less. Left: grey surfaces; right:
    surfaces of the accent's hue, more colored. Inks keep their hues."""
    for th in all_themes():
        var r0 = contrast_ratio(th.fg, th.bg)
        var top_left = tune(th, 1.0, -1.0, 0)
        var top_right = tune(th, 1.0, 1.0, 0)
        var bottom_left = tune(th, -1.0, -1.0, 0)
        var bottom_right = tune(th, -1.0, 1.0, 0)
        assert contrast_ratio(top_left.fg, top_left.bg) >= r0 - 0.01
        assert contrast_ratio(top_right.fg, top_right.bg) >= r0 - 0.01
        assert contrast_ratio(bottom_left.fg, bottom_left.bg) < r0
        assert contrast_ratio(bottom_right.fg, bottom_right.bg) < r0
        for c in [top_left.bg, top_left.panel, top_left.line, top_left.sel, bottom_left.bg]:
            assert to_lch(c).c < 0.01
        # the right edge, contrast as it is: surfaces take the accent's
        # hue, and more chroma where the gamut leaves room for it (little
        # near white)
        var right = tune(th, 0.0, 1.0, 0)
        var acc = to_lch(th.accent).h
        var bg = to_lch(right.bg)
        if bg.l < 0.9:
            assert bg.c > to_lch(th.bg).c
        if bg.c > 0.01:
            assert __hue_diff(bg.h, acc) < 6.0
        # a strong syntax color keeps its hue
        var k0 = to_lch(th.syntax[1])
        var k1 = to_lch(bottom_right.syntax[1])
        if k0.c > 0.06 and k1.c > 0.06:
            assert __hue_diff(k0.h, k1.h) < 8.0

def test_wheel_steps():
    """Each step turns the hues by `HUE_STEP` degrees, lightness kept."""
    var th = theme_named("Dracula").unwrap()
    var a0 = to_lch(th.accent)
    for n in [1, 2, -3, 6]:
        var t = tune(th, 0.0, 0.0, n)
        var a = to_lch(t.accent)
        var want = a0.h + float(n * HUE_STEP) * 3.141592653589793 / 180.0
        assert __hue_diff(a.h, want) < 2.5
        assert (a.l - a0.l) < 0.01 and (a0.l - a.l) < 0.01
        assert t.accent != th.accent

def test_gamut():
    """A color beyond sRGB keeps its lightness and hue, its chroma
    reduced; every tuned color is a valid one."""
    var c = Lch(0.7, 0.5, 2.0)
    var back = to_lch(from_lch(c))
    assert back.l > 0.69 and back.l < 0.71
    assert __hue_diff(back.h, 2.0) < 3.0
    assert back.c < 0.5
    for th in all_themes():
        for s in [(1.0, 1.0, 5), (-1.0, 1.0, -7), (1.0, -1.0, 11)]:
            var t = tune(th, s[0], s[1], s[2])
            for x in __colors(t):
                assert x == rgb((x >> 16) & 255, (x >> 8) & 255, x & 255)
    assert group_of(rgb(40, 42, 54)) == "dark"
    assert group_of(rgb(208, 208, 208)) == "dim"
    assert group_of(rgb(250, 250, 250)) == "light"

def test_tuner_in_editor() throws ValueError:
    """Alt+X > Tune color theme: motion reports on; a move to the centre
    leaves the theme, to the top-left raises the contrast with grey
    surfaces, the wheel turns the hues, a click freezes; the arrows and
    PageUp do as the mouse; Esc restores the theme; Enter names it, saves
    it to the user's file and selects it, found again by a new editor.

    throws ValueError: a theme or an option missing (unwrap).
    """
    sandbox()
    var root = scratch([("a.pat", "def f():\n    return 1\n")])
    var a = editor(root)
    var t = headless(81, 25)
    frames(a, t)
    a.set_theme("Nord", true)
    frames(a, t)
    var base = a.theme.clone()
    t.take_output()
    t.send("alt+x")
    t.send_text("tune color")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    assert a.tuning
    # the terminal's any-motion mode is left alone: a press and its drags
    # set the position
    assert not escaped(t.take_output()).contains("[?1003")
    assert t.screen().split("\n")[24].contains("TUNING Nord")
    t.send_mouse("move", "none", 0, 0)
    frames(a, t)
    assert __colors(a.theme) == __colors(base)
    t.send_mouse("press", "left", 40, 12)
    frames(a, t)
    assert __colors(a.theme) == __colors(base)
    t.send_mouse("drag", "left", 0, 0)
    frames(a, t)
    assert contrast_ratio(a.theme.fg, a.theme.bg) > contrast_ratio(base.fg, base.bg)
    assert to_lch(a.theme.bg).c < 0.01
    assert t.colors[1] == a.theme.bg
    # many drags in one frame: the last counts; the release keeps it
    t.send_mouse("drag", "left", 0, 0)
    t.send_mouse("drag", "left", 10, 3)
    t.send_mouse("drag", "left", 80, 24)
    t.send_mouse("release", "left", 80, 24)
    t.send_mouse("move", "none", 3, 3)
    frames(a, t)
    assert a.tune_tint == 1.0 and a.tune_contrast == -1.0
    # the wheel
    t.send_mouse("press", "wheel_up", 80, 24)
    frames(a, t)
    assert a.tune_hue == 1
    assert t.screen().split("\n")[24].contains("hue +15°")
    # the keys
    t.send("left")
    t.send("up")
    t.send("pagedown")
    frames(a, t)
    assert a.tune_tint < 0.95 and a.tune_contrast > -0.95 and a.tune_hue == 0
    # Esc: the theme from before
    t.send("esc")
    frames(a, t)
    assert not a.tuning
    assert __colors(a.theme) == __colors(base)
    assert not escaped(t.take_output()).contains("[?1003")
    # again, saved under a name (the palette used before with a
    # shorter text: the cursor still goes to the end of the name)
    a.run("choose_theme", t)
    frames(a, t)
    t.send_text("nord")
    frames(a, t)
    t.send("esc")
    frames(a, t)
    a.run("tune_theme", t)
    frames(a, t)
    t.send_mouse("move", "none", 20, 6)
    frames(a, t)
    var tuned = a.theme.clone()
    t.send("enter")
    frames(a, t)
    assert a.palette.open and a.palette.query == "Nord tuned"
    t.send_text(" 2")
    t.send("enter")
    frames(a, t)
    assert not a.tuning
    assert a.theme.name == "Nord tuned 2"
    assert __colors(a.theme) == __colors(tuned)
    assert read_file(themes_file()).unwrap_or("").contains("Nord tuned 2|dark|")
    var b = editor(root)
    b.load_theme()
    assert b.theme.name == "Nord tuned 2"
    assert __colors(b.theme) == __colors(tuned)
    var u = headless(81, 25)
    frames(b, u)
    b.run("choose_theme", u)
    frames(b, u)
    u.send_text("tuned 2")
    frames(b, u)
    assert u.screen().contains("Nord tuned 2 *")

def test_tune_speed():
    """The time a tuned theme takes to compute, and a frame of the whole
    screen redrawn in new colors (headless)."""
    var th = theme_named("Catppuccin Mocha").unwrap()
    var n = 2000
    var t0 = perf_counter()
    for i in range(n):
        var x = float(i % 41 - 20) / 20.0
        tune(th, x, -x, i % 5)
    var per = (perf_counter() - t0) / float(n) * 1000000.0
    print(f"tune: {per:.1f} µs per theme")
    sandbox()
    var root = scratch([("a.pat", "def f():\n    return 1\n" * 30)])
    var a = editor(root)
    var t = headless(160, 48)
    a.open_file("a.pat")
    a.focus = "main"
    frames(a, t)
    var m = 100
    # typing, the tuner off: the frame to beat
    var t2 = perf_counter()
    for i in range(m):
        t.send_text("x")
        frames(a, t)
    var typing = (perf_counter() - t2) / float(m) * 1000.0
    # the theme palette: each Down previews the next theme
    a.run("choose_theme", t)
    frames(a, t)
    var t3 = perf_counter()
    for i in range(m):
        t.send("down" if (i / 40) % 2 == 0 else "up")
        frames(a, t)
    var palette = (perf_counter() - t3) / float(m) * 1000.0
    t.send("esc")
    frames(a, t)
    a.run("tune_theme", t)
    frames(a, t)
    var t1 = perf_counter()
    for i in range(m):
        t.send_mouse("move", "none", (i * 7) % 160, (i * 3) % 48)
        frames(a, t)
    var per_frame = (perf_counter() - t1) / float(m) * 1000.0
    print(
        f"frame: typing {typing:.2f} ms, theme palette step {palette:.2f} ms, tuner move {per_frame:.2f} ms",
    )
    assert per_frame < 200.0
