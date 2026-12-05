"""patedit.search: a search across the project's files, on a task of the
pool, so the editor's loop never waits for it.

The editor gives the files the tree lists (the watcher's walk: the same
ignore rules) and the query; the task reads them one by one in that
order, skips binary files (a NUL byte, or not UTF-8) and files over
`FILE_MAX` bytes, and adds each file's matching lines at once, waking the
loop at most every `WAKE_S` seconds (and every `PROGRESS_S` seconds while
nothing is found, for the progress shown). A new search ends the one in
progress (a generation number the task checks before each file). The
matching lines stop at `HITS_MAX`.
"""

from std.fs import read_file, file_size
from native import wake
from matcher import Matcher, matcher

# files larger than this are not searched (the watcher keeps baselines up
# to the same size)
FILE_MAX = 2000000

# the matching lines listed at most: the search stops there
HITS_MAX = 2000

# a line's text is kept up to this many bytes (the sidebar shows less)
LINE_MAX = 400

# the loop is woken at most this often while results arrive
WAKE_S = 0.03

# and at least this often while none do (the progress shown)
PROGRESS_S = 0.25

@clone
class Hit:
    """A line holding matches.

    path: the file's relative path.
    line: the line's index, from 0.
    text: the line (its tabs made spaces, cut at `LINE_MAX` bytes).
    spans: each match's start and end offsets in `text` (those past the
        cut left out).
    count: how many matches the line holds (all of them).
    """
    path: str
    line: int
    text: str
    spans: list[(int, int)]
    count: int

@clone
class SearchState:
    """A search's progress, shared by its task and the editor.

    gen: the search's generation (a newer search replaces it).
    query: its query.
    hits: the matching lines found so far, file after file.
    files: how many files the search covers.
    searched: how many it has read so far.
    skipped: how many it left out (binary, too large, unreadable).
    matches: how many matches the hits hold.
    done: whether it ended (every file read, or the cap reached).
    capped: whether it stopped at `HITS_MAX` lines.
    seconds: how long it took (when done).
    """
    gen: int = 0
    query: str = ""
    hits: list[Hit] = []
    files: int = 0
    searched: int = 0
    skipped: int = 0
    matches: int = 0
    done: bool = true
    capped: bool = false
    seconds: float = 0.0

var __state: Arc[Mutex[SearchState]] = Arc(Mutex(SearchState()))
var __gen = Atomic(0)

def __cut(s: str, n: int) -> str:
    """A text cut at most `n` bytes, on a character's start.

    s: the text.
    n: the bytes kept at most.
    returns: the text cut.
    """
    if s.byte_len() <= n:
        return s
    var k = n
    while k > 0 and s.byte(k) & 192 == 128:
        k -= 1
    return s.byte_slice(0, k)

def search_text(path: str, text: str, m: Matcher, limit: int) -> list[Hit]:
    """The lines of a text holding matches.

    path: the file's relative path (kept in each hit).
    text: the text.
    m: what to match.
    limit: the most lines returned.
    returns: the hits, in line order.
    """
    var out: list[Hit] = []
    if m.empty():
        return out
    var hay = m.hay(text)
    var n = hay.byte_len()
    var line = 0
    var pos = 0
    var r = m.find_in(hay, 0)
    while r[0] >= 0 and len(out) < limit:
        # the line holding the match: count the line breaks before it
        var nl = hay.find_from("\n", pos)
        while nl >= 0 and nl < r[0]:
            line += 1
            pos = nl + 1
            nl = hay.find_from("\n", pos)
        var end = nl if nl >= 0 else n
        var raw = text.byte_slice(pos, end)
        if raw.ends_with("\r"):
            raw = raw.byte_slice(0, raw.byte_len() - 1)
        var shown = __cut(raw, LINE_MAX).replace("\t", " ")
        var spans: list[(int, int)] = []
        var count = 0
        # every match of the line (they do not overlap)
        while r[0] >= 0 and r[0] < end:
            count += 1
            var a = r[0] - pos
            var b = min(r[1] - pos, shown.byte_len())
            if a < shown.byte_len():
                spans.append((a, b))
            r = m.find_in(hay, max(r[1], r[0] + 1))
        out.append(Hit(path, line, shown, spans, count))
        if nl < 0:
            break
        line += 1
        pos = nl + 1
    return out

def __read(abs: str) -> Option[str]:
    """A file's text when it is searched: not over `FILE_MAX` bytes, UTF-8,
    no NUL byte.

    abs: its absolute path.
    returns: its text, None when it is left out.
    """
    if file_size(abs).unwrap_or(FILE_MAX + 1) > FILE_MAX:
        return None
    match read_file(abs):
        case Ok(s):
            if s.find("\0") >= 0:
                return None
            return Some(s)
        case Err(e):
            return None

def __run(
    st: Arc[Mutex[SearchState]],
    gen: Atomic,
    my: int,
    root: str,
    files: list[str],
    query: str,
):
    """The search's task: each file in turn, its hits added at once.

    st: the shared progress.
    gen: the current generation (another than `my`: stop).
    my: this search's generation.
    root: the project's directory.
    files: the files' relative paths.
    query: the query.
    """
    var t0 = perf_counter()
    var m = matcher(query)
    var woke = t0
    var found = 0
    for f in files:
        if gen.load() != my:
            return
        var hits: list[Hit] = []
        var skip = false
        match __read(root + "/" + f):
            case Some(text):
                hits = search_text(f, text, m, HITS_MAX - found)
            case None:
                skip = true
        var news = len(hits) > 0
        var full = false
        if true:
            var g = st.lock()
            if g.gen != my:
                return
            g.searched += 1
            if skip:
                g.skipped += 1
            for h in hits:
                g.matches += h.count
            g.hits.extend(move hits)
            found = len(g.hits)
            if found >= HITS_MAX:
                g.capped = true
                g.done = true
                g.seconds = perf_counter() - t0
                full = true
        if full:
            wake()
            return
        var now = perf_counter()
        if (news and now - woke >= WAKE_S) or now - woke >= PROGRESS_S:
            woke = now
            wake()
    if true:
        var g = st.lock()
        if g.gen != my:
            return
        g.done = true
        g.seconds = perf_counter() - t0
    wake()

def search_start(root: str, files: list[str], query: str) -> int:
    """Start a search, ending the one in progress.

    root: the project's directory (absolute).
    files: the files to search (relative paths, in the order listed).
    query: the query ("" ends the search in progress and starts none).
    returns: the new search's generation.
    """
    var my = __gen.add(1) + 1
    if true:
        var g = __state.lock()
        var s = SearchState()
        s.gen = my
        s.query = query
        s.files = len(files)
        s.done = query == ""
        g.set(s)
    if query != "":
        (spawn __run(__state.clone(), __gen.clone(), my, root, files, query)).detach()
    return my

def search_stop():
    """End the search in progress (before the program ends: the pool waits
    for its tasks)."""
    __gen.add(1)

def search_poll(gen: int, have: int) -> SearchState:
    """A search's progress and the hits found since the last look.

    gen: the search's generation.
    have: how many of its hits the caller has.
    returns: the progress, its `hits` the new ones only (none when the
        search is not `gen`: a newer one replaced it, its `gen` says so).
    """
    var g = __state.lock()
    var s = SearchState()
    s.gen = g.gen
    s.query = g.query
    s.files = g.files
    s.searched = g.searched
    s.skipped = g.skipped
    s.matches = g.matches
    s.done = g.done
    s.capped = g.capped
    s.seconds = g.seconds
    if g.gen == gen:
        for k in range(have, len(g.hits)):
            s.hits.append(g.hits[k].clone())
    return s
