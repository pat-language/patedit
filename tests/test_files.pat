"""The file system calls over std.fs: a path's state, the binary test,
an atomic save that keeps the file's mode."""

from std.fs import read_file, write_file, file_mode, chmod, exists
from patedit.files import stat, is_binary, write_atomic, mkdir_p
from util import scratch

def test_stat_and_binary():
    """A file's state names its size and kind; text is not binary, a NUL
    or bad UTF-8 is, a character cut at 8 KB is not."""
    var root = scratch([("a.txt", "héllo\n")])
    var st = stat(root + "/a.txt").split(" ")
    assert st[1] == "7" and st[2] == "f"
    assert stat(root).ends_with(" d")
    assert stat(root + "/none") == ""
    assert not is_binary(root + "/a.txt")
    write_file(root + "/nul.bin", "a\0b").unwrap()
    assert is_binary(root + "/nul.bin")
    # 8191 bytes, then é (2 bytes): the read stops inside it
    write_file(root + "/cut.txt", "x" * 8191 + "é").unwrap()
    assert not is_binary(root + "/cut.txt")
    assert not is_binary(root + "/none")

def test_write_atomic_keeps_the_mode():
    """A save replaces the text and keeps an executable script so."""
    var root = scratch([("run.sh", "echo a\n")])
    var p = root + "/run.sh"
    chmod(p, 0o755).unwrap()
    assert write_atomic(p, "echo b\n")
    assert read_file(p).unwrap() == "echo b\n"
    assert file_mode(p).unwrap() == 0o755
    assert not exists(p + ".patedit-tmp")
    assert mkdir_p(root + "/x/y/z") and mkdir_p(root + "/x/y/z")
    assert not write_atomic(root + "/nodir/f.txt", "z")
