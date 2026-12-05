"""patedit.matcher: what a search query matches, one rule for the find
bar, its replace and the project search: plain text, and a query
without capitals ignores case (ASCII letters; `str.lower` leaves other
characters as they are, so offsets in the folded text are the line's).

`matcher` is the one place the rule is chosen: an option (regular
expressions, whole words, case) is added there, and every user of
`Matcher` follows.
"""

@clone
class Matcher:
    """A query made ready to match.

    query: the query as typed.
    needle: the text looked for (lowered when the case is ignored).
    fold: whether the case is ignored.
    """
    query: str
    needle: str
    fold: bool

    def empty(self) -> bool:
        """Whether the query matches nothing (it is empty).

        returns: true when it is.
        """
        return self.needle == ""

    def hay(self, s: str) -> str:
        """A text as the matcher compares it (lowered when the case is
        ignored; the same byte offsets).

        s: the text.
        returns: the text compared.
        """
        return s.lower() if self.fold else s

    def find_in(self, hay: str, start: int) -> (int, int):
        """The first match at or after an offset in a text already made
        ready by `hay`.

        hay: the text, from `hay`.
        start: the byte offset to look from.
        returns: the match's start and end offsets, (-1, -1) for none.
        """
        if self.needle == "":
            return (-1, -1)
        var i = hay.find_from(self.needle, start)
        if i < 0:
            return (-1, -1)
        return (i, i + self.needle.byte_len())

    def find(self, s: str, start: int) -> (int, int):
        """The first match at or after an offset in a line.

        s: the line.
        start: the byte offset to look from.
        returns: the match's start and end offsets, (-1, -1) for none.
        """
        return self.find_in(self.hay(s), start)

    def spans(self, s: str, limit: int) -> list[(int, int)]:
        """The matches in a line, left to right, not overlapping.

        s: the line.
        limit: the most returned.
        returns: each match's start and end offsets.
        """
        var out: list[(int, int)] = []
        if self.needle == "":
            return out
        var h = self.hay(s)
        var m = self.find_in(h, 0)
        while m[0] >= 0 and len(out) < limit:
            var a = m[0]
            var b = m[1]
            out.append((a, b))
            m = self.find_in(h, max(b, a + 1))
        return out

    def matches_at(self, s: str, a: int, b: int) -> bool:
        """Whether a part of a line is a match (the find bar's selection,
        before a replace).

        s: the line.
        a: the part's start offset.
        b: its end offset.
        returns: true when a match starts at `a` and ends at `b`.
        """
        if self.needle == "" or a < 0 or b > s.byte_len() or a > b:
            return false
        var m = self.find(s, a)
        return m[0] == a and m[1] == b

def matcher(query: str) -> Matcher:
    """The matcher of a query: plain text; a query without capitals
    ignores case.

    query: the query (one line).
    returns: the matcher.
    """
    var fold = query.lower() == query
    return Matcher(query, query.lower() if fold else query, fold)
