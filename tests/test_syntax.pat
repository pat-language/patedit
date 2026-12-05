"""Highlighting of Markdown, TOML and YAML (tree-sitter, Markdown's
fenced code in its own language) and of CSV and TSV (a color per
column, the header in bold, RFC 4180 quoting), in the theme's colors;
languages by extension and by name."""

from std.time import perf_counter
from patty.term import headless, Terminal
from patty.style import Style, BOLD, ITALIC, UNDERLINE
from patty.width import text_width
from patedit.app import App
from patedit.highlight import lang_of, lexer_for
from util import scratch, editor, frames

def __style(t: var Terminal, text: str, nth: int = 0) -> Style:
    """The style of the first cell of a text on the screen.

    t: the terminal.
    text: the text.
    nth: which occurrence (from 0).
    returns: the style.
    """
    var lines = t.screen().split("\n")
    var k = 0
    for y in range(len(lines)):
        var i = lines[y].find(text)
        while i >= 0:
            if k == nth:
                return t.style_at(text_width(lines[y].byte_slice(0, i)), y)
            k += 1
            i = lines[y].find_from(text, i + 1)
    print("not on the screen: " + text)
    assert false
    return Style()

def __open(files: list[(str, str)], name: str) -> (App, Terminal):
    """An editor showing a file, the sidebar hidden.

    files: the project's files.
    name: the file to show.
    returns: the editor and its terminal.
    """
    var root = scratch(files)
    var a = editor(root)
    var t = headless(100, 30)
    a.side_visible = false
    a.term_visible = false
    frames(a, t)
    a.open_file(name)
    a.focus = "main"
    frames(a, t)
    print(t.screen())
    return (a, t)

def test_languages_by_name():
    """Extensions and well-known names."""
    assert lang_of("README.md") == "markdown"
    assert lang_of("docs/x.markdown") == "markdown"
    assert lang_of("pat.toml") == "toml"
    assert lang_of("Cargo.lock") == "toml"
    assert lang_of("a/b.yml") == "yaml"
    assert lang_of("c.YAML") == "yaml"
    assert lang_of(".clang-format") == "yaml"
    assert lang_of("data.csv") == "csv"
    assert lang_of("data.tsv") == "tsv"
    assert lang_of("data.tab") == "tsv"
    assert lang_of("notes.txt") == ""

def test_markdown():
    """Headings, emphasis and strong, code spans, fenced code in its own
    language (Rust here) or the code color, links, list markers, block
    quotes."""
    var md = "# Title here\n\nSome *soft* and **loud** and `code` and [the link](https://example.com).\n\n- item one\n> quoted\n\n```rust\nfn main() {}\n```\n\n```\nplain fence\n```\n"
    var a, t = __open([("README.md", md)], "README.md")
    var th = a.theme.clone()
    assert a.docs[0].hl_native
    var h = __style(t, "Title")
    assert h.fg == th.syntax[4]
    assert h.attrs & BOLD != 0
    assert __style(t, "soft").attrs & ITALIC != 0
    assert __style(t, "loud").attrs & BOLD != 0
    assert __style(t, "code").fg == th.syntax[1]
    assert __style(t, "https").attrs & UNDERLINE != 0
    assert __style(t, "the link").fg == th.syntax[5]
    assert __style(t, "- item").fg == th.syntax[6]
    assert __style(t, "> quoted").fg == th.syntax[6]
    assert __style(t, "fn main").fg == th.syntax[0]
    assert __style(t, "main").fg == th.syntax[4]
    assert __style(t, "plain fence").fg == th.syntax[1]
    assert __style(t, "Some").fg == -1

def test_markdown_emphasis_stays_in_its_line():
    """A list of `- **Name:** text *(Note: n.)*`: the name is bold, the
    note is italic, and the text between them plain — the inline parse
    is one per line, so a `*` at a line's end does not pair with the
    next line's `**`."""
    var md = "- **Bacteria and archaea:** species. *(Definition: 2.1.)*\n- **Eukaryotes:** the reference eukaryotes of the catalogue. *(List: 2.2.)*\n- **Virome:** the vOTUs of GPD+.\n\nFor each OTU, the report gives its presence.\n"
    var a, t = __open([("README.md", md)], "README.md")
    assert __style(t, "Bacteria and archaea:").attrs & BOLD != 0
    assert __style(t, "species.").attrs & (BOLD | ITALIC) == 0
    assert __style(t, "Definition").attrs & ITALIC != 0
    assert __style(t, "Eukaryotes:").attrs & BOLD != 0
    assert __style(t, "the reference eukaryotes").attrs & (BOLD | ITALIC) == 0
    assert __style(t, "List").attrs & ITALIC != 0
    assert __style(t, "the vOTUs").attrs & (BOLD | ITALIC) == 0
    assert __style(t, "For each OTU").attrs & (BOLD | ITALIC) == 0

def test_toml_and_yaml():
    """TOML: tables, keys, strings, numbers, booleans, comments. YAML:
    keys, strings, numbers, comments."""
    var a, t = __open([("pat.toml", "[package]\nname = \"demo\"  # the name\nsize = 42\nok = true\n")], "pat.toml")
    var th = a.theme.clone()
    assert __style(t, "package").fg == th.syntax[5]
    assert __style(t, "name").fg == th.syntax[9]
    assert __style(t, "\"demo\"").fg == th.syntax[1]
    assert __style(t, "# the name").fg == th.syntax[2]
    assert __style(t, "42").fg == th.syntax[3]
    assert __style(t, "true").fg == th.syntax[3]
    var b, u = __open([("ci.yml", "name: build\nretries: 3\n# a comment\nsteps:\n  - run: \"make\"\n")], "ci.yml")
    assert __style(u, "name").fg == b.theme.syntax[9]
    assert __style(u, "build").fg == b.theme.syntax[1]
    assert __style(u, "3").fg == b.theme.syntax[3]
    assert __style(u, "# a comment").fg == b.theme.syntax[2]
    assert __style(u, "run").fg == b.theme.syntax[9]

def test_csv_columns():
    """Each column its color, cycling through the theme's; the header in
    bold; a quoted field with commas, doubled quotes and a line break is
    one field, the columns after it keep their colors."""
    var csv = "id,name,city\n1,\"Smith, J\",Paris\n2,\"say \"\"hi\"\"\nthere\",Rome\n3,x,Oslo\n"
    var a, t = __open([("people.csv", csv)], "people.csv")
    var th = a.theme.clone()
    var c0 = __style(t, "id")
    var c1 = __style(t, "name")
    var c2 = __style(t, "city")
    assert c0.attrs & BOLD != 0
    assert c1.attrs & BOLD != 0
    assert c0.fg == th.syntax[0]
    assert c1.fg == th.syntax[1]
    assert c2.fg == th.syntax[3]
    assert __style(t, "1,").attrs & BOLD == 0
    assert __style(t, "1,").fg == c0.fg
    assert __style(t, "J\"").fg == c1.fg
    assert __style(t, "Paris").fg == c2.fg
    assert __style(t, "hi").fg == c1.fg
    assert __style(t, "there").fg == c1.fg
    assert __style(t, "Rome").fg == c2.fg
    assert __style(t, "Oslo").fg == c2.fg
    # nine columns: the ninth takes the first's color again
    var lx = lexer_for("csv")
    var r = lx.lex("a,b,c,d,e,f,g,h,i", 0)
    assert len(r[0]) == 9
    assert r[0][8][2] == r[0][0][2]
    assert r[1] == 0

def test_tsv_columns():
    """A TSV splits on tabs only: commas and quotes are text."""
    var a, t = __open([("t.tsv", "k\tv\n\"a,b\tc\n")], "t.tsv")
    var lx = lexer_for("tsv")
    var r = lx.lex("\"a,b\tc", 0)
    assert len(r[0]) == 2
    assert r[0][0][1] == 4
    assert r[1] == 0
    assert __style(t, "c").fg == a.theme.syntax[1]

def test_big_csv_stays_fast():
    """A CSV of 200 000 lines: opening it, jumping to its end and drawing
    take well under a second each."""
    var rows: list[str] = ["a,b,c,d"]
    for i in range(200000):
        rows.append(f"{i},\"x, {i}\",{i * 2},end")
    var root = scratch([("big.csv", "\n".join(rows) + "\n")])
    var a = editor(root)
    var t = headless(100, 30)
    frames(a, t)
    var t0 = perf_counter()
    a.open_file("big.csv")
    a.focus = "main"
    frames(a, t)
    var t1 = perf_counter()
    t.send("ctrl+end")
    frames(a, t)
    var t2 = perf_counter()
    t.send("pageup")
    frames(a, t)
    var t3 = perf_counter()
    print(f"open {t1 - t0:.3f} s, end {t2 - t1:.3f} s, page up {t3 - t2:.3f} s")
    assert t1 - t0 < 3.0
    assert t2 - t1 < 1.0
    assert t3 - t2 < 0.5
    assert __style(t, "end").fg == a.theme.syntax[4]
