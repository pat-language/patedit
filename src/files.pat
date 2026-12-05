"""patedit.files: the file system calls the editor makes, over std.fs:
a path's state, the binary test, an atomic save, `mkdir -p`."""

from std.fs import read_head, write_file, rename, remove, exists, makedirs, is_dir, is_file, file_size, mtime, file_mode, chmod
from std.crypto import decode_utf8

def stat(path: str) -> str:
    """A path's state, compared to tell a change on disk.

    path: the path.
    returns: `mtime_ns size kind` (kind `f` a file, `d` a directory, `o`
        other), "" when it does not exist.
    """
    match mtime(path):
        case Ok(t):
            var kind = "f" if is_file(path) else ("d" if is_dir(path) else "o")
            return f"{int(t * 1e9)} {file_size(path).unwrap_or(0)} {kind}"
        case Err(e):
            return ""

def mkdir_p(path: str) -> bool:
    """Make a directory and its parents.

    path: the directory.
    returns: whether it exists now.
    """
    return makedirs(path).is_ok()

def write_atomic(path: str, contents: str) -> bool:
    """Write a file through a temporary file renamed over it, keeping the
    old file's permissions (a script stays executable).

    path: the file.
    contents: its new text.
    returns: whether it was written.
    """
    var tmp = path + ".patedit-tmp"
    if write_file(tmp, contents).is_err():
        return false
    match file_mode(path):
        case Ok(m):
            chmod(tmp, m).unwrap_or(none)
        case Err(e):
            pass
    if rename(tmp, path).is_err():
        remove(tmp).unwrap_or(none)
        return false
    return true

def is_binary(path: str) -> bool:
    """Whether a file looks binary: its first 8 KB hold a NUL byte or are
    not UTF-8 (a character cut at the end of the 8 KB is fine).

    path: the file.
    returns: whether it does; false when it cannot be read.
    """
    match read_head(path, 8192):
        case Ok(b):
            for x in b:
                if x == uint8(0):
                    return true
            var n = len(b)
            for cut in range(4):
                if cut <= n:
                    try:
                        decode_utf8(b[0:n - cut])
                        return false
                    except ValueError:
                        pass
            return true
        case Err(e):
            return false
