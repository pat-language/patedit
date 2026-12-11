# Remote patedit: one program on each end

The design of remote patedit. Stages 1 to 3 are built.

## What it replaces

Remote work went through several layers:

- Ghostty, then mosh, then tmux, then patedit, then the terminals it holds.
- An ssh `RemoteForward` and two launchd agents, which opened remote files
  on the Mac (`--open-server`, removed in stage 3).

Each layer has its own settings for keys, mouse, clipboard and colours. A new
server needs all of them right, and a copy or an image paste crosses every
layer.

Remote patedit is one program with two sides:

- **The client** runs on the user's machine, in the local terminal. It draws
  the interface and edits the open files.
- **The server** runs on the remote host. It holds the files, the terminals,
  the agents, git and search.

The two sides are joined by one connection, which ssh starts. The server
keeps running when the connection drops, which replaces tmux. The client
reconnects by itself, which covers what mosh is used for here. Clipboard,
images and opening files on the user's machine are handled by the client
directly.

## Use

```
patedit                      # this directory, locally, as today
patedit ~/devel/x            # a local directory
patedit lab:~/devel/x        # a directory on lab, through ssh alias `lab`
patedit lab:                 # the projects on lab, to choose from
```

`patedit lab:` lists the projects on that host: first those whose server is
running, then those opened before, most recent first. Enter opens one, and
typing narrows the list.

A host is reached when `ssh <host>` works. Nothing else is configured on the
host.

## Deployment

At each connection the client runs `ssh <host>` with `uname -sm` and the
`patedit.sha256` kept beside `~/.cache/patedit/<version>/patedit`.

- **Missing or different binary:** the client pipes the server binary for
  that system through the same ssh. The host checks its SHA-256 against the
  client's before putting it in place and writing `patedit.sha256`. A
  development build of the same version is replaced the same way.
- **The client carries the server binaries** of its own version, so the two
  sides always match. A release archive holds `servers/patedit-<system>`
  (`arm64-darwin`, `x86_64-linux`) and `servers/SHA256SUMS`; a client on the
  host's own system sends itself. `--server-binary PATH` (or
  `$PATEDIT_SERVER_BINARY`) points at another build, for development.
- **Linux aarch64** needs an aarch64 sysroot for pat's cross compilation,
  which is not set up yet.
- Older versions in the cache are not removed yet.
- **Nothing needs root**, and nothing is written outside
  `~/.cache/patedit/`.

## What runs where

| | Client (user's machine) | Server (remote host) |
|---|---|---|
| Drawing, keys, mouse | yes | |
| Open documents: text, cursor, undo, highlighting | yes (working copy) | yes (file on disk) |
| Saving, reloading, file watching | asks | does |
| Terminals and agents (processes, pty, screen emulator) | shows | runs |
| File tree, git, search, language server | shows | runs |
| Clipboard, Cmd+C/Cmd+V, image paste, opening a file in a local app | does | |
| Project state (tabs, panes, scrollback) | | saves |

The split follows the code as it stands:

- `textbuf`, `doc`, `editview`, `highlight`, `treesit` (tree-sitter's C
  functions), `wrap` and the drawing are the client's.
- `native` (pty, the screen emulator, the wake descriptor), `termproc`,
  `files`, `git`, `search`, `watcher` and `agents` are the server's
  (`server.pat`).
- `proto` (frames, fields, shared types), `sync` (numbered streams and
  states) and `transport` (the link) are shared. A test reads every client
  module's imports and fails if one reaches a server module.
- `opener` is replaced by the `fetch` request and the rule in
  `localopen.pat`.

**Local use runs both sides in one process**, joined by the same protocol in
memory. Local and remote then share one code path, and the local tests cover
the protocol.

## The protocol: state synchronization

The connection does not carry a byte stream of screen output. Each side holds
**numbered states** of a few kinds of object. It sends the other side the
difference between its current state and the last state the other side
acknowledged. The idea is mosh's State Synchronization Protocol.

- A message that is lost or late is overtaken by the next one, which
  describes the difference from an older acknowledged state.
- A reconnection sends the difference from the last state acknowledged
  before the drop. After a long absence, that is the whole state.
- One transport, an ordered stream, carries this in phase 1. A transport that
  loses and reorders packets, UDP, carries it in phase 2 with no change to
  the objects.

The objects:

- **A terminal's screen.**
  - The server's emulator (patty.vt) is the reference.
  - State n is the grid with its attributes, the cursor, the title and the
    modes.
  - The difference is the rows that changed. Scrollback is fetched on
    demand.
  - Only the terminal on screen publishes its grid; the client names it with
    a `watch` input. The others publish their title and exit status.
- **An open document.**
  - The client's working copy is the reference while the document is open.
  - Edits go to the server as numbered operations: insert or delete at a
    version.
  - A save is "write version v".
  - A change on disk comes back as the state `doc:<id>`: the file's `stat`, a
    count of outside changes and the latest outside text. The client reloads
    it when the document has no unsaved edits, and otherwise asks, as
    patedit does today. A save sends back only the new `stat`.
- **The file tree, git status and search results.** The server is the
  reference. The difference is entries added, removed and changed.
- **Input to a terminal.** Keys, paste and resize are numbered and
  acknowledged, so a key sent before a drop is delivered once.

Messages are framed as length, then kind, then content. The content is a
list of fields, each `<byte length>:<bytes>`: encoding a 50-row screen takes
about 10 µs this way, against about 546 µs with std.json. Requests,
edits, terminal input, replies and notices share one numbered, acknowledged
stream per direction, resent until acknowledged; states carry their own
numbers and are acknowledged by number.

## Connection, reconnection, persistence

- **The server outlives the connection.**
  - The first connection starts `patedit --serve <dir>` detached. It listens
    on `~/.cache/patedit/run/<key>.sock`, where the key is 16 hex digits of
    the SHA-256 of the canonical path. The `.dir`, `.pid` and `.log` files
    sit beside it. The directory is 0700 and the socket 0600.
  - Each connection runs `patedit --attach <dir>` through ssh, which joins
    ssh's stdin and stdout to that socket.
  - The server runs until the session is quit: Alt+Q, or the Quit command.
    Quitting ends the terminals and agents, after the usual question about
    unsaved files, and then the server.
  - Anything else only detaches the client: closing the local terminal, a
    dropped connection, the machine going to sleep. The server, its
    terminals and its agents go on with no time limit.
- **One client at a time.** A new attach takes over and the previous client
  is told it was detached (frame `D`), as with `tmux attach -d`.
  - The new client gets fresh streams and whole states.
  - Unsaved working copies stay on the server and come back when the file
    is reopened.
  - Panes come from the state file.
- **Hello.** Each connection opens with `H`, carrying the client's token. The
  reply carries the server's token, the root and whether the session was
  resumed. An empty `A` is the heartbeat. The server drops a client silent
  for 3 s.
- **Reconnection:**
  - The client notices a silent connection: no message for 3 s while one was
    expected, and a heartbeat every second otherwise.
  - It shows a thin "reconnecting" bar, keeps the screen as it was and keeps
    accepting typing in the documents.
  - It retries after 0.5, 1, 2 and 4 s, then every 5 s.
  - A wake from sleep, seen as a gap of more than 5 s on the clock, makes it
    retry at once. A network change is not detected.
  - ssh runs with `-T -e none`, and with `BatchMode=yes` after the first
    connection.
  - Alt+Q waits for the connection.
  - Measured over a home link with an 8 ms ping:
    - a killed ssh resumes in 0.3 s;
    - a stalled one shows the bar at 3.0 s and resumes at 3.3 s;
    - keystroke to echo in a remote shell takes 16 to 19 ms.
- **Typing during a drop.**
  - Document edits apply locally and are sent on reconnection.
  - Terminal input is held and sent in order, up to 16 KB. Beyond that it is
    refused with a message rather than dropped silently.

## Clipboard and images

- **Copy.** A selection in the editor or in a terminal goes to the clipboard
  of the machine the client runs on: `pbcopy` on macOS, `wl-copy` or `xclip`
  on Linux. Cmd+C copies it. OSC 52 to the outer terminal is used only when
  no such tool exists.
- **A program's own copy (OSC 52) needs consent.**
  - The status bar shows the terminal, the first line and the size. Enter
    accepts and Esc refuses.
  - Above 64 KiB the copy is refused unasked.
  - This applies in local and remote mode.
- **Paste.** Cmd+V reads the local clipboard and sends it to the focused
  document or terminal, bracketed if the program asked for it.
- **Image paste.**
  - When the local clipboard holds an image, a paste into a terminal
    uploads it with `paste_put` requests: 256 KiB parts, the SHA-256 checked
    on the server.
  - The image is stored as `~/.cache/patedit/paste/<sha256>.png`
    (directory 0700) and that path is typed. Claude Code takes an image given
    as a path.
  - Files there older than 7 days are removed.
  - The macOS image is read by `native/mac.c`: plain C calling
    NSPasteboard through the Objective-C runtime loaded with `dlopen`. A TIFF
    is converted to PNG.
- **Opening a file in a local app.** One rule, `open_action` in
  `localopen.pat`, serves remote files, local project files and preview
  links.
  - These extensions open: `pdf png jpg jpeg gif webp heic tiff bmp svg mp4
    mov m4a mp3 wav csv txt docx xlsx pptx html`.
  - Any other file is shown in Finder (`open -R`) on macOS, or refused
    elsewhere. Addresses: http, https and mailto only.
  - A remote file is fetched with `fetch` requests: 256 KiB parts, 4 in
    flight, at most 512 MiB, written to disk as the parts arrive.
  - It lands in `~/Library/Caches/patedit/open/` (`$XDG_CACHE_HOME/patedit/open`
    on Linux). Directories are 0700, files 0600, each marked with
    `com.apple.quarantine`.
  - Names lose bidi and control characters and a leading `-` or `.`.
  - Copies older than 24 h are removed.
- Protocol fields may hold any bytes.

## Phase 2: UDP and prediction

Phase 1 runs on ssh, which is TCP: a lost packet holds up everything behind
it until it is resent, and changing networks breaks the connection. Phase 2
removes both limits.

**UDP transport, as mosh does it.**

- ssh starts the server and passes back a port and a fresh key. From then on
  the two sides exchange encrypted UDP datagrams, and ssh closes.
- Each datagram carries one state difference and is authenticated and
  encrypted with an AEAD cipher (AES-GCM or ChaCha20-Poly1305) and a counter
  as nonce.
- The client may change address, after a network change or a wake from
  sleep. The server answers the address of the last authenticated datagram,
  so roaming needs no reconnection.
- The server needs a UDP port open in a range. mosh's 60000 to 61000 is
  reachable wherever mosh works.
- **pat lacks two pieces today,** found while writing this design:
  - UDP sockets: std.net has TCP and Unix sockets only.
  - An AEAD cipher: std.crypto has sha256, HMAC and BLAKE2, but no cipher.
  - Both belong in pat's std. Phase 2 starts by adding them there.

**Typing with no latency.**

- **In documents,** typing is already local in phase 1: the client applies
  the edit and draws it at once. No guess is involved.
- **In terminals,** the client guesses the echo, as mosh does:
  - When the terminal is in its normal echoing state (no alternate screen,
    the last guesses confirmed), a printable key, backspace or left and right
    arrows are drawn at once, underlined until the server's screen confirms
    them.
  - A state from the server that contradicts a guess removes all pending
    guesses, and guessing pauses until the next confirmation.
  - Guessing is shown only when the measured round trip is above 30 ms. On a
    fast link the real echo arrives first.

## Stages

Each stage ends with something to check.

1. **The protocol in one process.**
   - The client and server split, with the protocol in memory and local use
     unchanged.
   - Check: patedit's current tests pass, and a protocol test replays a
     session through dropped, duplicated, delayed and reordered messages to the
     same final state. Done: 119 tests; the lossy replay (20% dropped, 10%
     duplicated, 30% delayed) ends identical to the perfect one; typing and
     drawing within 4% of before.
2. **Remote over ssh.**
   - `--serve`, `--attach` and `patedit host:dir` with deployment.
   - Done, checked on one Linux server from the Mac:
     - deployed once;
     - a file edited and saved;
     - a killed and a stalled ssh resumed with terminal output and unsaved
       edits kept;
     - a client closed and reattached with its terminal still running;
     - Alt+Q leaving no process.
     - 125 tests; local typing within 4% of before.
   - The original check: a project opened on two Linux servers from the Mac, the network
     cut for 30 s, and work resumed with terminal output and unsaved edits
     intact.
3. **Clipboard, images, opening locally.**
   - Check: copy from a remote terminal and paste in a Mac app; paste a
     screenshot into Claude Code on a server and have it read; open a remote PDF
     in Preview.
   - Then retire `--open-server` and its agents.
   - Done:
     - text selected in a remote terminal reached the Mac clipboard;
     - an OSC 52 copy was refused with Esc and accepted with Enter;
     - a pasted PNG arrived on the host with the same SHA-256;
     - a remote PDF was fetched and opened, and a `.terminal` file only
       revealed and quarantined.
     - The opener was a stub (nothing opened on screen), and the image was
       checked with `sha256sum` rather than read by Claude Code.
     - `--open-server` was removed.
     - 129 tests.
     - Typing within 2% of before. A full redraw beside a busy terminal
       takes 4% longer, all of it in the emulator's re-wrap of its
       scrollback on resize.
4. **UDP in pat's std, then the UDP transport.**
   - Check: a session survives the Mac moving between Wi-Fi and a phone
     connection without a "reconnecting" bar.
5. **Prediction in terminals.**
   - Check: at an added 150 ms of latency, keys in a shell show at once, with
     no wrong character left on screen after the echo returns.

## Decisions

- One client at a time per project; a new attach takes over. Two clients
  drawing the same project is not planned.
- A session lasts until it is quit (Alt+Q); a detach never ends it.
- `patedit host:` lists the host's projects.
- The client draws and edits; the server owns files and processes.
- Local use goes through the same protocol, in one process.
- The server binary is shipped by the client, per version.
