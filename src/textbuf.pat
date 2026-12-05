"""patedit.textbuf: a document's text as a two-level rope of lines.

The lines (without their line breaks) are kept in chunks of at most
`CHUNK * 2` lines, with the index of each chunk's first line: reading a
line is a binary search over the chunks, and an edit rebuilds only the
chunks it touches (a few hundred lines), whatever the file's size. A
10 MB file of 200 000 lines is 800 chunks.
"""

CHUNK = 256

class TextBuf:
    """The lines of a text.

    chunks: the lines, cut in chunks (never empty: an empty text is one
    empty line).
    starts: the index of each chunk's first line.
    total: the number of lines.
    """
    chunks: list[list[str]] = []
    starts: list[int] = []
    total: int = 0

    def line_count(self) -> int:
        """The number of lines (an empty text has one).

        returns: the count.
        """
        return self.total

    def __chunk_of(self, i: int) -> int:
        """The chunk holding a line.

        i: the line's index (0 to total - 1).
        returns: the chunk's index.
        """
        var lo = 0
        var hi = len(self.starts) - 1
        while lo < hi:
            var mid = (lo + hi + 1) / 2
            if self.starts[mid] <= i:
                lo = mid
            else:
                hi = mid - 1
        return lo

    def line(self, i: int) -> str:
        """A line's text, without its line break.

        i: the line's index ("" beyond the last).
        returns: the text.
        """
        if i < 0 or i >= self.total:
            return ""
        var c = self.__chunk_of(i)
        return self.chunks[c][i - self.starts[c]]

    def set_line(var self, i: int, s: str):
        """Replace a line's text.

        i: the line's index.
        s: the new text (no line break).
        """
        if i < 0 or i >= self.total:
            return
        var c = self.__chunk_of(i)
        self.chunks[c][i - self.starts[c]] = s

    def lines(self, a: int, b: int) -> list[str]:
        """Some lines' texts.

        a: the first line.
        b: the line after the last.
        returns: the texts.
        """
        var out: list[str] = []
        var i = max(0, a)
        var end = min(b, self.total)
        while i < end:
            var c = self.__chunk_of(i)
            var off = i - self.starts[c]
            var ch = self.chunks[c]
            while off < len(ch) and i < end:
                out.append(ch[off])
                off += 1
                i += 1
        return out

    def all_lines(self) -> list[str]:
        """Every line's text.

        returns: the texts.
        """
        var out: list[str] = []
        for ch in self.chunks:
            for l in ch:
                out.append(l)
        return out

    def text(self) -> str:
        """The whole text, lines joined by line feeds.

        returns: the text.
        """
        return "\n".join(self.all_lines())

    def byte_len(self) -> int:
        """The text's length in bytes (line feeds counted).

        returns: the length.
        """
        var n = self.total - 1
        for ch in self.chunks:
            for l in ch:
                n += l.byte_len()
        return n

    def __reindex(var self):
        """Recompute the chunks' first lines and the line count."""
        self.starts = []
        var n = 0
        for ch in self.chunks:
            self.starts.append(n)
            n += len(ch)
        self.total = n

    def replace_lines(var self, a: int, b: int, new: list[str]):
        """Replace lines a to b (excluded) by other lines.

        a: the first line replaced.
        b: the line after the last replaced (a == b: insert before a).
        new: the lines put in their place.
        """
        var a2 = max(0, min(a, self.total))
        var b2 = max(a2, min(b, self.total))
        var ca = self.__chunk_of(a2) if a2 < self.total else len(self.chunks) - 1
        var cb = self.__chunk_of(b2 - 1) if b2 > a2 else ca
        if b2 == a2 and a2 == self.total:
            ca = len(self.chunks) - 1
            cb = ca
        # the lines of chunks ca..cb with the replacement made
        var first = self.starts[ca]
        var merged: list[str] = []
        var i = first
        for c in range(ca, cb + 1):
            for l in self.chunks[c]:
                if i == a2:
                    for x in new:
                        merged.append(x)
                if i < a2 or i >= b2:
                    merged.append(l)
                i += 1
        if i == a2:
            for x in new:
                merged.append(x)
        if cb == ca and len(merged) <= CHUNK * 2 and len(merged) > 0:
            self.chunks[ca] = merged
            self.__reindex()
            return
        # cut into chunks, rebuild the chunk list around them
        var pieces: list[list[str]] = []
        var cur: list[str] = []
        for l in merged:
            cur.append(l)
            if len(cur) == CHUNK:
                pieces.append(cur)
                cur = []
        if len(cur) > 0 or len(pieces) == 0:
            pieces.append(cur)
        var rev: list[list[str]] = []
        while len(self.chunks) > 0:
            match self.chunks.pop():
                case Some(ch):
                    rev.append(ch)
                case None:
                    pass
        var k = 0
        var out: list[list[str]] = []
        while len(rev) > 0:
            match rev.pop():
                case Some(ch):
                    if k < ca or k > cb:
                        out.append(ch)
                    elif k == ca:
                        for p in move pieces:
                            if len(p) > 0:
                                out.append(p)
                        pieces = []
                case None:
                    pass
            k += 1
        if len(out) == 0:
            out.append([""])
        self.chunks = out
        self.__reindex()
        if self.total == 0:
            self.chunks = [[""]]
            self.__reindex()

def text_buf(text: str) -> TextBuf:
    """A rope of a text's lines (split at line feeds).

    text: the text (CR LF line breaks are the caller's to strip).
    returns: the rope.
    """
    var b = TextBuf()
    var cur: list[str] = []
    for l in text.split("\n"):
        cur.append(l)
        if len(cur) == CHUNK:
            b.chunks.append(cur)
            cur = []
    if len(cur) > 0 or len(b.chunks) == 0:
        b.chunks.append(cur)
    b.__reindex()
    return b
