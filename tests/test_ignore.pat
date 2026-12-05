"""The ignore files' rules and the watcher's walk: globs, anchoring,
negation, directories only, `**`, nested ignore files, symbolic links
not followed, empty directories."""

from std.fs import write_file, makedirs
from std.process import run_process
from patedit.ignore import glob_match, parse_rules, ignored
from patedit.watcher import walk, scan_pause
from util import scratch

def __g(p: str, s: str) -> bool:
    """A glob against a path.

    p: the glob.
    s: the path.
    returns: whether it matches.
    """
    return glob_match(list(p), 0, list(s), 0)

def test_globs():
    """`*` stays within a name, `**/` spans directories, classes and
    escapes match one character."""
    assert __g("*.o", "a.o") and not __g("*.o", "d/a.o") and not __g("*.o", "a.on")
    assert __g("a?c", "abc") and not __g("a?c", "a/c")
    assert __g("**/x", "x") and __g("**/x", "a/b/x") and not __g("**/x", "a/bx")
    assert __g("a/**", "a/b/c") and not __g("a/**", "b/c")
    assert __g("a/**/b", "a/b") and __g("a/**/b", "a/x/y/b") and not __g("a/**/b", "a/xb")
    assert __g("[abc].txt", "b.txt") and not __g("[!abc].txt", "b.txt") and __g("[a-c]x", "cx")
    assert __g("[]a]", "]") and __g("\\*", "*") and not __g("\\*", "a")
    assert __g("foo*bar", "foobazbar") and not __g("foo*bar", "foo/bar")

def test_rules():
    """The last rule that matches decides; `/` anchors, a trailing `/`
    takes directories only; a rule applies under its file's directory."""
    var rs = parse_rules("# c\n*.log\n!keep.log\n/build\ntmp/\ndocs/*.md\n\\#hash\n  \n", "/r")
    assert ignored(rs, "/r/a.log", false) and ignored(rs, "/r/x/y/a.log", false)
    assert not ignored(rs, "/r/keep.log", false)
    assert ignored(rs, "/r/build", true) and not ignored(rs, "/r/src/build", true)
    assert ignored(rs, "/r/x/tmp", true) and not ignored(rs, "/r/x/tmp", false)
    assert ignored(rs, "/r/docs/a.md", false) and not ignored(rs, "/r/x/docs/a.md", false)
    assert ignored(rs, "/r/#hash", false)
    assert not ignored(rs, "/other/a.log", false)

def test_fast_paths_match_the_globs():
    """Literal rules, a literal start or end, and a path beyond ASCII
    decide as the glob does."""
    var rs = parse_rules("Makefile\n/build/out\nlib*.a\n*.log\ndocs/**/*.tmp\n!keep.log\n", "/ré")
    assert ignored(rs, "/ré/Makefile", false) and ignored(rs, "/ré/x/Makefile", false)
    assert not ignored(rs, "/ré/Makefile2", false) and not ignored(rs, "/ré/xMakefile", false)
    assert ignored(rs, "/ré/build/out", true) and not ignored(rs, "/ré/build/outer", true)
    assert not ignored(rs, "/ré/a/build/out", true)
    assert ignored(rs, "/ré/é/libz.a", false) and not ignored(rs, "/ré/é/zlib.a", false)
    assert ignored(rs, "/ré/ü/é.log", false) and not ignored(rs, "/ré/ü/keep.log", false)
    assert ignored(rs, "/ré/docs/é/b.tmp", false) and not ignored(rs, "/ré/docs.tmp", false)
    assert not ignored(rs, "/r/Makefile", false)

def test_scan_pause_follows_a_slow_scan():
    """The interval between scans, stretched after a slow one."""
    assert scan_pause(1000, 30) == 1000
    assert scan_pause(1000, 700) == 2800

def test_walk_follows_the_ignore_files():
    """The walk leaves out what the root's and a subdirectory's ignore
    files do, `.git`, and the inside of a symbolic link; it lists the
    empty directories."""
    var root = scratch(
        [(".gitignore", "*.o\ntarget/\n"), ("src/a.c", "x"), ("src/a.o", "x"), ("src/.gitignore", "gen.c\n!keep.o\n"), ("src/gen.c", "x"), ("src/keep.o", "x"), ("target/b", "x"), (".git/HEAD", "x"), (".ignore", "notes.txt\n"), ("notes.txt", "x")],
    )
    makedirs(root + "/empty/inner").unwrap()
    makedirs(root + "/only_ignored").unwrap()
    write_file(root + "/only_ignored/z.o", "x").unwrap()
    run_process(["ln", "-s", root + "/src", root + "/link"]).unwrap()
    var files, empty = walk(root)
    var names = files.keys()
    names.sort()
    assert names == [".gitignore", ".ignore", "src/.gitignore", "src/a.c", "src/keep.o"], str(names)
    assert empty == ["empty/inner", "only_ignored"], str(empty)
    assert files["src/a.c"].ends_with(" 1")
