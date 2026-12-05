"""patedit.theme: a color theme for the whole interface, the syntax
classes and the embedded terminals, read from the table in `themes.pat`.

Each project has its own: the one chosen in the palette (kept in its
state file), else one derived from a hash of its path among the dark
themes, so different projects look different from the start.
"""

from patty.style import Style, rgb, BOLD, ITALIC, UNDERLINE
from themes import theme_rows

# the syntax colors a CSV file's columns cycle through: keyword, string,
# constant, function, type, operator, builtin, attribute
private COLUMN_ORDER = [0, 1, 3, 4, 5, 6, 7, 8]

@clone
class Theme:
    """A theme's colors (patty colors, `rgb(...)`).

    name: its name.
    dark: whether its background is dark.
    bg: the background.
    fg: the text.
    panel: the status bar's and the palette's background.
    line: the cursor line's background.
    sel: the selection's background (and the selected row's).
    muted: line numbers, hints, secondary text.
    accent: the project badge, the focused pane's badge, borders.
    syntax: the colors of the highlight classes 1 to 10 (keyword,
    string, comment, constant, function, type, operator, builtin,
    attribute, property).
    ansi: the terminal's 16 colors.
    """
    name: str
    dark: bool
    bg: int
    fg: int
    panel: int
    line: int
    sel: int
    muted: int
    accent: int
    syntax: list[int]
    ansi: list[int]

    def red(self) -> int:
        """Removed lines, errors.

        returns: the color.
        """
        return self.ansi[1]

    def green(self) -> int:
        """Added lines.

        returns: the color.
        """
        return self.ansi[2]

    def yellow(self) -> int:
        """Changed lines, messages.

        returns: the color.
        """
        return self.ansi[3]

    def match_bg(self) -> int:
        """A search match's background.

        returns: the color.
        """
        return blend(self.bg, self.ansi[3], 35)

    def on_accent(self) -> int:
        """Text drawn on the accent color.

        returns: the color.
        """
        return self.bg if self.dark else rgb(255, 255, 255)

    def class_style(self, c: int) -> Style:
        """The style of a highlight class (comments in italics; Markdown's
        headings, emphasis, links and code; a CSV column's color).

        c: the class (highlight.pat's numbers).
        returns: the style.
        """
        if c >= 1 and c <= 10:
            return Style(self.syntax[c - 1], -1, ITALIC if c == 3 else 0)
        match c:
            case 12:
                return Style(self.green(), -1, 0)
            case 13:
                return Style(self.red(), -1, 0)
            case 14:
                return Style(self.accent, -1, BOLD)
            case 15:
                return Style(self.syntax[4], -1, BOLD)
            case 16:
                return Style(-1, -1, ITALIC)
            case 17:
                return Style(-1, -1, BOLD)
            case 18:
                return Style(self.syntax[8], -1, UNDERLINE)
            case 19:
                return Style(self.syntax[5], -1, 0)
            case 20:
                return Style(self.syntax[1], -1, 0)
            case _:
                if c >= 21 and c < 29:
                    return Style(self.syntax[COLUMN_ORDER[c - 21]], -1, 0)
                return Style()

    def scheme(self) -> list[int]:
        """The colors patty maps the screen through: the default text and
        background, then the 16 terminal colors.

        returns: 18 colors.
        """
        var out: list[int] = [self.fg, self.bg]
        for c in self.ansi:
            out.append(c)
        return out

def hex_color(h: str) -> int:
    """A color written `rrggbb`.

    h: the hex digits.
    returns: the color (black when malformed).
    """
    var v = 0
    var n = h.byte_len()
    if n != 6:
        return rgb(0, 0, 0)
    for i in range(n):
        var c = int(h.byte(i))
        var d = 0
        if c >= 48 and c <= 57:
            d = c - 48
        elif c >= 97 and c <= 102:
            d = c - 87
        elif c >= 65 and c <= 70:
            d = c - 55
        v = v * 16 + d
    return rgb((v >> 16) & 255, (v >> 8) & 255, v & 255)

def blend(a: int, b: int, pct: int) -> int:
    """Two true colors mixed.

    a: the first.
    b: the second.
    pct: how much of the second, in percent.
    returns: the mix.
    """
    var r = ((a >> 16) & 255) * (100 - pct) + ((b >> 16) & 255) * pct
    var g = ((a >> 8) & 255) * (100 - pct) + ((b >> 8) & 255) * pct
    var bl = (a & 255) * (100 - pct) + (b & 255) * pct
    return rgb(r / 100, g / 100, bl / 100)

def __colors(field: str) -> list[int]:
    """A row's field of colors.

    field: hex colors separated by spaces.
    returns: the colors.
    """
    var out: list[int] = []
    for h in field.trim().split(" "):
        if h != "":
            out.append(hex_color(h))
    return out

def parse_theme(row: str) -> Option[Theme]:
    """A theme from its row of the table.

    row: the row (themes.pat).
    returns: the theme, None when the row is malformed.
    """
    var f = row.split("|")
    if len(f) != 5:
        return None
    var ui = __colors(f[2])
    var syn = __colors(f[3])
    var ansi = __colors(f[4])
    if len(ui) != 7 or len(syn) != 10 or len(ansi) != 16:
        return None
    return Some(Theme(f[0], f[1] == "dark", ui[0], ui[1], ui[2], ui[3], ui[4], ui[5], ui[6], syn, ansi))

def all_themes() -> list[Theme]:
    """Every theme of the table, in its order.

    returns: the themes.
    """
    var out: list[Theme] = []
    for r in theme_rows():
        match parse_theme(r):
            case Some(t):
                out.append(t)
            case None:
                pass
    return out

def theme_named(name: str) -> Option[Theme]:
    """A theme by its name.

    name: the name.
    returns: the theme, None when there is none of that name.
    """
    for t in all_themes():
        if t.name == name:
            return Some(t.clone())
    return None

def path_hash(s: str) -> int:
    """A hash of a text, stable across runs and machines.

    s: the text.
    returns: a number from 0 to 1 000 000 006.
    """
    var h = 7
    for i in range(s.byte_len()):
        h = (h * 131 + int(s.byte(i))) % 1000000007
    return h

def default_theme(root: str) -> Theme:
    """The theme of a project without a chosen one: a dark theme picked by
    a hash of its path.

    root: the project's directory.
    returns: the theme.
    """
    var dark: list[Theme] = []
    for t in all_themes():
        if t.dark:
            dark.append(t.clone())
    return dark[path_hash(root) % len(dark)].clone()
