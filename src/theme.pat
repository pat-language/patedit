"""patedit.theme: a color theme for the whole interface, the syntax
classes and the embedded terminals, read from the table in `themes.pat`
and from the user's theme file (`themes_file`: rows of the same form, one
per line; a row named as a built-in theme replaces it).

Each project has its own: the one chosen in the palette (kept in its
state file), else one derived from a hash of its path among the dark
themes of `DEFAULT_POOL`, so different projects look different from the
start; that list is frozen, so themes added later leave every project's
default as it was.
"""

from std.fs import read_file, write_file, exists, makedirs
from std.process import env_var
from patty.style import Style, rgb, BOLD, ITALIC, UNDERLINE
from themes import theme_rows

# the themes a project without a chosen one gets one of, by a hash of its
# path: the 22 dark themes of the table when the default was introduced,
# frozen, so that a theme added to the table never changes the look of an
# existing project (its colors are how it is told apart)
DEFAULT_POOL = [
    "Dracula",
    "Solarized Dark",
    "Gruvbox Dark",
    "Nord",
    "Tokyo Night",
    "Tokyo Night Storm",
    "Tokyo Night Moon",
    "Catppuccin Frappe",
    "Catppuccin Macchiato",
    "Catppuccin Mocha",
    "One Dark",
    "Monokai",
    "Everforest Dark",
    "Rose Pine",
    "Rose Pine Moon",
    "Kanagawa Wave",
    "Kanagawa Dragon",
    "Ayu Dark",
    "Ayu Mirage",
    "GitHub Dark",
    "Material",
    "Material Palenight",
]

# the syntax colors a CSV file's columns cycle through: keyword, string,
# constant, function, type, operator, builtin, attribute
private COLUMN_ORDER = [0, 1, 3, 4, 5, 6, 7, 8]

@clone
class Theme:
    """A theme's colors (patty colors, `rgb(...)`).

    name: its name.
    dark: whether its background is dark (group `dark`).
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
    group: `dark`, `light` or `dim` (a light theme on a darker
    background, for a dim room).
    user: whether it comes from the user's theme file.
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
    group: str = "dark"
    user: bool = false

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

def __is_hex(h: str) -> bool:
    """Whether a text is a color written `rrggbb`.

    h: the text.
    returns: true for six hex digits.
    """
    if h.byte_len() != 6:
        return false
    for i in range(6):
        var c = int(h.byte(i))
        if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102) or (c >= 65 and c <= 70)):
            return false
    return true

def __colors(field: str) -> list[int]:
    """A row's field of colors.

    field: hex colors separated by spaces.
    returns: the colors (empty when one is not `rrggbb`).
    """
    var out: list[int] = []
    for h in field.trim().split(" "):
        if h != "":
            if not __is_hex(h):
                return []
            out.append(hex_color(h))
    return out

def parse_theme(row: str) -> Option[Theme]:
    """A theme from its row of the table.

    row: the row (themes.pat).
    returns: the theme, None when the row is malformed (not five fields,
        no name, a group other than `dark`, `light` and `dim`, a color
        that is not `rrggbb`, not 7, 10 and 16 colors).
    """
    var f = row.split("|")
    if len(f) != 5:
        return None
    var name = f[0].trim()
    var group = f[1].trim()
    if name == "" or (group != "dark" and group != "light" and group != "dim"):
        return None
    var ui = __colors(f[2])
    var syn = __colors(f[3])
    var ansi = __colors(f[4])
    if len(ui) != 7 or len(syn) != 10 or len(ansi) != 16:
        return None
    return Some(
        Theme(
            name,
            group == "dark",
            ui[0],
            ui[1],
            ui[2],
            ui[3],
            ui[4],
            ui[5],
            ui[6],
            syn,
            ansi,
            group,
        ),
    )

def __hex(c: int) -> str:
    """A true color written `rrggbb`.

    c: the color.
    returns: six hex digits.
    """
    var d = "0123456789abcdef"
    var v = c & 0xffffff
    var out = ""
    var k = 20
    while k >= 0:
        var n = (v >> k) & 15
        out = out + d.byte_slice(n, n + 1)
        k -= 4
    return out

def theme_row(th: Theme) -> str:
    """A theme written as a row of the table (and of the user's file).

    th: the theme.
    returns: the row.
    """
    var ui: list[str] = []
    for c in [th.bg, th.fg, th.panel, th.line, th.sel, th.muted, th.accent]:
        ui.append(__hex(c))
    var syn: list[str] = []
    for c in th.syntax:
        syn.append(__hex(c))
    var ansi: list[str] = []
    for c in th.ansi:
        ansi.append(__hex(c))
    return (
        th.name
        + "|"
        + th.group
        + "|"
        + " ".join(ui)
        + "|"
        + " ".join(syn)
        + "|"
        + " ".join(ansi)
    )

def themes_file() -> str:
    """The user's theme file, on the machine that draws the screen.

    returns: `$XDG_CONFIG_HOME/patedit/themes` (`~/.config/...` by
        default).
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    var conf = env_var("XDG_CONFIG_HOME").unwrap_or("")
    if conf == "":
        conf = home + "/.config"
    return conf + "/patedit/themes"

def parse_user_themes(text: str) -> (list[Theme], list[int]):
    """The themes of a user's theme file: a row per line, as in the
    table; a line starting with `#` is a comment, blank lines are skipped.

    text: the file's text.
    returns: the themes (marked `user`), and the numbers (from 1) of the
        lines that are not rows.
    """
    var out: list[Theme] = []
    var bad: list[int] = []
    var lines = text.split("\n")
    for k in range(len(lines)):
        var l = lines[k].trim()
        if l == "" or l.starts_with("#"):
            continue
        match parse_theme(l):
            case Some(t):
                var u = t.clone()
                u.user = true
                out.append(u)
            case None:
                bad.append(k + 1)
    return (out, bad)

def merge_themes(base: list[Theme], user: list[Theme]) -> list[Theme]:
    """The built-in themes with the user's: one of a built-in's name takes
    its place, the others follow, in the file's order (a name given twice:
    the last row).

    base: the built-in themes.
    user: the user's.
    returns: the themes the palette lists.
    """
    var out: list[Theme] = []
    for t in base:
        out.append(t.clone())
    for u in user:
        var found = false
        for k in range(len(out)):
            if out[k].name == u.name:
                out[k] = u.clone()
                found = true
                break
        if not found:
            out.append(u.clone())
    return out

def load_themes() -> (list[Theme], list[int]):
    """The built-in themes and the user's file's (read now).

    returns: the themes, and the numbers of the file's malformed lines.
    """
    var text = read_file(themes_file()).unwrap_or("")
    var u = parse_user_themes(text)
    return (merge_themes(all_themes(), u[0]), u[1].clone())

def add_user_theme(path: str, th: Theme) -> str:
    """Append a theme's row to a user's theme file (made with its
    directory when missing).

    path: the file.
    th: the theme.
    returns: what went wrong, "" when saved.
    """
    var parts = path.split("/")
    var dir = "/".join(parts[0:len(parts) - 1])
    if dir != "" and makedirs(dir).is_err():
        return "cannot make " + dir
    var text = read_file(path).unwrap_or("") if exists(path) else ""
    if text != "" and not text.ends_with("\n"):
        text = text + "\n"
    match write_file(path, text + theme_row(th) + "\n"):
        case Ok(_):
            return ""
        case Err(e):
            return "cannot write " + path

def find_theme(ts: list[Theme], name: str) -> Option[Theme]:
    """A theme of a list by its name.

    ts: the themes.
    name: the name.
    returns: the theme, None when there is none of that name.
    """
    for t in ts:
        if t.name == name:
            return Some(t.clone())
    return None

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
    """The theme of a project without a chosen one: a theme of
    `DEFAULT_POOL` picked by a hash of its path.

    root: the project's directory.
    returns: the theme.
    """
    return theme_named(DEFAULT_POOL[path_hash(root) % len(DEFAULT_POOL)]).unwrap_or(all_themes()[0])
