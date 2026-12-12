"""patedit.tune: a theme reshaped by three numbers, the color tuner's
transform (Alt+X > *Tune color theme (mouse)*).

The work is done in OKLCH (lightness, chroma, hue), where lightness, and
with it contrast, is independent of hue and chroma:

- **contrast** (-1 to 1, 0 the theme as it is): the lightness gap
  between the surfaces (background, panel, cursor line, selection) and
  the inks (text, muted, accent, syntax, terminal colors) is multiplied
  by a gain from `GAIN_MIN` to `GAIN_MAX`; the background moves by half
  the change (kept within `L_MIN` to `L_MAX`), the surfaces with it, and
  every ink keeps its lightness difference to the background, scaled by
  the gain;
- **tint** (-1 to 1, 0 as it is): toward -1 the surfaces lose their
  chroma (neutral grey at -1); toward 1 their hue turns to the main hue
  (the accent's) and they gain up to `TINT_CHROMA` of chroma. The inks
  keep their hues; their chroma follows, from `INK_CHROMA_MIN` times to
  `2 - INK_CHROMA_MIN` times;
- **hue** (a number of steps of `HUE_STEP` degrees): every hue turns.

A color out of the sRGB gamut keeps its lightness and hue and loses
chroma until it fits.
"""

from std.math import atan2, cbrt, cos, sin, sqrt, pi, floor
from patty.style import rgb
from theme import Theme

# the contrast gain's range: the gap between surfaces and inks at the
# bottom and at the top of the screen
GAIN_MIN = 0.4
GAIN_MAX = 1.8
# how far the contrast moves the background: no darker than L_MIN, no
# lighter than L_MAX (unless the theme's is already)
L_MIN = 0.16
L_MAX = 0.97
# the chroma the surfaces gain at full tint
TINT_CHROMA = 0.05
# the inks' chroma factor at the left edge (at the right: 2 minus it)
INK_CHROMA_MIN = 0.4
# a wheel notch, in degrees
HUE_STEP = 15

@clone
class Lch:
    """A color in OKLCH.

    l: the lightness (0 to 1).
    c: the chroma.
    h: the hue, in radians.
    """
    l: float
    c: float
    h: float

def __lin(v: int) -> float:
    """An sRGB channel made linear.

    v: the channel (0 to 255).
    returns: its linear value (0 to 1).
    """
    var c = float(v) / 255.0
    if c <= 0.04045:
        return c / 12.92
    return ((c + 0.055) / 1.055) ** 2.4

def __gam(c: float) -> int:
    """A linear channel back to sRGB.

    c: the linear value.
    returns: the channel (0 to 255, rounded, clamped).
    """
    var v = c * 12.92 if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055
    var n = int(floor(v * 255.0 + 0.5))
    return 0 if n < 0 else (255 if n > 255 else n)

def to_lch(color: int) -> Lch:
    """A true color in OKLCH.

    color: the color (`rgb(...)`).
    returns: its lightness, chroma and hue.
    """
    var r = __lin((color >> 16) & 255)
    var g = __lin((color >> 8) & 255)
    var b = __lin(color & 255)
    var l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
    var m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
    var s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
    var ll = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    var a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    var bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return Lch(ll, sqrt(a * a + bb * bb), atan2(bb, a))

def __linear_rgb(c: Lch) -> (float, float, float):
    """An OKLCH color's linear sRGB channels (possibly out of 0 to 1).

    c: the color.
    returns: red, green, blue.
    """
    var a = c.c * cos(c.h)
    var b = c.c * sin(c.h)
    var l = c.l + 0.3963377774 * a + 0.2158037573 * b
    var m = c.l - 0.1055613458 * a - 0.0638541728 * b
    var s = c.l - 0.0894841775 * a - 1.2914855480 * b
    l = l * l * l
    m = m * m * m
    s = s * s * s
    return (
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    )

def __fits(c: Lch) -> bool:
    """Whether an OKLCH color is inside the sRGB gamut.

    c: the color.
    returns: true when its three channels are within 0 to 1.
    """
    var e = 0.00001
    var v = __linear_rgb(c)
    return (
        v[0] >= -e
        and v[0] <= 1.0 + e
        and v[1] >= -e
        and v[1] <= 1.0 + e
        and v[2] >= -e
        and v[2] <= 1.0 + e
    )

def from_lch(c: Lch) -> int:
    """An OKLCH color as a true color, its chroma reduced until it fits
    the sRGB gamut (lightness and hue kept).

    c: the color.
    returns: the color (`rgb(...)`).
    """
    var x = Lch(min(1.0, max(0.0, c.l)), max(0.0, c.c), c.h)
    if not __fits(x):
        var lo = 0.0
        var hi = x.c
        for i in range(18):
            var mid = (lo + hi) / 2.0
            if __fits(Lch(x.l, mid, x.h)):
                lo = mid
            else:
                hi = mid
        x.c = lo
    var v = __linear_rgb(x)
    return rgb(__gam(v[0]), __gam(v[1]), __gam(v[2]))

def luminance(color: int) -> float:
    """A color's relative luminance (WCAG).

    color: the color.
    returns: 0 (black) to 1 (white).
    """
    return (
        0.2126 * __lin((color >> 16) & 255)
        + 0.7152 * __lin((color >> 8) & 255)
        + 0.0722 * __lin(color & 255)
    )

def contrast_ratio(a: int, b: int) -> float:
    """The WCAG contrast ratio of two colors.

    a: one color.
    b: the other.
    returns: 1 to 21.
    """
    var la = luminance(a)
    var lb = luminance(b)
    return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)

def gain(contrast: float) -> float:
    """The factor of the lightness gap for a contrast setting.

    contrast: -1 (least) to 1 (most), 0 the theme's.
    returns: `GAIN_MIN` to `GAIN_MAX`, 1 at 0.
    """
    if contrast >= 0.0:
        return 1.0 + contrast * (GAIN_MAX - 1.0)
    return 1.0 + contrast * (1.0 - GAIN_MIN)

def __turn(h: float, toward: float, k: float) -> float:
    """A hue moved part of the way toward another, the short way round.

    h: the hue (radians).
    toward: the hue it moves to.
    k: how far (0 to 1).
    returns: the hue.
    """
    var d = toward - h
    while d > pi:
        d -= 2.0 * pi
    while d < -pi:
        d += 2.0 * pi
    return h + d * k

@clone
class Shape:
    """What a tuning setting does to the lightness and the main hue,
    computed once for a theme.

    lb: the background's lightness.
    lb2: the background's new lightness.
    g: the gain of the gap.
    main: the main hue after the turn.
    dh: the hue turn (radians).
    tint: the tint setting.
    """
    lb: float
    lb2: float
    g: float
    main: float
    dh: float
    tint: float

def __shape(base: Theme, contrast: float, tint: float, hue_steps: int) -> Shape:
    """The lightness and hue plan of a setting for a theme.

    base: the theme.
    contrast: -1 to 1.
    tint: -1 to 1.
    hue_steps: the hue turn in steps.
    returns: the plan.
    """
    var bg = to_lch(base.bg)
    var fg = to_lch(base.fg)
    var g = gain(contrast)
    var s = 1.0 if fg.l >= bg.l else -1.0
    var gap = (fg.l - bg.l) * s
    # the background stops short of black and white (where no tint
    # shows), unless it starts beyond
    var lb2 = min(max(bg.l, L_MAX), max(min(bg.l, L_MIN), bg.l - s * gap * (g - 1.0) / 2.0))
    var dh = float(hue_steps * HUE_STEP) * pi / 180.0
    return Shape(bg.l, lb2, g, to_lch(base.accent).h + dh, dh, tint)

def __surface(p: Shape, color: int) -> int:
    """A surface's color (background, panel, cursor line, selection)
    under a plan.

    p: the plan.
    color: the theme's color.
    returns: the tuned color.
    """
    var c = to_lch(color)
    c.l = c.l + (p.lb2 - p.lb)
    c.h = c.h + p.dh
    if p.tint < 0.0:
        c.c = c.c * (1.0 + p.tint)
    elif p.tint > 0.0:
        c.h = p.main if c.c < 0.002 else __turn(c.h, p.main, p.tint)
        c.c = c.c + p.tint * TINT_CHROMA
    return from_lch(c)

def __ink(p: Shape, color: int) -> int:
    """An ink's color (text, muted, accent, syntax, terminal colors)
    under a plan.

    p: the plan.
    color: the theme's color.
    returns: the tuned color.
    """
    var c = to_lch(color)
    c.l = p.lb2 + (c.l - p.lb) * p.g
    c.h = c.h + p.dh
    c.c = c.c * (1.0 + (1.0 - INK_CHROMA_MIN) * p.tint)
    return from_lch(c)

def tune(base: Theme, contrast: float, tint: float, hue_steps: int) -> Theme:
    """A theme reshaped (the module's docstring says how).

    base: the theme.
    contrast: -1 (least) to 1 (most), 0 the theme's.
    tint: -1 (neutral surfaces) to 1 (surfaces of the main hue), 0 the
        theme's.
    hue_steps: the hue turn, in steps of `HUE_STEP` degrees.
    returns: the theme (same name and group; the caller renames it).
    """
    if contrast == 0.0 and tint == 0.0 and hue_steps % (360 / HUE_STEP) == 0:
        return base.clone()
    var p = __shape(base, contrast, tint, hue_steps)
    var out = base.clone()
    out.bg = __surface(p, base.bg)
    out.panel = __surface(p, base.panel)
    out.line = __surface(p, base.line)
    out.sel = __surface(p, base.sel)
    out.fg = __ink(p, base.fg)
    out.muted = __ink(p, base.muted)
    out.accent = __ink(p, base.accent)
    var syn: list[int] = []
    for c in base.syntax:
        syn.append(__ink(p, c))
    out.syntax = syn
    var ansi: list[int] = []
    for c in base.ansi:
        ansi.append(__ink(p, c))
    out.ansi = ansi
    return out

def group_of(bg: int) -> str:
    """The palette's group for a background: `dark` below a lightness of
    0.6, `dim` up to 0.915 (about `#e0e0e0`), `light` above.

    bg: the background.
    returns: the group.
    """
    var l = to_lch(bg).l
    if l < 0.6:
        return "dark"
    return "dim" if l < 0.915 else "light"
