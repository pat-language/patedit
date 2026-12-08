"""The watcher's walk timed on the trees given: the best of 5 walks after
one that warms the file system's cache, in milliseconds and per file.
With `--max-us N`, the program fails when a tree takes more than N
microseconds per file (a check against a regression).

    cd bench && pat run walk.pat /opt/homebrew ~/src/pat
    cd bench && pat run walk.pat --max-us 40 /opt/homebrew

The Rust walk patedit had before (the `ignore` crate), on an M-series
Mac: /opt/homebrew (3 350 files, a 233-line .gitignore) 33 ms, 10 us a
file; ~/.cargo/registry/src (37 555 files) 509 ms, 14 us a file.
"""

from std.args import argv
from std.io import exit
from patedit.watcher import walk

def main():
    """Time the walk on each tree given; fail past the limit."""
    var args = argv()
    var max_us = 0.0
    var roots: list[str] = []
    var k = 0
    while k < len(args):
        if args[k] == "--max-us" and k + 1 < len(args):
            max_us = args[k + 1].parse_float().unwrap_or(0.0)
            k += 2
            continue
        roots.append(args[k])
        k += 1
    var over = false
    for root in roots:
        walk(root)
        var best = 1e9
        var n = 0
        for i in range(5):
            var t0 = perf_counter()
            var files, empty = walk(root)
            var dt = perf_counter() - t0
            n = len(files)
            if dt < best:
                best = dt
        var us = best * 1e6 / float(max(n, 1))
        var flag = ""
        if max_us > 0.0 and us > max_us:
            flag = f"  OVER the {max_us:g} us limit"
            over = true
        print(f"{root}: {n} files, {best * 1000.0:.1f} ms, {us:.1f} us/file{flag}")
    if over:
        exit(1)
