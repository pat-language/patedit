"""patedit.treesit: the highlighting's C functions (native/hl.c over
tree-sitter), on the client's side: they parse the open documents'
working copies."""

extern "C":
    fn pe_hl_parse(doc: int, lang: str, src: str) -> int
    fn pe_hl_drop(doc: int)
    fn pe_hl_lines(doc: int, first: int, last: int) -> str

def hl_parse(doc: int, lang: str, src: str) -> bool:
    """Parse a document for highlighting.

    doc: the document's id.
    lang: "rust" or "python".
    src: its text.
    returns: whether the language has a parser.
    """
    var r = 0
    unsafe:
        r = pe_hl_parse(doc, lang, src)
    return r == 1

def hl_drop(doc: int):
    """Drop a document's parse.

    doc: the document's id.
    """
    unsafe:
        pe_hl_drop(doc)

def hl_lines(doc: int, first: int, last: int) -> list[str]:
    """The highlight spans of some lines.

    doc: the document's id.
    first: the first line.
    last: the line after the last.
    returns: a text per line: spans `start,end,class` separated by
    spaces.
    """
    var s = ""
    unsafe:
        s = pe_hl_lines(doc, first, last)
    return s.split("\n")
