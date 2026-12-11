"""patedit.clipboard: the clipboard of the machine the client runs on.

- Text goes through the system's own tools: `pbcopy` and `pbpaste` on
  macOS, `wl-copy` and `wl-paste` (Wayland) or `xclip` (X11) on Linux
  when present. Without one, the editor falls back to OSC 52 to the
  outer terminal for a copy (app.pat).
- An image is read on macOS through AppKit's NSPasteboard
  (native/mac.c), as PNG.

Nothing here reads a server's clipboard: in remote use the client runs
on the user's machine, and this is its clipboard.
"""

from std.fs import exists
from std.process import run_process

extern "C":
    fn pe_clip_image() -> int
    fn pe_clip_image_take(buf: ptr[uint8], n: int) -> int
    fn pe_is_mac() -> int

# Linux: the first tool present for the display in use; status 99 when
# none (stdin read to its end first, so the writer never meets a closed
# pipe). The tools stay in the background holding the selection, their
# outputs sent nowhere so the caller's read ends.
LINUX_COPY = (
    "if [ -n \"$WAYLAND_DISPLAY\" ] && command -v wl-copy >/dev/null 2>&1; then "
    + "wl-copy >/dev/null 2>&1; exit $?; fi; "
    + "if [ -n \"$DISPLAY\" ] && command -v xclip >/dev/null 2>&1; then "
    + "xclip -selection clipboard >/dev/null 2>&1; exit $?; fi; "
    + "cat >/dev/null; exit 99"
)
LINUX_PASTE = (
    "if [ -n \"$WAYLAND_DISPLAY\" ] && command -v wl-paste >/dev/null 2>&1; then "
    + "exec wl-paste --no-newline 2>/dev/null; fi; "
    + "if [ -n \"$DISPLAY\" ] && command -v xclip >/dev/null 2>&1; then "
    + "exec xclip -selection clipboard -o 2>/dev/null; fi; "
    + "exit 99"
)

def __utf8_env() -> dict[str, str]:
    """The environment pbcopy and pbpaste run in: they read and write the
    text in the locale's encoding.

    returns: the variables set.
    """
    return {"LANG": "en_US.UTF-8"}

def is_mac() -> bool:
    """Whether this program runs on macOS.

    returns: whether it does.
    """
    unsafe:
        return pe_is_mac() == 1
    return false

def clip_put(text: str) -> bool:
    """Put a text on the system clipboard with the system's tool.

    text: the text.
    returns: whether a tool took it (false: none here, the caller falls
        back to OSC 52).
    """
    if is_mac():
        if not exists("/usr/bin/pbcopy"):
            return false
        match run_process(["/usr/bin/pbcopy"], text, "", __utf8_env()):
            case Ok(o):
                return o.status == 0
            case Err(_):
                return false
    match run_process(["/bin/sh", "-c", LINUX_COPY], text):
        case Ok(o):
            return o.status == 0
        case Err(_):
            return false

def clip_text() -> Option[str]:
    """The system clipboard's text.

    returns: it (CR LF made LF), None when no tool reads it here.
    """
    var argv = ["/usr/bin/pbpaste"] if is_mac() else ["/bin/sh", "-c", LINUX_PASTE]
    if is_mac() and not exists("/usr/bin/pbpaste"):
        return None
    match run_process(argv, "", "", __utf8_env() if is_mac() else {}):
        case Ok(o):
            if o.status != 0:
                return None
            return Some(o.out.replace("\r\n", "\n"))
        case Err(_):
            return None

def clip_image() -> str:
    """The image on the system clipboard, as PNG (macOS; a TIFF is
    converted).

    returns: its bytes ("" when the clipboard holds no image, and
        elsewhere than macOS).
    """
    var s = ""
    unsafe:
        var n = pe_clip_image()
        if n > 0:
            var buf: ptr[uint8] = alloc(n)
            var got = pe_clip_image_take(buf, n)
            if got > 0:
                s = __str_make(buf, got)
            buf.free()
    return s
