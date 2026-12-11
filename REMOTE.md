# Remote patedit: one program on each end

A design for review; no code is written yet.

## What it replaces

Remote work today goes through several layers:

- Ghostty, then mosh, then tmux, then patedit, then the terminals it holds.
- An ssh `RemoteForward` and two launchd agents, which open remote files on
  the Mac (`--open-server`).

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

At each connection the client runs
`ssh <host> 'uname -sm; ls ~/.cache/patedit/<version>/patedit'`.

- **Missing binary:** the client copies the archive for that system
  (Linux x86-64 or aarch64, glibc 2.31 and later; macOS arm64) into
  `~/.cache/patedit/<version>/` through the same ssh. It then checks the
  archive's sha256 against the one the client was built with.
- **The client carries the server binaries** of its own version, so the two
  sides always match. Older versions in the cache are removed once no server
  of theirs runs.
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
- `opener` is replaced by a message on the connection.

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
    on `~/.cache/patedit/run/<project>.sock`.
  - Each connection runs `patedit --attach <dir>` through ssh, which joins
    ssh's stdin and stdout to that socket.
  - The server runs until the session is quit: Alt+Q, or the Quit command.
    Quitting ends the terminals and agents, after the usual question about
    unsaved files, and then the server.
  - Anything else only detaches the client: closing the local terminal, a
    dropped connection, the machine going to sleep. The server, its
    terminals and its agents go on with no time limit.
- **One client at a time.** A new attach takes over and the previous client
  is told it was detached, as with `tmux attach -d`.
- **Reconnection:**
  - The client notices a silent connection: no message for 3 s while one was
    expected, and a heartbeat every second otherwise.
  - It shows a thin "reconnecting" bar, keeps the screen as it was and keeps
    accepting typing in the documents.
  - It retries with a growing delay, capped at 5 s, and after a wake from
    sleep or a network change it retries at once.
- **Typing during a drop.**
  - Document edits apply locally and are sent on reconnection.
  - Terminal input is held and sent in order, up to a bound. Beyond the bound
    it is refused with a message rather than dropped silently.

## Clipboard and images

- **Copy.** A selection in the editor or in a terminal goes to the user's
  machine's clipboard directly, with `pbcopy` on macOS. Cmd+C copies it.
  - A terminal program's own copy (OSC 52) reaches the server's emulator,
    which passes it to the client.
  - Nothing relies on the local terminal supporting OSC 52.
- **Paste.** Cmd+V reads the local clipboard and sends it to the focused
  document or terminal, bracketed if the program asked for it.
- **Image paste.** When the local clipboard holds an image, a paste into a
  terminal:
  - uploads the image to the server as
    `~/.cache/patedit/paste/<sha256>.png`;
  - types that path into the terminal. Claude Code takes an image given as a
    path.
  - Reading an image from the macOS clipboard needs AppKit's NSPasteboard,
    through a small native shim or `osascript`. Which one is to be decided.
- **Opening a file in a local app** (a PDF, an image, a spreadsheet): the
  client fetches the file over the connection, writes it under `$TMPDIR` and
  runs `open`. Web addresses open the same way. This replaces
  `--open-server`, the `RemoteForward` and the two launchd agents.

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
   - Check: a project opened on two Linux servers from the Mac, the network
     cut for 30 s, and work resumed with terminal output and unsaved edits
     intact.
3. **Clipboard, images, opening locally.**
   - Check: copy from a remote terminal and paste in a Mac app; paste a
     screenshot into Claude Code on a server and have it read; open a remote PDF
     in Preview.
   - Then retire `--open-server` and its agents.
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
