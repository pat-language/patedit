"""The project search timed on the trees given, for each query: the
time to the first matching lines and to the end of the search (every
file read, or the list's cap reached), the best of 3 runs after one that
warms the file system's cache, in milliseconds. The files are those the
tree lists (the watcher's walk).

    cd bench && pat run search.pat ~/src/pat -- def some_rare_word
"""

from std.process import argv
from patedit.watcher import walk
from patedit.search import search_start, search_poll

def __once(root: str, files: list[str], query: str) -> (float, float, int, int, bool):
    """One search, polled every half millisecond.

    root: the tree.
    files: its files.
    query: the query.
    returns: the seconds to the first hit (-1 for none), to the end, the
        lines and matches found, whether the cap was reached.
    """
    var t0 = perf_counter()
    var gen = search_start(root, files, query)
    var first = -1.0
    var have = 0
    while true:
        var s = search_poll(gen, have)
        have += len(s.hits)
        if have > 0 and first < 0.0:
            first = perf_counter() - t0
        if s.done:
            return (first, perf_counter() - t0, have, s.matches, s.capped)
        block_on(sleep(0.0005))

def main():
    """Time each query on each tree."""
    var args = argv()
    var roots: list[str] = []
    var queries: list[str] = []
    var after = false
    for a in args:
        if a == "--":
            after = true
        elif after:
            queries.append(a)
        else:
            roots.append(a)
    for root in roots:
        var fs, empty = walk(root)
        var files = fs.keys()
        files.sort()
        print(f"{root}: {len(files)} files")
        for q in queries:
            __once(root, files, q)
            var best_first = 1e9
            var best_end = 1e9
            var r = __once(root, files, q)
            for i in range(3):
                r = __once(root, files, q)
                if r[0] >= 0.0 and r[0] < best_first:
                    best_first = r[0]
                if r[1] < best_end:
                    best_end = r[1]
            var fst = f"{best_first * 1000.0:.1f} ms" if best_first < 1e8 else "none"
            var cap = " (capped)" if r[4] else ""
            print(
                f"  {q}: {r[2]} lines, {r[3]} matches{cap}; first {fst}, end {best_end * 1000.0:.1f} ms",
            )
