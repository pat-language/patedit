"""patedit.watcher: the project's files, scanned every second on a task of
the pool (less often on a tree whose scan is slow): the changes since the last scan as events (`A path`, `M path`,
`D path`, and `R .` when an empty directory was made or removed), the
files and empty directories for the tree, and each file's text as first
seen (the "before" of its first change). The walk leaves out what the
ignore files do (patedit.ignore), `.git`, `.patedit` and `.DS_Store`,
and does not follow symbolic links."""

from std.fs import list_dir, lstat, read_bytes
from std.crypto import decode_utf8
from ignore import Rule, ignored, dir_rules_in, root_rules
from native import wake

# the pause between scans is at least this many times the last scan's
# duration: on a large tree the scans take at most a fifth of a core
SCAN_PAUSE_FACTOR = 4

# a baseline is kept for text files up to 2 MB, 256 MB in all
BASELINE_FILE_MAX = 2000000
BASELINE_TOTAL_MAX = 256000000

class WatchState:
    """What the scans found, shared by the scanning task and the editor.

    root: the project's directory ("" before the first start).
    files: each file's relative path and its `mtime_ns size`.
    events: the changes not yet taken.
    names: the files' relative paths, sorted.
    dirs: the empty directories' relative paths, sorted.
    scanned: whether a first scan was made.
    baseline: each file's text as first seen, until the editor takes it.
    consumed: the files whose baseline was taken (or asked for).
    """
    root: str
    files: dict[str, str]
    events: list[str]
    names: list[str]
    dirs: list[str]
    scanned: bool
    baseline: dict[str, str]
    consumed: set[str]

def __fresh(root: str) -> WatchState:
    """A state before any scan.

    root: the project's directory.
    returns: it.
    """
    var files: dict[str, str] = {}
    var events: list[str] = []
    var names: list[str] = []
    var dirs: list[str] = []
    var baseline: dict[str, str] = {}
    var consumed: set[str] = set()
    return WatchState(root, files, events, names, dirs, false, baseline, consumed)

var __state: Arc[Mutex[WatchState]] = Arc(Mutex(__fresh("")))
var __stop = Atomic(0)
var __started = Atomic(0)

def __walk_dir(
    abs: str,
    rel: str,
    rules: var list[Rule],
    files: var dict[str, str],
    empty: var list[str],
) -> int:
    """Walk a directory: its files' state into `files`, its empty
    directories into `empty`.

    abs: its absolute path.
    rel: its path from the root ("" for the root).
    rules: the ignore rules that apply above it (and in it, for the
        root); its own ignore files' are added while it is walked.
    files: the files found so far.
    empty: the empty directories found so far.
    returns: how many of its entries the walk keeps (0: it is empty).
    """
    var names: list[str] = []
    match list_dir(abs):
        case Ok(ns):
            names = ns
        case Err(e):
            return 0
    var n0 = len(rules)
    if rel != "":
        rules.extend(dir_rules_in(abs, names))
    var kept = 0
    for n in names:
        if n == ".git" or n == ".patedit" or n == ".DS_Store":
            continue
        var p = abs + "/" + n
        var r = n if rel == "" else rel + "/" + n
        # one system call for the kind, the size and the time
        var kind = "other"
        var size = 0
        var mt = 0
        match lstat(p):
            case Ok(st):
                kind = st[0]
                size = st[1]
                mt = st[2]
            case Err(e):
                continue
        if kind == "link":
            if not ignored(rules, p, false):
                kept += 1
            continue
        if kind == "dir":
            if ignored(rules, p, true):
                continue
            kept += 1
            if __walk_dir(p, r, rules, files, empty) == 0:
                empty.append(r)
            continue
        if ignored(rules, p, false):
            continue
        kept += 1
        if kind == "file":
            files[r] = f"{mt} {size}"
    while len(rules) > n0:
        rules.pop()
    return kept

def walk(root: str) -> tuple[dict[str, str], list[str]]:
    """Walk a project.

    root: its directory (absolute).
    returns: its files (relative path to `mtime_ns size`) and its empty
        directories (relative paths, sorted).
    """
    var rules = root_rules(root)
    var files: dict[str, str] = {}
    var empty: list[str] = []
    __walk_dir(root, "", rules, files, empty)
    empty.sort()
    return (files, empty)

def __root_of(st: Arc[Mutex[WatchState]]) -> str:
    """The project's directory.

    st: the state.
    returns: its root.
    """
    var g = st.lock()
    return g.root

def __scan_once(st: Arc[Mutex[WatchState]]) -> bool:
    """One scan: the changes since the last one appended as events.

    st: the state.
    returns: whether anything changed.
    """
    var root = __root_of(st)
    if root == "":
        return false
    var now, dirs = walk(root)
    var g = st.lock()
    var changed = false
    if g.scanned and dirs != g.dirs:
        g.events.append("R .")
        changed = true
    g.dirs = move dirs
    if g.scanned:
        var evs: list[str] = []
        for p in now.keys():
            match g.files.get(p):
                case None:
                    evs.append("A " + p)
                    if not g.consumed.contains(p):
                        g.baseline[p] = ""
                case Some(old):
                    if old != now[p]:
                        evs.append("M " + p)
        for p in g.files.keys():
            if not now.contains(p):
                evs.append("D " + p)
        evs.sort()
        var added_or_removed = false
        for e in evs:
            if not e.starts_with("M"):
                added_or_removed = true
        changed = changed or len(evs) > 0
        g.events.extend(move evs)
        if added_or_removed:
            var l = now.keys()
            l.sort()
            g.names = move l
    else:
        var l = now.keys()
        l.sort()
        g.names = move l
        g.scanned = true
    g.files = move now
    return changed

def __fill_baselines(st: Arc[Mutex[WatchState]]):
    """Read the text of every file not yet kept as a baseline (text files
    up to 2 MB, 256 MB in all).

    st: the state.
    """
    var root = ""
    var todo: list[tuple[str, int]] = []
    var total = 0
    if true:
        var g = st.lock()
        root = g.root
        for p in g.files.keys():
            if not g.baseline.contains(p) and not g.consumed.contains(p):
                var size = g.files[p].split(" ")[1].parse_int().unwrap_or(0)
                todo.append((p, size))
        for t in g.baseline.values():
            total += t.byte_len()
    for item in todo:
        var p = item[0]
        if item[1] > BASELINE_FILE_MAX or total > BASELINE_TOTAL_MAX:
            continue
        match read_bytes(root + "/" + p):
            case Ok(b):
                if b.contains(uint8(0)):
                    continue
                try:
                    var text = decode_utf8(b)
                    total += text.byte_len()
                    var g = st.lock()
                    if not g.consumed.contains(p) and not g.baseline.contains(p):
                        g.baseline[p] = text
                except ValueError:
                    pass
            case Err(e):
                pass

def scan_pause(ms: int, scan_ms: int) -> int:
    """The pause before the next scan: the interval, longer after a slow
    scan (SCAN_PAUSE_FACTOR times its duration).

    ms: the interval asked for.
    scan_ms: how long the last scan took.
    returns: the pause, in milliseconds.
    """
    return max(ms, SCAN_PAUSE_FACTOR * scan_ms)

def __run(st: Arc[Mutex[WatchState]], stop: Atomic, ms: int, first_ms: int):
    """The scanning task: the baselines, then scans until stopped, the
    editor woken when something changed; the pause between two scans is
    `ms`, longer after a slow scan (scan_pause).

    st: the state.
    stop: set to 1 to end the task.
    ms: the interval asked for.
    first_ms: how long the first scan took.
    """
    __fill_baselines(st)
    var pause = scan_pause(ms, first_ms)
    while stop.load() == 0:
        var waited = 0
        while waited < pause and stop.load() == 0:
            block_on(sleep(0.05))
            waited += 50
        if stop.load() != 0:
            return
        var t0 = perf_counter()
        var changed = __scan_once(st)
        pause = scan_pause(ms, int((perf_counter() - t0) * 1000.0))
        if changed:
            wake()

def watch_start(root: str, interval_ms: int):
    """Watch a project: a first scan now, then one every `interval_ms` on a
    task of the pool, or less often when a scan is slow (scan_pause; 0:
    no task, `watch_scan` scans).

    root: its directory (absolute).
    interval_ms: the time between scans.
    """
    if true:
        var g = __state.lock()
        g.set(__fresh(root))
    var t0 = perf_counter()
    __scan_once(__state)
    var first_ms = int((perf_counter() - t0) * 1000.0)
    if interval_ms > 0:
        if __started.compare_exchange(0, 1):
            (spawn __run(__state.clone(), __stop.clone(), interval_ms, first_ms)).detach()
    else:
        __fill_baselines(__state)

def watch_stop():
    """End the scanning task (before the program ends: the pool waits for
    its tasks)."""
    __stop.store(1)

def watch_scan():
    """Scan the project's files now (the tests; a forced refresh)."""
    if __scan_once(__state):
        wake()

def watch_events() -> list[str]:
    """The changes seen since the last call.

    returns: the events, `A path`, `M path` or `D path`, and `R .` when
        an empty directory was made or removed.
    """
    var g = __state.lock()
    var evs = g.events.clone()
    g.events.clear()
    return evs

def watch_files() -> list[str]:
    """The project's files.

    returns: their relative paths, sorted.
    """
    var g = __state.lock()
    return g.names.clone()

def watch_dirs() -> list[str]:
    """The project's empty directories (the tree shows them).

    returns: their relative paths, sorted.
    """
    var g = __state.lock()
    return g.dirs.clone()

def watch_baseline(path: str) -> Option[str]:
    """A file's text as the watcher first saw it (once: it is then
    forgotten).

    path: the file's relative path.
    returns: the text, None when not known.
    """
    var g = __state.lock()
    g.consumed.add(path)
    return g.baseline.remove(path)
