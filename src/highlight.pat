"""patedit.highlight: syntax colors.

Rust and Python files are parsed by tree-sitter in the native library
(the grammars' own highlight queries); pat files, and Rust or Python
files too large to parse at each change, go through a lexer here: line
by line, with the state a line leaves (inside a triple-quoted string, a
block comment) carried to the next.

A span is (start byte, end byte, class); the classes are numbered as
the native library numbers tree-sitter's captures; a theme gives each
its style (theme.pat).
"""


KEYWORD = 1
STRING = 2
COMMENT = 3
CONSTANT = 4
FUNCTION = 5
TYPE = 6
OPERATOR = 7
BUILTIN = 8
ATTRIBUTE = 9
PROPERTY = 10
PUNCT = 11
# a diff's lines
ADDED = 12
REMOVED = 13
HUNK = 14
# Markdown (the native library's tree-sitter captures)
HEADING = 15
EMPHASIS = 16
STRONG = 17
URI = 18
REFERENCE = 19
CODE = 20
# a CSV or TSV column: COLUMN + its index modulo COLUMNS
COLUMN = 21
COLUMNS = 8

# lexer states at a line's start
private NORMAL = 0
private TRIPLE_DQ = 1
private TRIPLE_SQ = 2
private BLOCK_COMMENT = 3

private PAT_KEYWORDS = "and as assert async await break case continue def del elif else enum except export extern finally fn for from if import in lambda match move mut not operator or own panic pass private raise ref return spawn class throws trait try unsafe var while with yield type"
private PY_KEYWORDS = "and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return try while with yield"
private RUST_KEYWORDS = "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return static struct super trait type unsafe use where while"
private PAT_CONSTANTS = "true false none None Some Ok Err self"
private PY_CONSTANTS = "True False None self cls"
private RUST_CONSTANTS = "true false self Self Some None Ok Err"

def lang_of(path: str) -> str:
    """A file's language, by its extension.

    path: the file's path.
    returns: "pat", "rust", "python", "markdown", "toml", "yaml", "csv",
    "tsv", "diff" (a git diff view's name starts with `git:`), or "" for
    none known.
    """
    if path.starts_with("git:") or path.ends_with(".diff") or path.ends_with(".patch"):
        return "diff"
    var parts = path.split("/")
    var base = parts[len(parts) - 1]
    var low = base.lower()
    if low.ends_with(".md") or low.ends_with(".markdown"):
        return "markdown"
    if low.ends_with(".toml") or base == "Cargo.lock" or base == "Pipfile" or base == "uv.lock" or base == "poetry.lock":
        return "toml"
    if low.ends_with(".yaml") or low.ends_with(".yml") or base == ".clang-format" or base == ".clang-tidy" or base == ".clangd":
        return "yaml"
    if low.ends_with(".csv"):
        return "csv"
    if low.ends_with(".tsv") or low.ends_with(".tab"):
        return "tsv"
    if path.ends_with(".pat"):
        return "pat"
    if path.ends_with(".rs"):
        return "rust"
    if path.ends_with(".py") or path.ends_with(".pyi"):
        return "python"
    return ""

def comment_prefix(lang: str) -> str:
    """A language's line comment.

    lang: the language.
    returns: "#", "//", or "" for none.
    """
    match lang:
        case "rust":
            return "//"
        case "pat":
            return "#"
        case "python":
            return "#"
        case "toml":
            return "#"
        case "yaml":
            return "#"
        case _:
            return ""

class Lexer:
    """A line lexer for a language.

    lang: "pat", "python", "rust", "diff" (a line's class by its first
    character), "csv" or "tsv" (a field's class by its column).
    keywords: its keywords.
    constants: its constant names.
    """
    lang: str
    keywords: set[str] = set()
    constants: set[str] = set()

    def lex(self, s: str, state: int) -> (list[(int, int, int)], int):
        """A line's spans, from the state the line before left.

        s: the line.
        state: the state at its start.
        returns: the spans, and the state at its end.
        """
        var out: list[(int, int, int)] = []
        var n = s.byte_len()
        if self.lang == "csv" or self.lang == "tsv":
            return self.__lex_columns(s, state)
        if self.lang == "diff":
            if s.starts_with("@@"):
                out.append((0, n, HUNK))
            elif s.starts_with("+"):
                out.append((0, n, ADDED))
            elif s.starts_with("-"):
                out.append((0, n, REMOVED))
            return (out, state)
        var i = 0
        var st = state
        var rust = self.lang == "rust"
        if st == TRIPLE_DQ or st == TRIPLE_SQ:
            var q = "\"\"\"" if st == TRIPLE_DQ else "'''"
            var e = s.find(q)
            if e < 0:
                out.append((0, n, STRING))
                return (out, st)
            out.append((0, e + 3, STRING))
            i = e + 3
            st = NORMAL
        elif st == BLOCK_COMMENT:
            var e = s.find("*/")
            if e < 0:
                out.append((0, n, COMMENT))
                return (out, st)
            out.append((0, e + 2, COMMENT))
            i = e + 2
            st = NORMAL
        var prev_word = ""
        while i < n:
            var c = s.byte(i)
            # comments
            if (c == 35 and not rust) or (rust and c == 47 and i + 1 < n and s.byte(i + 1) == 47):
                out.append((i, n, COMMENT))
                return (out, st)
            if rust and c == 47 and i + 1 < n and s.byte(i + 1) == 42:
                var e = s.find_from("*/", i + 2)
                if e < 0:
                    out.append((i, n, COMMENT))
                    return (out, BLOCK_COMMENT)
                out.append((i, e + 2, COMMENT))
                i = e + 2
                continue
            # strings
            if c == 34 or (c == 39 and not rust):
                var q = "\"" if c == 34 else "'"
                if not rust and i + 2 < n and s.byte(i + 1) == c and s.byte(i + 2) == c:
                    var tq = q + q + q
                    var e = s.find_from(tq, i + 3)
                    if e < 0:
                        out.append((i, n, STRING))
                        return (out, TRIPLE_DQ if c == 34 else TRIPLE_SQ)
                    out.append((i, e + 3, STRING))
                    i = e + 3
                    continue
                var j = i + 1
                while j < n and s.byte(j) != c:
                    if s.byte(j) == 92:
                        j += 1
                    j += 1
                var end = min(n, j + 1)
                out.append((i, end, STRING))
                i = end
                continue
            if rust and c == 39:
                # a char literal, or a lifetime
                if i + 2 < n and s.byte(i + 2) == 39:
                    out.append((i, i + 3, STRING))
                    i += 3
                    continue
                if i + 3 < n and s.byte(i + 1) == 92:
                    var e = s.find_from("'", i + 2)
                    if e > 0:
                        out.append((i, e + 1, STRING))
                        i = e + 1
                        continue
                var j = i + 1
                while j < n and __ident_byte(s.byte(j)):
                    j += 1
                out.append((i, j, ATTRIBUTE))
                i = j
                continue
            # numbers
            if c >= 48 and c <= 57:
                var j = i + 1
                while j < n and (__ident_byte(s.byte(j)) or s.byte(j) == 46):
                    if s.byte(j) == 46 and j + 1 < n and s.byte(j + 1) == 46:
                        break
                    j += 1
                out.append((i, j, CONSTANT))
                i = j
                continue
            # decorators and attributes
            if c == 64 and not rust:
                var j = i + 1
                while j < n and __ident_byte(s.byte(j)):
                    j += 1
                out.append((i, j, ATTRIBUTE))
                i = j
                continue
            if rust and c == 35 and i + 1 < n and (s.byte(i + 1) == 91 or s.byte(i + 1) == 33):
                var e = s.find_from("]", i)
                var end = n if e < 0 else e + 1
                out.append((i, end, ATTRIBUTE))
                i = end
                continue
            # words
            if __ident_byte(c) and not (c >= 48 and c <= 57):
                var j = i + 1
                while j < n and __ident_byte(s.byte(j)):
                    j += 1
                var w = s.byte_slice(i, j)
                # a string prefix: f"...", r"...", b"..."
                if j < n and (s.byte(j) == 34 or (s.byte(j) == 39 and not rust)) and (w == "f" or w == "r" or w == "b" or w == "rb" or w == "br" or w == "fr" or w == "rf"):
                    i = j
                    continue
                var cls = 0
                if self.keywords.contains(w):
                    cls = KEYWORD
                elif self.constants.contains(w):
                    cls = CONSTANT if w != "self" and w != "Self" and w != "cls" else BUILTIN
                elif prev_word == "def" or prev_word == "fn":
                    cls = FUNCTION
                elif prev_word == "class" or prev_word == "struct" or prev_word == "enum" or prev_word == "trait":
                    cls = TYPE
                elif j < n and s.byte(j) == 40:
                    cls = FUNCTION
                elif rust and j < n and s.byte(j) == 33:
                    cls = FUNCTION
                elif c >= 65 and c <= 90:
                    cls = TYPE
                if cls != 0:
                    out.append((i, j, cls))
                prev_word = w
                i = j
                continue
            if c != 32 and c != 9:
                prev_word = ""
            i += 1
        return (out, st)

    def __lex_columns(self, s: str, state: int) -> (list[(int, int, int)], int):
        """A CSV or TSV line's fields, each in its column's class. A TSV
        field ends at a tab; a CSV field at a comma outside double quotes
        (RFC 4180: a quoted field may hold commas, doubled quotes and line
        breaks). The state is the column times two, plus one inside a
        quoted field that goes on to the next line.

        s: the line.
        state: the state at its start (0: a new record).
        returns: the spans, and the state at its end.
        """
        var out: list[(int, int, int)] = []
        var n = s.byte_len()
        var col = state / 2
        var quoted = state % 2 == 1
        var tsv = self.lang == "tsv"
        var start = 0
        var i = 0
        while i < n:
            var c = s.byte(i)
            if quoted:
                if c == 34:
                    if i + 1 < n and s.byte(i + 1) == 34:
                        i += 2
                        continue
                    quoted = false
                i += 1
                continue
            if (tsv and c == 9) or (not tsv and c == 44):
                if i > start:
                    out.append((start, i, COLUMN + col % COLUMNS))
                col += 1
                start = i + 1
            elif c == 34 and not tsv and i == start:
                quoted = true
            i += 1
        if n > start:
            out.append((start, n, COLUMN + col % COLUMNS))
        if quoted:
            return (out, col * 2 + 1)
        return (out, 0)

def __ident_byte(b: uint8) -> bool:
    """Whether a byte can be part of an identifier (every byte of a
    character beyond ASCII can).

    b: the byte.
    returns: true for letters, digits, `_` and non-ASCII bytes.
    """
    return (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or (b >= 48 and b <= 57) or b == 95 or b >= 128

def lexer_for(lang: str) -> Lexer:
    """The lexer of a language.

    lang: "pat", "python" or "rust".
    returns: the lexer.
    """
    var l = Lexer(lang)
    var kw = PAT_KEYWORDS
    var cs = PAT_CONSTANTS
    if lang == "python":
        kw = PY_KEYWORDS
        cs = PY_CONSTANTS
    elif lang == "rust":
        kw = RUST_KEYWORDS
        cs = RUST_CONSTANTS
    for w in kw.split(" "):
        l.keywords.add(w)
    for w in cs.split(" "):
        l.constants.add(w)
    return l

def parse_spans(line: str) -> list[(int, int, int)]:
    """The native library's spans of a line (`start,end,class` separated
    by spaces).

    line: the text.
    returns: the spans.
    """
    var out: list[(int, int, int)] = []
    if line == "":
        return out
    for part in line.split(" "):
        var f = part.split(",")
        if len(f) == 3:
            out.append(
                (f[0].parse_int().unwrap_or(0), f[1].parse_int().unwrap_or(0), f[2].parse_int().unwrap_or(0)),
            )
    return out
