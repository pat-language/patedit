# patedit

A terminal code editor for watching coding agents work, written in
[pat](https://github.com/pat-language/pat) on
[patty](https://github.com/pat-language/patty). Most of the time the code
is *watched* while an agent (Claude Code by default) edits it in a
terminal tab below; full editing is there all the same.

- three panes, each with tabs: the sidebar (file tree, changed files,
  git, a search across the project's files), the main pane (open files), the bottom pane (terminals: the
  agent, a shell, more on demand: shells and agents, several at once);
  borders dragged with the mouse, panes hidden and shown with keys,
  sizes remembered per project;
- **follow mode**: a file the agent writes is reloaded, shown in the
  main pane and scrolled to its first changed line; lines changed since
  you last looked at a file are marked in the gutter and the file is
  marked in the sidebar's *Git* tab (outside a repository: listed in
  its *Changed* tab); a buffer with unsaved edits
  whose file changes shows the difference and lets you keep yours or
  take the disk's;
- embedded terminals (patty's terminal emulator over a pty of pat's
  `std.pty`), drawn through patty, getting every key but a small
  reserved set, in the encoding the inner program asked for;
- modeless, VS Code-like editing: Ctrl+S, Ctrl+Z/Ctrl+Y, Ctrl+F (find)
  and Alt+R (replace), Shift+arrows, Ctrl+C/X/V (the system clipboard and an internal one), mouse
  click, drag, double and triple click, wheel; a command palette;
- syntax colors: tree-sitter for Rust, Python, Markdown, TOML and YAML,
  a lexer for pat (no tree-sitter grammar exists for pat yet), CSV and
  TSV colored by column;
- color themes, one per project: 32 well-known palettes (Dracula,
  Solarized, Gruvbox, Nord, Tokyo Night, Catppuccin, One, Monokai,
  Everforest, Rosé Pine, Kanagawa, Ayu, GitHub, Material) covering the
  interface, the syntax and the embedded terminals; a project without a
  chosen theme gets one from a hash of its path, and the status bar
  starts with the project's name on the theme's accent;
- a Git tab as VS Code's Source Control: the branch and how far it is
  from its upstream, the staged changes, changes, untracked files and
  merge conflicts with their letters, a file's diff in the main pane,
  staging and unstaging, discarding (confirmed), a commit message and
  the commit;
- per-project state: panes, open tabs, cursors and scroll of every file,
  terminal tabs with their commands and histories, restored on reopen
  (each agent tab resumes its session, Claude Code by its session id;
  its old history shown above the new session).

## Screens

Captured with `tmux capture-pane -p` (patedit in tmux 3.8, 130x38,
`mouse on`, `set-clipboard on`; keys and mouse sent as raw legacy bytes).

An external process (standing in for the agent) rewrote `greet` in
`src/main.pat`: follow mode opened the file and scrolled to the change,
the three changed lines carry a mark, the sidebar counts one changed
file; a shell runs in the bottom pane:

```
 1   Files │ Changed (1) │              │ 2   ~lib.rs × │ main.pat × │
▸ src                                   │  2
  README.md                             │  3 def greet(name: str) -> str:
  lib.rs                                │  4     """A greeting.
                                        │  5
                                        │  6     name: who.
                                        │  7     returns: the greeting.
                                        │  8     """
                                        │▎ 9     if name == "":
                                        │▎10         return "hello, stranger"
                                        │▎11     return "hello, " + name + "!"
                                        │ 12
                                        │ 13 def main():
                                        │ 14     """Print a greeting."""
                                        │ 15     print(greet("world"))
                                        │ 16
                                        │~
                                        │~
                                        │~
                                        │~
                                        │~
                                        │~
                                        │─────────────────────────────────────────────────────────────────────────────────────────
                                        │ 3   agent (exit 0) × │ shell × │ shell 3 × │                                          +
                                        │/tmp/claude-501/pe/proj$ export PS1='$ '; echo shell-says-$((6*7))
                                        │shell-says-42
                                        │$
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
                                        │
 FOLLOW  src/main.pat  Ln 9, Col 1                                                    Alt+X commands  Alt+1/2/3 panes  Alt+Q quit
```

Claude Code itself running in the agent tab (patedit opened on the pat
repository):

```
 1   Files │ Changed (0) │    │ 2   no file open: Ctrl+P or Alt+1
▸ bench                       │
▸ docs                        │  patedit
▸ editors                     │
▸ examples                    │  Alt+1/2/3  focus files / editor / terminals
▸ runtime                     │  Alt+X      commands      Ctrl+P  go to file
▸ spec                        │  Alt+S/J    show/hide the side panes
▸ src                         │  Alt+W      follow mode (files the agent writes)
▸ tests                       │  Alt+Q      quit
▸ tools                       │
  .gitignore                  │
  Cargo.lock                  │
  Cargo.toml                  │
  LICENSE-APACHE              │
  LICENSE-MIT                 │
  README.md                   │
  ROADMAP.md                  │
  THIRD_PARTY.md              │
  build.rs                    │
  rust-toolchain.toml         │
                              │
                              │───────────────────────────────────────────────────────────────────────────────────────────────────
                              │ 3   agent × │ shell × │                                                                         +
                              │ ▐▛███▛█   Claude Code v2.1.330
                              │▝▜██████▀  Opus 5.5 · Claude Team
                              │ ▝▝   ▝▝   ~/src/pat
                              │
                              │
                              │───────────────────────────────────────────────────────────────────────────────────────────────────
                              │❯ Try "refactor tests.rs"
                              │───────────────────────────────────────────────────────────────────────────────────────────────────
                              │  ⚠ Transcript saving is off — inherited CLAUDE_CODE_CHILD_SESSION marker · restart with CLAUDE_…
                              │  ⏵⏵ auto mode on (shift+tab to cycle)                               ctrl+y to paste deleted text
                              │
                              │
                              │
 FOLLOW                                                                               Alt+X commands  Alt+1/2/3 panes  Alt+Q quit
```

A buffer with unsaved edits whose file changed on disk (`k` keeps yours,
`t` takes the disk's text; undo brings yours back):

```
 1   Files │ Changed (1) │    │ 2   README.md ● ! × │
▸ src                         │ Changed on disk while you have unsaved edits
  README.md                   │[ k: keep mine ] [ t: take theirs ]   (- yours, + on disk)
  lib.rs                      │
                              │@@ -1,3 +1,6 @@
                              │ # demo
                              │-A small project for patedit.
                              │-It watches the agent.
                              │+A small project for patedit, edited by the agent.
                              │+
                              │+## Usage
                              │+Run it.
                              │+
```

## Usage

```
git clone https://github.com/pat-language/patedit
cd patedit
pat build --release                 # target/release/patedit
target/release/patedit [options] [directory]
```

pat 0.7.4 or later fetches patty on the first build. Or `pat run
[options] [directory]` from the repository. The
directory (default: the current one) is the project.

| option | |
|---|---|
| `--agent CMD` | the agent tab's command (default `claude`, or `$PATEDIT_AGENT`) |
| `--resume CMD` | the command resuming it when the project reopens (default: `claude` is started with a session id and resumed by it; with `--agent`, the same command) |
| `--shell CMD` | the shell tab's command (default `$SHELL`) |
| `--fresh` | ignore the saved state (the chosen theme stays) |
| `--no-agent` | on a fresh start, a shell tab only |
| `--server-binary PATH` | the server binary `patedit host:dir` copies to a host (development; or `$PATEDIT_SERVER_BINARY`); by default the one carried beside the client (see [Remote projects](#remote-projects)) |

Requirements: pat at the commit `pat.toml` pins (it compiles the
highlighting's C; patedit has no Rust), macOS or Linux.
Before the first build, `tools/vendor.sh` fetches tree-sitter's and the
grammars' C sources (crates.io's packages at pinned versions, checked
against their SHA-256) into `native/vendor/`, which git leaves out.

### Releases

Each GitHub release carries the binaries: macOS ARM64
(`patedit-<version>-aarch64-apple-darwin.tar.gz`) and Linux x86-64
(`patedit-<version>-x86_64-unknown-linux-gnu.tar.gz`, glibc 2.31 or
later: Debian 11, Ubuntu 20.04 and newer), with `SHA256SUMS`. Each
archive also carries `servers/`, the server binaries `patedit host:dir`
copies to a host. Unpack one, keep its directory, and link its
`patedit` on your PATH:

```
tar xzvf patedit-<version>-aarch64-apple-darwin.tar.gz -C ~/opt
ln -sf ~/opt/patedit-<version>-aarch64-apple-darwin/patedit /usr/local/bin/patedit
```

On macOS, a binary downloaded with a browser is quarantined, and
patedit is not signed: if macOS refuses to run it, clear the flag once
with `xattr -dr com.apple.quarantine ~/opt/patedit-<version>-aarch64-apple-darwin`.

If instead the shell reports `Killed: 9` the instant patedit starts
(even on `--help`), that is not a broken build: an endpoint-protection
agent (e.g. Bitdefender) killed the process while scanning the new,
unsigned file and cached the verdict against that file. Re-copy the
binary so it is a fresh file — `cp patedit /usr/local/bin/patedit.new
&& mv /usr/local/bin/patedit.new /usr/local/bin/patedit` — and run it
again; if it is still killed on the very first launch, wait for the
scan to finish and run it once more, or add an exclusion for patedit.

`tools/release.sh <version>` makes a release from a Mac: it checks that
`main` is clean and pushed, fetches the C sources (`tools/vendor.sh`),
runs the tests, builds the macOS binary and
cross-compiles the Linux one (`pat build --target x86_64-linux`: pat's
sysroot from `tools/sysroot.sh`; Linux aarch64 too when its sysroot is
there), packages them into `dist/` with the server binaries, tags
`v<version>` and creates the release with `gh`. `--dry-run` stops
after `dist/`.

### Terminals

patedit uses what the terminal offers and falls back when a feature is
missing: 24-bit color (when `$COLORTERM` is `truecolor` or `24bit`,
else the nearest of 256 colors), the kitty keyboard protocol (else
xterm's modifyOtherKeys, else the legacy keys) and the mouse. The
clipboard is the machine's own (`pbcopy` and `pbpaste` on macOS,
`wl-copy` or `xclip` on Linux), also in a remote project; OSC 52 to the
terminal is the fallback when no such tool is there.

| | Ghostty | iTerm2 | Terminal.app |
|---|---|---|---|
| colors | 24-bit | 24-bit | 256 (themes approximated) |
| Shift+Enter, Ctrl+Enter told apart | yes | yes (3.5 and later) | no: Option+Enter makes a new line in an agent tab |
| mouse | yes | yes | yes |

Settings on macOS, so that Option works as Alt (Alt+X, Alt+1/2/3, Alt+B/F):

- **Ghostty**: `macos-option-as-alt = left` (or `true`) in its config.
- **iTerm2**: *Settings → Profiles → Keys → Left Option key: Esc+*.
- **Terminal.app**: *Settings → Profiles → Keyboard → Use Option as
  Meta key*.

Through ssh, mosh or tmux, the keys depend on that chain too: see
[Keys](#keys) (the *legacy* column). [Remote projects](#remote-projects)
need none of it.

## Layout

```
┌ 1 sidebar ──────┐┌ 2 main pane: open files (tabs) ─────────────┐
│Files│Changed│Git││ ~preview.pat │ edited.rs ● │ conflict.py !  │
│ ▾ src           ││ ▎12 changed line   (gutter: marks, numbers) │
│   main.pat      ││                                              │
│                 │├ 3 bottom pane: terminals (tabs) ─────── + ──┤
│                 ││ agent │ shell │ shell 3                      │
└─────────────────┘└──────────────────────────────────────────────┘
 project  FOLLOW  file  Ln, Col  message        key hints (status)
```

- The number badge before each pane's tabs is highlighted on the
  focused pane; Alt+1/2/3 focus the panes (showing a hidden one).
- Drag the vertical border to resize the sidebar, the horizontal one
  for the bottom pane; dragging a border to the edge hides the pane.
  The sizes are kept as fractions of the window (a quarter of the
  width for the sidebar, 40% of the height for the bottom pane at
  first): a window resized shows the panes in the same proportions, and
  back to its size, at the sizes set. On a small window a pane shows at
  least 12 columns (sidebar) or 4 rows (bottom pane), the main pane
  keeping 20 columns and 3 rows first; these least sizes leave the
  fractions as set.
- Tabs: a click selects, `×` closes; a title dragged left or right and
  released over another tab moves its tab there (in the main pane and
  the bottom pane; while dragged it shows in the accent color and `┃`
  marks where it lands). The tab stays shown (a preview tab dragged is
  kept, as a click keeps it), the other tabs keep their pin or preview
  mark, and the state file keeps the new order. In the
  main pane `~name` is a preview tab (follow mode and a single click in
  the tree open one; the next preview replaces it unless you edited it
  or double-clicked), `●` unsaved edits, `!` a conflict with the disk.
  In the bottom pane `+` opens a new terminal (see *Agent tabs*).
- Gutter marks: `▎` green an added line, `▎` yellow a changed line, `▁`
  red lines removed below.

## Syntax colors

| language | files | colored |
|---|---|---|
| Rust, Python | `.rs`; `.py`, `.pyi` | tree-sitter, the grammars' highlight queries |
| pat | `.pat` | patedit's lexer |
| Markdown | `.md`, `.markdown` | headings (bold), *emphasis* (italics), **strong** (bold), code spans and fenced blocks (a fence's Rust, Python, TOML or YAML in that language, others in the code color), links (text, underlined URL), list markers, block quotes, escapes |
| TOML | `.toml`, `Cargo.lock`, `Pipfile`, `uv.lock`, `poetry.lock` | tables, keys, strings, numbers, booleans, dates, comments |
| YAML | `.yaml`, `.yml`, `.clang-format`, `.clang-tidy`, `.clangd` | keys, strings, numbers, booleans, null, anchors, tags, comments |
| CSV | `.csv` | each column its color, cycling through eight of the theme's syntax colors; the header (line 1) in bold; RFC 4180 quoting (a quoted field holds commas, doubled quotes, line breaks) |
| TSV | `.tsv`, `.tab` | as CSV, fields split on tabs only |
| diffs | `.diff`, `.patch`, the Git tab's diffs | added, removed, hunk headers |

Markdown is parsed twice, as tree-sitter-md does: the block grammar,
then the inline grammar over the block tree's inline nodes; each
fence's language is parsed over all its fences' contents. A CSV file is
lexed from its top once (0.1 s for 200 000 lines), its line states kept,
so a quoted field spanning lines colors the rest right.

## Preview (Markdown, CSV, TSV)

Alt+V or Ctrl+Shift+V, or Alt+X > *Preview (Markdown, CSV, TSV)* (or
*Preview to the side*: patedit has no split panes, so it is the same
tab), opens a read-only tab after the file's, *Preview NAME*, rendered
at the pane's width. Ctrl+Shift+V needs the kitty keyboard protocol
(Ghostty directly); through mosh or tmux it arrives as Ctrl+V (paste),
so use Alt+V there.

A CSV or TSV file shows as a table: the first record is the header
(bold), a column whose values are all numbers is aligned right, a quoted
field may span lines (std.csv's rules); the first 1000 data rows are
shown, the others counted under the table. Each column is as wide as its
cells, up to 40 (a longer cell wraps): a table wider than the pane
scrolls sideways with Left/Right or the trackpad (Shift with a wheel),
and the corner tag shows which columns are in view. A Markdown file shows:

- headings bold in the theme's colors, the first two levels over a rule
  (`═`, `─`); paragraphs reflowed; *emphasis*, **strong**,
  ~~strikethrough~~;
- inline code and fenced blocks on a shaded background, fences in Rust,
  Python, TOML, YAML, Markdown (tree-sitter), pat, CSV, TSV and diffs
  highlighted;
- bullet (`•`, `◦`, `▪` by depth), numbered and task (`☐`, `☑`) lists
  with hanging indents; block quotes behind a `▎` bar; tables with
  box-drawing borders and the delimiter row's alignment, the widest
  columns narrowed and their cells wrapped on a narrow pane; rules;
  images as `[image: alt]`;
- links underlined, written as OSC 8 hyperlinks (a terminal that knows
  them opens them on its own link click, outside patedit's mouse:
  Ghostty with Cmd held); a click in patedit opens a web address with
  `open` (macOS) or `xdg-open`, a relative link in the editor.

The preview follows the buffer as you type, and the disk while the file
is closed (an agent writing docs); its scroll stays. Up/Down,
PageUp/PageDown, Space, Home/End and the wheel scroll it; Alt+V (or
Ctrl+Shift+V) goes back to the file. A mouse drag selects its rendered text (Ctrl+A
all of it) and Ctrl+C copies it, as shown: without the Markdown marks. A preview tab is kept in the state file like the others (its place, scroll and pin): it comes back after a restart.

## Soft wrap

Lines wrap at the pane's width, after the last blank that fits (a
longer word is cut); continuation rows start at the line's indentation
(at most half the width) and carry `↪` in the gutter. Up/Down move by
screen row; Home and End go to the screen row's start or end, then the
line's; clicks, drags, selections, search matches and change marks work
on every row. Alt+Z turns it off for a file (the line then scrolls
sideways), and the choice is kept in the state file. Only the rows of
the lines drawn and of the cursor's neighbours are computed.

## Themes

Alt+X > *Color theme (this project)* lists the themes: the one under the
selection shows at once (Up/Down, or type to filter), Enter keeps it,
Esc goes back to the theme before. The theme chosen is kept in the
project's state file; a project without one gets a dark theme picked by
a hash of its path, so projects look different from the start. The
status bar's first cell is the project's name on the theme's accent.

A theme colors the whole screen: patty maps every default color and the
16 basic palette entries through the theme when it writes a frame
(`t.colors`), so the panes, the tabs, the status bar, the palette, the
editor (text, cursor line, selection, search matches, gutter, change
marks), the syntax classes, diffs and the embedded terminals' default
and 16 colors all follow it. A program in a terminal tab that asks for
the colors (OSC 10/11/4, as Claude Code and vim do to pick a light or
dark look) is told the theme's. Colors a program gives as 256-color
indexes above 15 or as true colors are shown as given.

| | themes |
|---|---|
| dark | Dracula, Solarized Dark, Gruvbox Dark, Nord, Tokyo Night, Tokyo Night Storm, Tokyo Night Moon, Catppuccin Frappe, Catppuccin Macchiato, Catppuccin Mocha, One Dark, Monokai, Everforest Dark, Rose Pine, Rose Pine Moon, Kanagawa Wave, Kanagawa Dragon, Ayu Dark, Ayu Mirage, GitHub Dark, Material, Material Palenight, Nightfox, Carbonfox, Duskfox, Nordfox, Terafox, Night Owl, Oxocarbon, Sonokai, Gruvbox Material Dark, GitHub Dark Dimmed, Iceberg, Horizon, Poimandres, Moonlight, Zenburn, Tomorrow Night |
| light | Solarized Light, Gruvbox Light, Catppuccin Latte, One Light, Everforest Light, Rose Pine Dawn, Kanagawa Lotus, Ayu Light, GitHub Light, Dayfox, Dawnfox, Light Owl, Iceberg Light, Tomorrow, PaperColor Light, Gruvbox Material Light, Flexoki Light, Alabaster, Melange Light |
| dim | Tokyo Night Day, Seoul256 Light 252, Seoul256 Light 253, Gruvbox Material Light Soft, Everforest Light Soft |

*Dim* themes are light themes on a darker background (about `#c8` to
`#e0`), easy on the eyes in a dim room; a program asking for the colors
(OSC 11) is told the real background, so it picks its light look.

They are one table, `src/themes.pat`: a row per theme with its
interface colors (background, text, panel, cursor line, selection,
muted, accent), ten syntax colors and the terminal's 16 colors, in hex.
Every value is a published one from the theme's own sources (its
palette file, its official terminal, vim or VS Code port), and the
table's docstring says which; a role a source leaves out is a shade of
the theme's own colors, said there too.

### Your own themes

`$XDG_CONFIG_HOME/patedit/themes` (else `~/.config/patedit/themes`)
holds rows of the same form, one per line:

```
# name|group|bg fg panel line sel muted accent|10 syntax colors|16 terminal colors
My Nord|dark|2e3440 d8dee9 3b4252 3b4252 434c5e 616e88 88c0d0|81a1c1 a3be8c 616e88 b48ead 88c0d0 8fbcbb 81a1c1 d08770 d08770 d8dee9|3b4252 bf616a a3be8c ebcb8b 81a1c1 b48ead 88c0d0 e5e9f0 4c566a bf616a a3be8c ebcb8b 81a1c1 b48ead 8fbcbb eceff4
```

The group is `dark`, `light` or `dim`; `#` starts a comment line, blank
lines are skipped. A row named as a built-in theme replaces it; the
others are added after the built-in ones. The palette marks your themes
with `*`. A malformed row is skipped and reported once in the status
bar with its line number; the editor starts all the same. The file is
read at start and again each time the theme palette opens.

The file is read on the machine that draws the screen: with a remote
project (`patedit host:dir`) that is the client, your own machine
(REMOTE.md: the client draws, and the theme is applied there; the
server is only told the colors, to answer the programs that ask).

### The tuner: shaping a theme with the mouse

Alt+X > *Tune color theme (mouse)* starts from the current theme and
previews each change at once on the whole screen, terminals included.
The middle of the screen is the theme as it is.

Hold the left button and move: the place under the pointer sets the
contrast and the tint, and releasing the button keeps them.

- **Up and down: contrast.** The top row gives the most contrast, the
  bottom row the least: the lightness gap between the background and
  panels on one side and the text, syntax and terminal colors on the
  other grows or shrinks, each color keeping its hue.
- **Left and right: tint.** At the left the background, panels, cursor
  line and selection go neutral grey; toward the right they take more
  and more of the theme's main hue (the accent's). Syntax colors keep
  their hues; their chroma follows the tint.
- **Wheel: hue.** Each notch turns every hue by 15°.

The work is done in OKLCH, so lightness, and with it contrast, stays
independent of hue and tint; a color outside sRGB loses chroma until it
fits. The status bar shows the base theme, the contrast, the tint and
the hue turn, the text/background contrast ratio, and the keys:

| key | |
|---|---|
| drag, or the arrows | contrast (up/down) and tint (left/right); the arrows step by 10% |
| wheel, or PageUp/PageDown | turn the hues by 15° |
| Enter | ask for a name (`<base> tuned` by default), append the row to your theme file, select it for the project |
| Esc | back to the theme from before tuning |

The tuner reads the drags that button-event tracking (`?1002h`, on all
the time) reports. It leaves the terminal's any-motion mode (`?1003h`)
alone: switching that mode off is known to leave Ghostty 1.4 reporting
each press at the previous one's place, until it is restarted. Each
frame takes the last of the drags that came, so a fast mouse costs one
recoloring per frame.

## Keys

F1 (or Alt+?, or Alt+X > *Help: keyboard shortcuts*) shows every key
over the screen, grouped by where it works (anywhere, editor, find bar,
sidebar tabs, conflict view, palette, Markdown preview, terminals,
mouse), in two columns on a wide screen; typing filters, Esc or F1
closes. It is generated from the key table the editor dispatches on
(`src/keys.pat`: the bindings of every context, the descriptions, and
the notes for what is not a binding, such as the mouse), so it lists
what the code does. The status bar always ends with *F1 help* (the
last hint to go on a narrow screen).

All bindings are in one table, `src/keys.pat`. *Legacy* says whether
the key reaches patedit through a terminal without the kitty keyboard
protocol — mosh, tmux (which passes Alt as ESC prefix and xterm-style
modified arrows, F-keys and Home/End, but folds Ctrl+Shift+letter into
Ctrl+letter).

### Reserved (taken before the focused pane, terminals included)

Alt + a digit or a letter that shells (readline, zsh) and Claude Code
leave unbound. They arrive as ESC + character in a legacy terminal, so
they all survive mosh and tmux. On macOS the terminal must send Option
as Alt ([Terminals](#terminals) gives each one's setting). A terminal sends the
character the key gives without Shift, so on an AZERTY keyboard Alt+1/2/3
arrive as Alt+& / Alt+é / Alt+": the table binds both.

| key | command | legacy |
|---|---|---|
| Alt+1 / Alt+2 / Alt+3 (AZERTY: Alt+& / Alt+é / Alt+") | focus the sidebar / main pane / terminals (showing it) | yes |
| Alt+S | show/hide the sidebar | yes |
| Alt+J | show/hide the terminals | yes |
| Alt+H / Alt+L | previous / next tab of the focused pane | yes |
| Alt+X | command palette | yes |
| Alt+W | follow mode on/off | yes |
| Alt+Q | quit (twice when files have unsaved edits) | yes |
| F1, Alt+? | the help screen: every key, by where it works | yes |

Not reserved on purpose: Alt+B/F/D/./Backspace (readline word motions,
yank-last-arg; Alt+F opens the search only outside the terminals and the
editor's text), Alt+R (reverse search in shells; Alt+R is replace in the
editor), Alt+P/M/T/V/Enter (Claude Code), Ctrl+anything (shells).

### Editor (main pane focused)

| key | command | legacy |
|---|---|---|
| typing, Enter, Tab, Shift+Tab | insert; new line keeping the indentation (in code one more after `:` `{` `(` `[`; in Markdown a list item, numbered item, task, quote or table row continues, and Enter on an empty one ends it); indent / dedent (the selected lines) | yes |
| Backspace, Delete | delete a cluster (Backspace in the indentation: to the tab stop) | yes |
| Alt+Backspace, Ctrl+Delete | delete a word back / forward | yes |
| Ctrl+Backspace | delete a word back | no (legacy: Backspace) |
| arrows, Home, End, PageUp/Down | move (Home: first non-blank, then column 0) | yes |
| Ctrl+Left/Right, Alt+Left/Right, Alt+B/F | word left / right (Alt+B/F: what macOS terminals send for Option+Left/Right by default, `Esc b` / `Esc f`) | yes |
| Ctrl+Home / Ctrl+End | start / end of the file | yes |
| Shift + any move | select | yes |
| Ctrl+A | select all | yes |
| Ctrl+C / Ctrl+X / Ctrl+V | copy / cut / paste (no selection: the whole line), with the system clipboard of the machine patedit draws on. A mouse selection is copied when the button is released, as in the terminal tabs | yes |
| Cmd+C / Cmd+V | copy / paste with the system clipboard, in a file or a terminal tab; Cmd+V (or Ctrl+V) with an image on the clipboard, in a terminal tab, pastes the image's path (see [Remote files](#remote-files)). Ghostty pastes text itself when it can; when it hands Cmd+V over as a key, patedit reads the clipboard. Other Cmd keys type nothing | Ghostty only |
| Ctrl+Z / Ctrl+Y | undo / redo (typing groups; a reload from disk is one step) | yes |
| Ctrl+Shift+Z | redo | no (use Ctrl+Y) |
| Ctrl+S | save | yes |
| Ctrl+F, F3, Shift+F3 | find bar (Enter next, Esc closes); next / previous | yes |
| Alt+R | find bar with its replace field (see [Find and replace](#find-and-replace); VS Code's Ctrl+H is Backspace in a terminal) | yes |
| Ctrl+G | go to line | yes |
| Ctrl+Shift+F | search the project's files: the sidebar's [Search tab](#search-tab), the one-line selection as its query | no (legacy terminals send Ctrl+F: use Alt+F from the sidebar, or Alt+X) |
| Alt+Z | word wrap on/off for this file (saved per file; on by default) | yes |
| Ctrl+Shift+V | Markdown preview of the file (on the preview: back to the file) | no (legacy terminals send Ctrl+V: use Alt+X > Markdown: open preview) |
| Ctrl+P | go to file (fuzzy) | yes |
| Ctrl+N | new file (a path, under the tree's selected folder) | yes |
| Ctrl+Shift+P | command palette | no (use Alt+X) |
| Ctrl+/ | toggle line comment | no (legacy sends Ctrl+_, also bound) |
| F7 / Shift+F7 | next / previous changed line | yes |
| Ctrl+W | close the tab | yes |
| Ctrl+Q | quit | yes |
| Esc | clear the selection, close the find bar | yes |

Mouse: click places the cursor (Shift+click extends), drag selects (the
view scrolls past the edges), double click a word, triple click (or a
click in the gutter) a line, wheel scrolls (Shift+wheel sideways).

### Find and replace

Ctrl+F opens the find bar under the file, Alt+R (or Alt+X > *Find and
replace*) the same bar with a replace field below the find field; a
single-line selection fills the find field. Typing in the find field
selects the next match from the cursor and counts them; the matches are
marked in the text. A query is plain text: without capitals it ignores
case (ASCII letters), with one it matches the case exactly.

| key (find bar) | |
|---|---|
| Enter, Shift+Enter (find field) | select the next / previous match |
| Enter (replace field) | replace the selected match and select the next (no match selected: select the next) |
| Alt+Enter (replace field), Ctrl+Alt+Enter | replace every match in the file; the status bar says how many. Ctrl+Alt+Enter needs the kitty protocol; Alt+Enter is ESC CR, which mosh and tmux pass |
| Tab, Shift+Tab | move between the find and replace fields |
| Alt+R | show the replace field and go to it; in it, hide it |
| Esc | close the bar |

A replacement is one undo step, and so is a replace-all, however many
matches it changed (Esc, then Ctrl+Z). The `[ Replace ]` and `[ All ]`
buttons at the end of the replace field do the same as Enter and
Alt+Enter; Alt+X > *Replace all* replaces with the bar's two texts.

### Sidebar

Up/Down select, Enter/Space open (a directory folds and unfolds),
Left folds or goes to the parent, Right unfolds, PageUp/PageDown. The
second tab is *Git* in a repository, *Changed* outside one; in the
*Changed* tab Enter opens the file at its first change. Mouse: a click
opens (a file as a preview, a double click keeps it), the wheel scrolls.
Alt+F (or Ctrl+Shift+F) in any of these tabs shows the third tab,
*Search*. Alt+H / Alt+L go round the three tabs.

Ctrl+N (in the sidebar or the editor), or *New file* in Alt+X, asks for
a new file's path, filled with the folder selected in the tree; Enter
makes it, empty, with its missing parent folders, and opens it. *New
folder* in Alt+X does the same for a folder. The tree shows empty
folders too, whoever made them.

A binary file (a PDF, a PowerPoint, Word or Excel file, an image) opens
with the system's default application on Enter or a double click:
`open` on macOS, `xdg-open` elsewhere, or the program named by
`$PATEDIT_OPENER`. Only documents and media open; other files are shown
in the Finder (see [Remote files](#remote-files) for the list). A single
click shows its read-only preview tab. In a remote project the file is
copied to your machine first and opens there.

### Search tab

A search across the project's files, VS Code's. Alt+F (in the sidebar,
in a preview tab, or with no file open), Ctrl+Shift+F (the kitty
protocol: Ghostty directly; mosh and tmux turn it into Ctrl+F, the find
bar), or Alt+X > *Search the project's files* shows the sidebar's third
tab with the focus in its query field, filled with the editor's
one-line selection. In the editor Alt+F stays the word move to the
right: macOS terminals send it for Option+Right. In a terminal tab it is
the program's (readline's forward-word).

The sidebar searching `needle` in the project of
`tests/test_search.pat` (a headless screen, 120x30, outside a
repository):

```
 1   Files │ Changed 0 │ Search │
needle
 3 match(es) in 2 file(s)
b.txt 1
    2 Needle in b
src/a.pat 2
    2 return needle_one
    5 needle_two = 2
```

Typing searches, with the find bar's rule: plain text, a query without
capitals ignores case. The lines holding a match are listed under their
file, with their number, from their first non-blank (from a little
before the match, after a `…`, when it would not show), each match
marked. It searches the files the tree lists, in its order, with the
same ignore rules (`.gitignore`, `.ignore`, the global ones), and leaves
out binary files (a NUL byte, or not UTF-8) and files over 2 MB. The
search runs on a task of pat's pool: the editor stays responsive, lines
show as they are found, the line under the query says how far it got
(*searching 120/476 files*), and each key typed starts a new search,
ending the one in progress. It stops at 2000 lines: the line under the
query says *capped* and the list ends with *stopped at 2000 lines:
refine the query*.

| key (Search tab) | |
|---|---|
| typing, Left/Right, Home/End, Backspace, Ctrl+U, Alt+B/F | edit the query |
| Up/Down, PageUp/PageDown | select a line (or a file's row: its first match) |
| Enter | open the file at the match, the focus in the editor |

Mouse: a click opens the file at the match as a click in the tree opens
a file, the focus staying in the sidebar; the wheel scrolls. The file
opens with the match selected and every match of the query marked, as
the find bar marks them; the query is the find bar's text, so F3 and
Shift+F3 go to the next and previous match, and Esc clears the marks. A
file changed since the search opens on the line's first match, or at
the line's start (the file's last line when the line is gone) with a
message saying the file changed.

Time to the first lines and to the end of the search, on an M-series
Mac (`bench/search.pat`, a release build, the file system's cache warm):

| tree | query | lines | first lines | end |
|---|---|---|---|---|
| pat's repository (476 files, 17 MB) | `def` | 2000 (the cap) | 1.6 ms | 30 ms |
| | `Def` | 527 | 1.4 ms | 47 ms |
| | `fork_safe` | 13 | 1.3 ms | 43 ms |
| | a word found nowhere | 0 | | 45 ms |
| `~/.cargo/registry/src` (37 555 files, 820 MB) | `def` | 2000 (the cap) | 1.6 ms | 97 ms |
| | a word found nowhere | 0 | | 2.3 s |

```
cd bench && pat run search.pat ~/src/pat -- def fork_safe
```

### Git tab

Alt+X > *Sidebar: git* (or a click on *Git*) shows it. git runs as the
`git` command in the project's directory (`git status --porcelain=v2
-z`), whole repository; the tab reads the status again when the watcher
sees a change (at most twice a second), when the repository's index or
HEAD changes (a `git add` or a commit made in a terminal; looked at
every 2 seconds), and after each action. A project outside a repository:
the tab says so.

```
 ⎇ main  ↑1 ↓0
 message: c, then Enter commits
  ✓ Commit  s/u stage S/U all d/D discard

STAGED CHANGES (1)
 A src/new.pat                −
CHANGES (2)
 M src/app.pat              ↶ +
 D old.txt                  ↶ +
UNTRACKED (1)
 U notes.md                 ↶ +
```

| key (Git tab focused) | |
|---|---|
| Up/Down, PageUp/PageDown, Home/End | select a file |
| Enter, Space | its diff in the main pane: a change against the index, a staged file against HEAD, an untracked one whole (a read-only preview tab, `name (working)` or `name (index)`, kept up to date) |
| `s` or `+` | stage the file |
| `u` or `-` | unstage it |
| `S` / `U` | stage every change / unstage everything |
| `d` | discard the file's changes: its working text goes back to the index's (the last commit's when nothing is staged); an untracked file is deleted. A prompt names the file and says it cannot be undone; `y` confirms, any other key keeps it |
| `D` | discard every unstaged file, as `d` does for one (the prompt gives the counts of files restored and of untracked files deleted); staged files are untouched |
| `c` or `m` | write the commit message (Enter or Ctrl+Enter commits, Esc leaves the field) |
| Ctrl+Enter | commit the staged changes with the message |
| Tab | switch the diff shown between "since the last look" and the git one (also Tab in the diff tab itself) |
| `r` | read the status again |
| `p` | push (no upstream yet: `git push -u origin BRANCH`, or the only remote) |
| `P` | pull, fast-forward only (`git pull --ff-only`) |
| `f` | fetch |
| `a` | rerun the push, pull or fetch that needed credentials in a terminal tab, where git can ask for them |

Mouse: a click on a file opens its diff, on the `+`/`−` at the row's
end stages or unstages it, on the `↶` before the `+` discards the file
(same prompt as `d`), on *✓ Commit* commits, in the message field
starts writing. A section title ends in the global buttons: `+` stages
(`−` unstages) every file of the section, and on CHANGES and UNTRACKED a
`↶` discards every file of that section (same prompt, with the count).
Staged rows have only their `−`. Alt+X > *Git: discard changes* (the
selected file) and *Git: discard all changes* (`D`) do the same.

A file open in a tab follows the discard like any change on disk: a tab
without unsaved edits shows the restored text; a tab with unsaved edits
is named in the prompt (*A tab has unsaved edits*) and then offers
`k` (keep yours) / `t` (take the disk's), as for a file the agent
changed under your edits. A deleted untracked file's tab reports *was
deleted on disk*. Ctrl+Enter reaches patedit as Enter in a legacy
terminal (tmux, mosh): Enter in the message field commits there.

#### Push, pull, fetch

`p`, `P`, `f`, the palette's *Git: push / pull / fetch*, or a click on
*↑Push* / *↓Pull* at the end of the branch line. They reach the
network, so they run in the background: the panel and the status bar
say *pushing…* meanwhile, then the outcome (the pushed ref range,
*pulled: Fast-forward*, *fetched*), or why it failed: a push behind the
remote is *rejected* (pull first), a pull that cannot fast-forward says
the branches *diverged* (merge or rebase in a terminal), otherwise git's
last error lines. git never waits for a password: it runs with
`GIT_TERMINAL_PROMPT=0`, ssh in batch mode (`-o BatchMode=yes`, unless
`GIT_SSH_COMMAND` is set), stdin closed. When it fails for credentials,
`a` reruns the command in a terminal tab (not saved with the session),
where the prompt works. After a commit the status bar hints *p pushes*.

#### Changes since the last look

A file changed since you last looked at it (see *Follow mode*) has a
`●` (the theme's accent) before its rows. Enter on such a row opens the
diff since the last look (`name (since look)`), on any other the git
diff; Tab switches between the two. A file changed since the last look
that git does not list (put back to the committed text, say) is listed
under *CHANGED SINCE LAST LOOK*. When HEAD moves (a commit, here or in
a terminal, a checkout, a pull, a reset), every file becomes seen: the
texts last looked at become the current ones, the dots and the gutter
marks clear. The commit HEAD named is kept in the state file, so a
commit made while patedit was closed counts too.

### Conflict view

`k` keep mine (the buffer stays unsaved; Ctrl+S then writes it over the
disk's), `t` take theirs, Up/Down/PageUp/PageDown scroll the diff; the
two buttons are clickable.

### Agent tabs

`+` in the bottom pane (or Alt+X > *New terminal: choose*) lists a
shell, the agents, *New agent…* and, once you type, the typed command
(*Run as agent: ...*). The agents are the default one (`--agent`),
Claude Code (`claude`), Codex (`codex`), Mistral's Vibe (`vibe`), then
the lines of `~/.config/patedit/agents`
(`$XDG_CONFIG_HOME/patedit/agents`), one agent per line:

```
# name: start command | resume command
Claude Work: claude-work --session-id {session} | claude-work --resume {session}
aider --yes
```

The name (before `: `; letters, digits, spaces, `-_.+()@`) and the
resume command (after ` | `) are optional; `#` starts a comment. A named
agent shows in the list by its name and its tabs carry it; the others
are named after their program (`claude`, `claude 2`, ...). Any number
run at once.

*New agent…* (also Alt+X > *New agent*) opens a form: the name, the
start command (prefilled `claude --session-id {session}`) and the
resume command (prefilled `claude --resume {session}`). Tab, Shift+Tab,
Up and Down move between the fields; Enter appends the agent to the
file (the form says what is missing: a name, a start command), Esc
cancels. Alt+X > *Agents: edit the list* opens the file in a tab, to
edit or delete an agent.

`{session}` in an agent's commands becomes a fresh UUID of the tab's
when it starts, and the same UUID in its resume command: each tab comes
back to its own conversation. The resume command falls back to the
start command (`resume || start`), for a session never written to.

Agent commands (the configured, built-in and typed ones; not the shell
tab) run in your shell, interactively — `$SHELL -ic 'command'` — so the
aliases and functions of its rc file are found (zsh's `.zshrc`, bash's
`.bashrc`). Define them there: an interactive shell does not read the
login files (`.bash_profile`, `.zprofile`, `.profile`), where macOS's
terminals, which start login shells, also find them. An alias kept in
`.bash_profile` is found once `.bash_profile` sources `.bashrc` and the
alias moves there. An alias per Claude subscription, such as

```
alias claude-work='CLAUDE_CONFIG_DIR=~/.claude-work claude'
```

works as the agent's command. The command is passed as one
single-quoted word, so its quotes and `$` reach your shell unchanged.

Each tab is saved with the command that resumes it when the project
reopens:

| agent | started with | reopened with |
|---|---|---|
| Claude Code | `claude --session-id <a new UUID>` | `claude --resume <that UUID>` (or a new session of that id when it has none yet), so several Claude tabs each come back to their own conversation |
| Codex | `codex` | `codex resume --last` (its latest session in the folder) |
| Vibe | `vibe` | `vibe --continue` (its last session in this folder) |
| configured | the line's command (`{session}`: a new UUID) | its `| resume` command (`{session}`: that UUID), else the command again |
| typed | the command | the command again |

A `claude` command that already names its session (`--resume`,
`--continue`, `--session-id`) keeps it. Codex and Vibe take no session
id at their start, so two tabs of one of them both resume the folder's
latest session.

### Terminals

A focused terminal gets every key except the reserved ones, encoded as
a legacy xterm sends them (Ctrl+letter as control bytes, Alt as an ESC
prefix, modified arrows and F-keys as `CSI 1;m X`, application cursor
keys when the program set DECCKM, Shift+Tab as `CSI Z`, Shift+Enter as
ESC CR — Claude Code's new line). A program that pushes the kitty
keyboard protocol (the terminal answers its `CSI ? u` query) gets its
first level, disambiguation: Esc as `CSI 27 u`, Ctrl or Alt with a
character and Enter, Tab, Backspace or Space with a modifier as `CSI
code ; mods u` (Shift+Enter is then `CSI 13;2u`). Pastes are bracketed when the program
turned bracketed paste on. Focus changes are reported when it asked
(mode 1004).

Mouse: when the program turned mouse reporting on (`vim`, `htop`), it
gets clicks, drags and the wheel in its own coordinates (SGR or X10, in
the tracking mode it chose); hold Shift to select instead. Otherwise a
drag selects (copied to the system clipboard on release; Cmd+C copies
it too), the wheel scrolls the history (up to 20 000 lines; in a
full-screen program without the mouse it sends arrow keys), and typing
returns to the live screen. What the program puts on the clipboard (OSC
52) is asked about in the status bar first: its first line and its
size, Enter puts it on the clipboard, Esc refuses it. A program's copy
over 64 KiB is refused.
When the program ends, the tab says so and Enter restarts it.

Synchronized output (DEC mode 2026) is honoured: a redraw a program
writes between `CSI ? 2026 h` and `CSI ? 2026 l` is applied to the
screen at once (or after 150 ms without the end), so no frame shows it
half done. Claude Code wraps its redraws only in the terminals it
recognizes by name; patedit's terminals set
`CLAUDE_CODE_FORCE_SYNC_OUTPUT=1`, which asks it to. Measured with a box
redrawn 8 times in two writes 50 ms apart (`tests/test_flicker.pat`):
wrapped, 0 of 131 frames showed a half-drawn box; unwrapped, 71 of 140
did — the flicker of Claude Code's input box in an agent tab.

## Follow mode and "last look"

The project is scanned every second (a task of pat's pool walking it,
honoring the ignore files as git reads them: `.gitignore` and `.ignore`
files, the parents' ones, `.git/info/exclude` and the global
`~/.config/git/ignore`; `.git` left out, symbolic links not followed).
A scan of a large tree pauses longer after it: at least four times its
own duration, so the watcher takes at most a fifth of a core. When a file changes:

- a buffer without unsaved edits takes the new text silently (an
  undoable step, the cursor kept); one with unsaved edits switches to
  the conflict view;
- a pinned tab (Alt+P in the main pane or a double click on its title,
  📌 in its title) stays shown:
  follow mode still reloads the files the agent writes and lists them,
  and names the last in the status bar, without switching tabs; the pin
  is kept in the state file;
- with follow mode on, the file is shown in a preview tab, scrolled to
  its first changed line — unless you typed in the editor during the
  last 3 seconds (the shown file is then left alone). Follow mode never
  moves the keyboard focus: typing to the agent goes on;
- the lines changed since your *last look* are marked, and the file is
  marked in the *Git* tab (listed under *Changed* outside a
  repository). A last look is: leaving a file you had in
  front of you for at least a second (switching tabs or files
  yourself — follow mode switching does not count), closing it, or
  *Mark file as seen* in the palette. Your own edits are changes too,
  until the next look. The text of a file never opened is its text when
  patedit started (the watcher keeps it, for files up to 2 MB).

## Remote projects

```
patedit lab:~/devel/x        # a directory on lab, through ssh alias `lab`
patedit lab:                 # the projects on lab, to choose from
```

The editor runs on your machine and draws there; the project's server
runs on the host and holds the files, the terminals, the agents, git and
the search. A host is reached when `ssh lab` works: nothing is installed
or configured there by hand, and nothing is written outside
`~/.cache/patedit/`.

- **Deployment.** At each connection the client asks the host its system
  (`uname -sm`) and the checksum of the server binary in
  `~/.cache/patedit/<version>/`. When the binary is missing, or another
  build, the client copies it through ssh; the host checks its SHA-256
  against the client's before making it executable. The client carries
  the server binaries of its own version in `servers/` beside it (the
  release archives hold them: Linux x86-64, macOS ARM64); a client sends
  itself to a host of its own system. For development,
  `--server-binary` names a freshly cross-compiled one (`pat build
  --release --target x86_64-linux`).
- **The session outlives the connection.** The first connection starts
  `patedit --serve <dir>` on the host, detached; it listens on
  `~/.cache/patedit/run/<key>.sock` (`<key>`: 16 hex digits of the
  SHA-256 of the project's path). Each connection runs `ssh lab
  patedit --attach <dir>`, which joins ssh to that socket. Closing the
  client, a dropped connection or the machine going to sleep only
  detach it: the terminals and agents go on, with no time limit.
  `patedit lab:dir` joins the session again: its terminals as they are,
  its open files, the unsaved edits. **Alt+Q** (or the Quit command)
  ends the session, after the usual question about unsaved files.
- **One client at a time.** A new attach takes the session over; the
  previous client says it was detached and exits.
- **Reconnection.** The client sends a heartbeat every second and takes
  a connection silent for 3 s (or closed) as dropped. It then shows a
  thin "reconnecting" bar in place of the status bar, keeps the screen,
  and keeps taking typing in the files (sent once connected). Terminal
  input is held up to 16 KB and refused past that with a message. It
  tries again at once, then after a delay doubling from 0.5 s to 5 s at
  most; after the machine slept (a jump of the clock), at once. On
  reconnection the session goes on where it was: what was not
  acknowledged is sent again, nothing is drawn anew.
- **`patedit lab:`** lists the host's projects: those whose server runs,
  then those opened before (their state file kept), most recent first.
  Typing narrows the list, Up and Down move, Enter opens one.

The client's ssh runs with `-T -e none`; after the first connection it
adds `BatchMode=yes` (no one can answer a password prompt while the
editor draws): use keys, or a `ControlMaster`.

## Remote files

In a remote project, the clipboard, an image pasted and a file opened
all belong to the machine you work on; nothing is set up for them.

- **Copy and paste.** A selection in a file or a terminal goes to your
  machine's clipboard (`pbcopy`; `wl-copy` or `xclip` on Linux), and
  Cmd+V pastes it, bracketed when the program asked for it. A program's
  own copy (OSC 52) is asked about first, as in a local terminal.
- **An image.** Cmd+V or Ctrl+V in a terminal tab with an image on the
  clipboard (a screenshot) copies it to the server as
  `~/.cache/patedit/paste/<sha256>.png` and pastes that path into the
  program: Claude Code reads an image given as a path. Images there
  older than 7 days are removed. The image is read on macOS. With text
  on the clipboard, Ctrl+V goes to the program as usual.
- **Opening a file.** A binary file opened (Enter or a double click) or
  a link to one in the Markdown preview is copied over the connection
  (512 MiB at most) to `~/Library/Caches/patedit/open/` on macOS
  (`$XDG_CACHE_HOME/patedit/open` on Linux; copies older than a day
  removed), then handed to `open`. Edits to the copy stay on your
  machine. Only documents and media open: `pdf png jpg jpeg gif webp
  heic tiff bmp svg mp4 mov m4a mp3 wav csv txt docx xlsx pptx html`,
  whatever the case. Other files are shown in the Finder (refused off
  macOS); the copies are marked as downloaded, so macOS asks before
  running anything. Web links: `http`, `https` and `mailto`. The same
  rule holds for a local project's files.

**Upgrading from an earlier patedit.** `--open-server` is gone, with the
setup it needed. Unload and delete its launchd agents
(`launchctl unload` then remove
`~/Library/LaunchAgents/org.example.patedit-open.plist` and any
`org.example.patedit-forward-*.plist`), and remove the `RemoteForward`
lines for `.patedit-open.sock` (and any `Host *-open` alias carrying
them) from `~/.ssh/config`.

## State file

`~/.local/state/patedit/<project path with / as %>/` (or
`$XDG_STATE_HOME/patedit/...`):

- `state.json`: pane sizes (`side_frac`, `term_frac`: fractions of
  the window; a file from an older patedit, with `side_w` and `term_h`
  in cells, reads too, its sizes made fractions of the window it opens
  on) and visibility, the focused pane, the
  sidebar's tab (the Search tab as `search` with its query,
  `search_query`, and `side_tab` 0, so a patedit without the tab shows
  Files), follow mode, the chosen theme, the open files (preview or not) and the
  shown one (a Markdown preview or Git diff tab is not kept: the shown
  one is then its file, or the file tab before it), every file's cursor and scroll (kept when it closes), the
  tree's open directories, the changed files, the terminal tabs (name,
  kind, command, resume command);
- `term-N.log`: each terminal's history and screen, with colors;
- `seen-N.txt`: the text last looked at of each changed file.

It is written on quit and every minute. Reopening restores everything,
starts each terminal tab again (the agent with its resume command) and
shows its saved history above the new session, under a
`──── restored session ────` line. Unsaved buffer contents are not kept
(quitting with unsaved files asks twice).

## Testing

```
cd tests && pat test
```

124 headless tests (patty's headless terminal: injected keys, mouse and
pastes, text snapshots of the screen and cell styles): find and replace
(Enter, Alt+Enter and the All button, each one undo step, the case
rule, Tab between the fields); the Search tab (the files the tree lists,
binary and large files left out, the lines under their files, Enter and
a click opening a match marked, a new query dropping the search in
progress, the cap, a result whose file changed, Ctrl+Shift+F and Alt+F
where they apply, the tab and query in the state file); the themes (the
table, the default from the path, the palette's preview, Enter and Esc,
the theme saved and restored, the colors reaching the screen), the
project's name in the status bar; the Git tab against real repositories
(sections and letters, diffs of a change and of a staged file, staging,
unstaging, discarding with its confirmation, committing by key and by
click, refreshing, a project outside a repository); agent tabs (the
`+` list, two typed agents side by side, their resume commands saved and
restored, Claude Code's session ids; `{session}` in both commands, named
and unnamed lines of the agents file, the *New agent* form saving to it
and the saved agent's tab resuming by its id; aliases and functions of
a `.zshrc` and a `.bashrc` found through `$SHELL -ic`, in a tab too;
the quoting); the shown tab restored after a preview tab; synchronized output (no half-drawn
frame); soft wrap (rows, Up/Down, Home/End, clicks, selection and
search across rows, Alt+Z saved); the Git tab's marks of changes since
the last look, its diffs and Tab, the reset when HEAD moves, an old
state file; push, pull and fetch against a bare repository (upstream
set, ref range, fast-forward, rejected, diverged); the help screen (every
binding listed, F1, filtering, the status bar's hint); the Markdown
preview (blocks, inline styles, OSC 8 links, live edits and disk, a
narrow table); highlighting of Markdown (fenced Rust included), TOML, YAML,
CSV and TSV (columns, header, quoting, a 200 000-line file); the rope, edits,
selection, undo/redo, unicode cluster moves, indentation, find, diffs,
JSON; the three panes with tabs, drag-resize and hide; tabs moved by
dragging their titles (the shown, pinned and preview tabs kept, the
state file's order); follow mode,
marks, the changed list and the last look; the conflict view (both
ways) and the silent reload; terminals running `sh`: an `echo` round
trip, resizing (`stty size`), key routing, the kitty protocol's
negotiation and encoding, (reserved keys stay, Ctrl+P,
letters and arrows reach `od -c`), SGR mouse reports, OSC 52 from the program (asked about, refused, accepted, over 64 KiB), the wheel through the history; the key and mouse
encodings; state save and restore with a terminal history; the palette,
find and go-to-line; highlighting; a 10 MB file opening, scrolling and
taking an edit; two fuzz runs of random keys, clicks, drags and wheel
turns (the editor, the whole app), undo bringing the text back; the
protocol through a link that drops, repeats, delays and reorders frames;
remote projects without a network: the stream transport through pipes
(lossy, cut and mended, terminal input held then refused), `--serve` and
`--attach` on a socket in a temporary directory (a client leaving, a new
one joining the terminals and the unsaved edit, a takeover, quit ending
the server), the project list; what may open (each extension, case,
bidi controls, a leading `-`, a name with `/`), files fetched and images
pasted through the link in process and through pipes, lossy too. `test_remote.pat` runs `pat build` for
the binary it attaches through.

Verified by hand in a real pty under tmux 3.8 (the screens above): the
agent tab running `claude` (its trust prompt answered with forwarded
arrows and Esc, then Claude Code's prompt with `/help` completion), a
shell in a second tab, `top` in a third; an external process editing a
file shown by follow mode; SGR mouse bytes (`tmux send-keys -H`)
clicking tree rows, the `+` tab, placing the cursor, dragging the
sidebar border, selecting text (the selection reached tmux's buffer
through OSC 52); the wheel scrolling a shell's history; Alt keys sent as
ESC-prefixed bytes; `stty -a` identical before and after.

The watcher's walk has a benchmark, `bench/walk.pat`: the time a walk
takes on the trees given, per file, and with `--max-us N` a failure past
N microseconds a file:

```
cd bench && pat run walk.pat --max-us 40 /opt/homebrew ~/src/pat
```

On an M-series Mac it walks /opt/homebrew (3 350 files, a 233-line
`.gitignore`) in 60 ms, 18 µs a file, and 37 555 files in 500 ms (one
`lstat` an entry); the Rust walk it replaced took 33 ms and 509 ms.

## Implementation

| | |
|---|---|
| `src/main.pat` | the command line and the loop |
| `src/app.pat` | the editor: panes, commands, follow mode, the state file |
| `src/keys.pat` | the key table and the palette's commands |
| `src/doc.pat`, `src/textbuf.pat` | a document (cursor, selection, undo groups, grapheme moves) over a two-level rope of lines (chunks of 256-512 lines) |
| `src/editview.pat` | drawing a document: gutter, highlighting, selection, matches |
| `src/termtab.pat` | a terminal tab: drawing the emulator's cells, key/mouse/paste encoding |
| `src/highlight.pat` | the lexer (pat, diffs, CSV/TSV columns, and Rust/Python beyond 4 MB), languages by file name |
| `src/theme.pat`, `src/themes.pat` | themes: the colors' roles, the default from the project's path; the table of palettes |
| `src/diff.pat` | Myers line diffs, unified diffs, gutter marks |
| `src/git.pat`, `src/gitpanel.pat` | the `git` command: status, diff sides, stage, unstage, discard, commit; the Git tab |
| `src/palette.pat` | the palette and its fuzzy filter |
| `src/mdrender.pat` | Markdown to styled rows (the preview) |
| `src/wrap.pat` | soft wrap: a line's screen rows |
| `src/help.pat` | the help screen, from the key table |
| `src/agents.pat` | the agents a terminal tab runs, their session and resume commands, the agents file, the interactive shell line |
| `src/agentform.pat` | the *New agent* form |
| `src/json.pat` | JSON for the state file |
| `src/files.pat` | a path's state, the binary test, atomic saves (keeping the mode), over `std.fs` |
| `src/clipboard.pat`, `src/localopen.pat` | the client machine's clipboard (text through its tools, an image through `native/mac.c`); what may open on it, the copies fetched from a server, the images pasted to it |
| `src/watcher.pat`, `src/ignore.pat` | the project scan every second on a pool task (files, empty folders, changes, first-seen texts); git's ignore rules |
| `src/proto.pat`, `src/sync.pat` | the protocol's frames and fields; each end's numbered stream and states (sync.pat) |
| `src/server.pat`, `src/client.pat` | the server's side (files, terminals, git, search, the state file) and the client's end of the connection |
| `src/transport.pat`, `src/stream.pat` | what carries the frames: the server in the process (local use), or a stream over ssh with its reconnection (stream.pat: descriptors over std.process, the hello, the heartbeat) |
| `src/serve.pat` | `--serve`, `--attach` and `--list`: a project's server in a process of its own, on a Unix socket |
| `src/remote.pat` | `host:dir` on the client: deployment, the connection's command, the project list |
| `native/mac.c` | the macOS clipboard's image (AppKit's NSPasteboard, through the Objective-C runtime) and the quarantine mark |
| `src/native.pat` | the terminals: a `patty.vt` emulator and a `std.pty` pty per tab, a pool task reading each program's output for the loop; the wake descriptor |
| `native/hl.c`, `native/vendor/` | the highlighting in C over tree-sitter (its sources fetched by `tools/vendor.sh`) |

patty gained `take_events` (the events no widget took, for a program
that routes input itself) and `wake_fd` (a pipe whose write ends the
frame's wait): terminal output and watcher news wake the loop, so an
idle patedit sleeps instead of polling.

## Limits (v1)

- One window of each pane; no split editors.
- Inner programs get the kitty keyboard protocol's first level only
  (disambiguation): no key release events, no alternate keys, no
  "report all keys" mode; a key patedit receives in legacy form (mosh,
  tmux) carries only the modifiers that form had.
- Changes made while patedit was closed are marked only for files that
  were in the changed list when it quit.
- Unsaved buffers are not saved in the state file.
- Highlighting: tree-sitter for Rust, Python, Markdown, TOML and YAML
  (re-parsed whole after a change, debounced beyond 200 KB, off beyond
  4 MB, where the lexer takes over for Rust and Python and the others
  show plain); a lexer for pat; CSV and TSV by column. Markdown's
  fenced code is highlighted in Rust, Python, TOML or YAML; other
  languages show in the code color.
- No soft wrap, no multiple cursors, no regular expressions in find,
  replace and search, no replace across files, no LSP.
- Tabs show as 4 columns; files are UTF-8 (others open read-only);
  CR LF files keep CR LF.
- The watcher polls every second (no fsevents/inotify), so changes show
  up to a second late (on a tree whose scan takes over 250 ms, four
  times the scan's duration: about 2.7 s at 37 000 files); files larger than 64 MB are not opened.
- macOS and Linux.

What could lift some of these, noted for when the need arises:
[ENHANCEMENTS.md](ENHANCEMENTS.md).

## License

Licensed under either of

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <http://www.apache.org/licenses/LICENSE-2.0>)
- MIT license ([LICENSE-MIT](LICENSE-MIT) or
  <http://opensource.org/licenses/MIT>)

at your option.

### Contribution

Unless you explicitly state otherwise, any contribution intentionally
submitted for inclusion in the work by you, as defined in the Apache-2.0
license, shall be dual licensed as above, without any additional terms or
conditions.
