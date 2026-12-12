"""patedit.keys: every key binding, in one table.

A binding ties a key (patty's spec: "ctrl+s", "alt+1", "shift+up") to a
command in a context:

- "global": reserved keys, taken before any pane sees them — also
  while a terminal has the focus. They are Alt + a letter or a digit
  (ESC then the character in a legacy terminal, so they pass through
  tmux and mosh), chosen among those shells and coding agents leave
  unbound;
- "editor": the main pane's editing keys (VS Code's);
- "tree": the sidebar's Files tab; "sidebar": its Files, Changed and
  Git tabs; "search": its Search tab;
- "conflict": the main pane while it shows a file changed on disk under
  unsaved edits.

A focused terminal gets every key but the global ones. `legacy` says
whether the key reaches patedit through a legacy terminal (mosh, tmux
without extended keys): Ctrl+Shift+letter arrives as Ctrl+letter there,
so each such binding has a legacy-safe twin.
"""

@clone
class Binding:
    """A key bound to a command.

    key: the key, as patty's `Event.spec` writes it.
    command: the command's name.
    context: "global", "editor", "tree" or "conflict".
    legacy: whether the key survives a legacy terminal (mosh, tmux).
    """
    key: str
    command: str
    context: str
    legacy: bool = true

@clone
class Command:
    """A command the palette lists.

    name: its name (what bindings name).
    title: what the palette shows.
    """
    name: str
    title: str

def bindings() -> list[Binding]:
    """The key table.

    returns: every binding, the reserved ones first.
    """
    return [
        # reserved: taken before the focused pane, terminals included
        Binding("alt+1", "focus_side", "global"),
        Binding("alt+2", "focus_main", "global"),
        Binding("alt+3", "focus_term", "global"),
        # the same keys on an AZERTY keyboard, whose digit row gives & é " without Shift
        Binding("alt+&", "focus_side", "global"),
        Binding("alt+é", "focus_main", "global"),
        Binding("alt+\"", "focus_term", "global"),
        Binding("alt+s", "toggle_side", "global"),
        Binding("alt+j", "toggle_term", "global"),
        Binding("alt+h", "prev_tab", "global"),
        Binding("alt+l", "next_tab", "global"),
        Binding("alt+x", "palette_commands", "global"),
        Binding("alt+w", "toggle_follow", "global"),
        Binding("alt+q", "quit", "global"),
        Binding("f1", "help", "global"),
        Binding("alt+?", "help", "global"),
        # the editor
        Binding("ctrl+s", "save", "editor"),
        Binding("alt+p", "toggle_pin", "editor"),
        Binding("ctrl+z", "undo", "editor"),
        Binding("ctrl+y", "redo", "editor"),
        Binding("ctrl+shift+z", "redo", "editor", false),
        Binding("ctrl+c", "copy", "editor"),
        Binding("ctrl+x", "cut", "editor"),
        Binding("ctrl+v", "paste", "editor"),
        Binding("ctrl+a", "select_all", "editor"),
        Binding("ctrl+f", "find", "editor"),
        # VS Code's Ctrl+H is Backspace in a terminal
        Binding("alt+r", "replace", "editor"),
        # the project search; Alt+F stays the word move here (what macOS
        # terminals send for Option+Right), it opens the search elsewhere
        Binding("ctrl+shift+f", "search", "editor", false),
        Binding("f3", "find_next", "editor"),
        Binding("shift+f3", "find_prev", "editor"),
        Binding("ctrl+g", "goto_line", "editor"),
        Binding("ctrl+w", "close_tab", "editor"),
        Binding("ctrl+p", "palette_files", "editor"),
        Binding("ctrl+n", "new_file", "editor"),
        Binding("ctrl+shift+p", "palette_commands", "editor", false),
        Binding("ctrl+q", "quit", "editor"),
        Binding("ctrl+/", "toggle_comment", "editor", false),
        Binding("ctrl+_", "toggle_comment", "editor"),
        Binding("f7", "next_change", "editor"),
        Binding("alt+z", "toggle_wrap", "editor"),
        Binding("ctrl+shift+v", "md_preview", "editor", false),
        Binding("alt+v", "md_preview", "editor"),
        Binding("shift+f7", "prev_change", "editor"),
        Binding("left", "left", "editor"),
        Binding("right", "right", "editor"),
        Binding("up", "up", "editor"),
        Binding("down", "down", "editor"),
        Binding("shift+left", "select_left", "editor"),
        Binding("shift+right", "select_right", "editor"),
        Binding("shift+up", "select_up", "editor"),
        Binding("shift+down", "select_down", "editor"),
        Binding("ctrl+left", "word_left", "editor"),
        Binding("ctrl+right", "word_right", "editor"),
        Binding("alt+left", "word_left", "editor"),
        Binding("alt+right", "word_right", "editor"),
        # Option+Left/Right as terminals send them by default (Ghostty, iTerm2,
        # Terminal.app): Esc b / Esc f, readline's word moves
        Binding("alt+b", "word_left", "editor"),
        Binding("alt+f", "word_right", "editor"),
        Binding("ctrl+shift+left", "select_word_left", "editor"),
        Binding("ctrl+shift+right", "select_word_right", "editor"),
        Binding("alt+shift+left", "select_word_left", "editor"),
        Binding("alt+shift+right", "select_word_right", "editor"),
        Binding("home", "home", "editor"),
        Binding("end", "end", "editor"),
        Binding("shift+home", "select_home", "editor"),
        Binding("shift+end", "select_end", "editor"),
        Binding("ctrl+home", "doc_start", "editor"),
        Binding("ctrl+end", "doc_end", "editor"),
        Binding("ctrl+shift+home", "select_doc_start", "editor"),
        Binding("ctrl+shift+end", "select_doc_end", "editor"),
        Binding("pageup", "page_up", "editor"),
        Binding("pagedown", "page_down", "editor"),
        Binding("shift+pageup", "select_page_up", "editor"),
        Binding("shift+pagedown", "select_page_down", "editor"),
        Binding("backspace", "backspace", "editor"),
        Binding("shift+backspace", "backspace", "editor"),
        Binding("delete", "delete", "editor"),
        Binding("ctrl+backspace", "delete_word_back", "editor", false),
        Binding("alt+backspace", "delete_word_back", "editor"),
        Binding("ctrl+delete", "delete_word_forward", "editor"),
        Binding("enter", "newline", "editor"),
        Binding("tab", "indent", "editor"),
        Binding("shift+tab", "dedent", "editor"),
        Binding("esc", "escape", "editor"),
        # the sidebar
        Binding("up", "tree_up", "tree"),
        Binding("down", "tree_down", "tree"),
        Binding("left", "tree_collapse", "tree"),
        Binding("right", "tree_expand", "tree"),
        Binding("enter", "tree_open", "tree"),
        Binding("space", "tree_open", "tree"),
        Binding("pageup", "tree_page_up", "tree"),
        Binding("pagedown", "tree_page_down", "tree"),
        Binding("ctrl+p", "palette_files", "tree"),
        Binding("ctrl+n", "new_file", "tree"),
        Binding("ctrl+q", "quit", "tree"),
        # every sidebar tab but Search (whose query field takes Alt+F as a
        # word move)
        Binding("alt+f", "search", "sidebar"),
        Binding("ctrl+shift+f", "search", "sidebar", false),
        # the sidebar's Search tab (the other keys edit its query)
        Binding("up", "search_up", "search"),
        Binding("down", "search_down", "search"),
        Binding("pageup", "search_page_up", "search"),
        Binding("pagedown", "search_page_down", "search"),
        Binding("enter", "search_open", "search"),
        Binding("ctrl+p", "palette_files", "search"),
        Binding("ctrl+q", "quit", "search"),
        # the sidebar's Changed tab (outside a repository)
        Binding("up", "changed_up", "changed"),
        Binding("down", "changed_down", "changed"),
        Binding("enter", "changed_open", "changed"),
        Binding("space", "changed_open", "changed"),
        # the sidebar's Git tab (letters are matched as typed: S is Shift+s)
        Binding("up", "git_up", "git"),
        Binding("down", "git_down", "git"),
        Binding("pageup", "git_page_up", "git"),
        Binding("pagedown", "git_page_down", "git"),
        Binding("home", "git_first", "git"),
        Binding("end", "git_last", "git"),
        Binding("enter", "git_open", "git"),
        Binding("space", "git_open", "git"),
        Binding("tab", "git_toggle_diff", "git"),
        Binding("s", "git_stage", "git"),
        Binding("+", "git_stage", "git"),
        Binding("u", "git_unstage", "git"),
        Binding("-", "git_unstage", "git"),
        Binding("S", "git_stage_all", "git"),
        Binding("U", "git_unstage_all", "git"),
        Binding("d", "git_discard", "git"),
        Binding("D", "git_discard_all", "git"),
        Binding("c", "git_message", "git"),
        Binding("m", "git_message", "git"),
        Binding("ctrl+enter", "git_commit", "git", false),
        Binding("p", "git_push", "git"),
        Binding("P", "git_pull", "git"),
        Binding("f", "git_fetch", "git"),
        Binding("a", "git_retry_term", "git"),
        Binding("r", "git_refresh", "git"),
        # the palette
        Binding("up", "palette_up", "palette"),
        Binding("down", "palette_down", "palette"),
        Binding("pageup", "palette_page_up", "palette"),
        Binding("pagedown", "palette_page_down", "palette"),
        Binding("enter", "palette_run", "palette"),
        Binding("esc", "palette_close", "palette"),
        # the find bar
        Binding("enter", "find_next", "find"),
        Binding("shift+enter", "find_prev", "find"),
        Binding("esc", "find_close", "find"),
        Binding("tab", "find_field", "find"),
        Binding("shift+tab", "find_field", "find"),
        Binding("alt+r", "replace", "find"),
        # the find bar's replace field
        Binding("enter", "replace_next", "replace"),
        Binding("alt+enter", "replace_all", "replace"),
        Binding("ctrl+alt+enter", "replace_all", "replace", false),
        Binding("tab", "find_field", "replace"),
        Binding("shift+tab", "find_field", "replace"),
        Binding("alt+r", "replace", "replace"),
        Binding("esc", "find_close", "replace"),
        # the Markdown preview
        Binding("up", "preview_up", "preview"),
        Binding("down", "preview_down", "preview"),
        Binding("pageup", "preview_page_up", "preview"),
        Binding("pagedown", "preview_page_down", "preview"),
        Binding("space", "preview_page_down", "preview"),
        Binding("left", "preview_left", "preview"),
        Binding("right", "preview_right", "preview"),
        Binding("home", "preview_top", "preview"),
        Binding("ctrl+home", "preview_top", "preview"),
        Binding("end", "preview_bottom", "preview"),
        Binding("ctrl+end", "preview_bottom", "preview"),
        Binding("ctrl+w", "close_tab", "preview"),
        Binding("ctrl+p", "palette_files", "preview"),
        Binding("ctrl+c", "preview_copy", "preview"),
        Binding("alt+p", "toggle_pin", "preview"),
        Binding("ctrl+a", "preview_select_all", "preview"),
        Binding("alt+f", "search", "preview"),
        Binding("ctrl+shift+f", "search", "preview", false),
        # the help screen
        Binding("esc", "help_close", "help"),
        Binding("f1", "help_close", "help"),
        Binding("up", "help_up", "help"),
        Binding("down", "help_down", "help"),
        Binding("pageup", "help_page_up", "help"),
        Binding("pagedown", "help_page_down", "help"),
        # a terminal tab
        Binding("enter", "term_restart", "terminal"),
        # a file changed on disk under unsaved edits
        Binding("k", "keep_mine", "conflict"),
        Binding("t", "take_theirs", "conflict"),
        Binding("up", "conflict_up", "conflict"),
        Binding("down", "conflict_down", "conflict"),
        Binding("pageup", "conflict_page_up", "conflict"),
        Binding("pagedown", "conflict_page_down", "conflict"),
    ]

def commands() -> list[Command]:
    """The commands the palette lists, in its order.

    returns: the commands.
    """
    return [
        Command("palette_files", "Go to file"),
        Command("new_file", "New file"),
        Command("new_folder", "New folder"),
        Command("save", "Save"),
        Command("save_all", "Save all"),
        Command("find", "Find"),
        Command("replace", "Find and replace"),
        Command("replace_all", "Replace all (the find bar's texts, in this file)"),
        Command("search", "Search the project's files (sidebar)"),
        Command("goto_line", "Go to line"),
        Command("close_tab", "Close tab"),
        Command("undo", "Undo"),
        Command("redo", "Redo"),
        Command("toggle_follow", "Toggle follow mode"),
        Command("toggle_pin", "Pin / unpin the tab (follow mode leaves a pinned tab shown)"),
        Command("mark_seen", "Mark file as seen (clear change markers)"),
        Command("mark_all_seen", "Mark all files as seen"),
        Command("next_change", "Next change"),
        Command("prev_change", "Previous change"),
        Command("focus_side", "Focus sidebar"),
        Command("focus_main", "Focus editor"),
        Command("focus_term", "Focus terminals"),
        Command("toggle_side", "Show/hide sidebar"),
        Command("toggle_term", "Show/hide terminals"),
        Command("side_files", "Sidebar: files"),
        Command("side_changes", "Sidebar: changed files"),
        Command("side_git", "Sidebar: git (source control)"),
        Command("git_refresh", "Git: refresh"),
        Command("git_stage_all", "Git: stage all changes"),
        Command("git_discard", "Git: discard changes (the selected file)"),
        Command("git_discard_all", "Git: discard all changes"),
        Command("git_commit", "Git: commit"),
        Command("git_push", "Git: push"),
        Command("git_pull", "Git: pull (fast-forward only)"),
        Command("git_fetch", "Git: fetch"),
        Command("new_shell", "New terminal: shell"),
        Command("new_agent", "New terminal: agent"),
        Command("new_terminal", "New terminal: choose (shell, an agent, a command)"),
        Command("add_agent", "New agent: name, start and resume commands (saved to the agents list)"),
        Command("edit_agents", "Agents: edit the list (~/.config/patedit/agents)"),
        Command("restart_term", "Restart terminal"),
        Command("close_term", "Close terminal"),
        Command("choose_theme", "Color theme (this project)"),
        Command("tune_theme", "Tune color theme (mouse)"),
        Command("toggle_comment", "Toggle line comment"),
        Command("toggle_wrap", "Toggle word wrap (this file)"),
        Command("md_preview", "Preview (Markdown, CSV, TSV)"),
        Command("md_preview_side", "Preview to the side (Markdown, CSV, TSV)"),
        Command("help", "Help: keyboard shortcuts"),
        Command("select_all", "Select all"),
        Command("keep_mine", "Conflict: keep my version"),
        Command("take_theirs", "Conflict: take the version on disk"),
        Command("reload", "Reload file from disk"),
        Command("save_state", "Save session state"),
        Command("quit", "Quit"),
    ]

def key_for(command: str) -> str:
    """The first key bound to a command (shown beside it).

    command: the command's name.
    returns: the key, "" when none.
    """
    for b in bindings():
        if b.command == command:
            return b.key
    return ""

def keys_of(context: str, command: str) -> list[str]:
    """The keys bound to a command in a context.

    context: the context.
    command: the command.
    returns: the keys.
    """
    var out: list[str] = []
    for b in bindings():
        if b.context == context and b.command == command:
            out.append(b.key)
    return out

def lookup(context: str, key: str) -> str:
    """The command a key runs in a context.

    context: the context.
    key: the key's spec.
    returns: the command, "" when the key is not bound there.
    """
    for b in bindings():
        if b.context == context and b.key == key:
            return b.command
    return ""

def __more_titles() -> list[(str, str)]:
    """What the commands the palette does not list do (the help screen's
    words).

    returns: each command and its description.
    """
    return [
        ("palette_commands", "Command palette"),
        ("next_tab", "Next tab of the focused pane"),
        ("prev_tab", "Previous tab of the focused pane"),
        ("copy", "Copy (no selection: the line)"),
        ("cut", "Cut (no selection: the line)"),
        ("paste", "Paste"),
        ("find_next", "Find the next match"),
        ("find_prev", "Find the previous match"),
        ("find_close", "Close the find bar"),
        ("find_field", "Move between the find and replace fields"),
        ("replace_next", "Replace the match, then select the next"),
        ("left", "Move left"),
        ("right", "Move right"),
        ("up", "Move up (a screen row when wrapped)"),
        ("down", "Move down (a screen row when wrapped)"),
        ("select_left", "Select left"),
        ("select_right", "Select right"),
        ("select_up", "Select up"),
        ("select_down", "Select down"),
        ("word_left", "Word left"),
        ("word_right", "Word right"),
        ("select_word_left", "Select a word left"),
        ("select_word_right", "Select a word right"),
        ("home", "Row start, first non-blank, line start"),
        ("end", "Row end, then line end"),
        ("select_home", "Select to the line's start"),
        ("select_end", "Select to the line's end"),
        ("doc_start", "Start of the file"),
        ("doc_end", "End of the file"),
        ("select_doc_start", "Select to the file's start"),
        ("select_doc_end", "Select to the file's end"),
        ("page_up", "Page up"),
        ("page_down", "Page down"),
        ("select_page_up", "Select a page up"),
        ("select_page_down", "Select a page down"),
        ("backspace", "Delete back"),
        ("delete", "Delete forward"),
        ("delete_word_back", "Delete a word back"),
        ("delete_word_forward", "Delete a word forward"),
        ("newline", "New line, keeping the indentation"),
        ("indent", "Indent (the selected lines); in a diff tab: switch the diff"),
        ("dedent", "Dedent"),
        ("escape", "Clear the selection, close the find bar"),
        ("tree_up", "Select the row above"),
        ("tree_down", "Select the row below"),
        ("tree_collapse", "Fold, or go to the parent"),
        ("tree_expand", "Unfold"),
        ("tree_open", "Open (a directory folds and unfolds)"),
        ("tree_page_up", "Page up"),
        ("tree_page_down", "Page down"),
        ("search_up", "Select the row above"),
        ("search_down", "Select the row below"),
        ("search_page_up", "Page up"),
        ("search_page_down", "Page down"),
        ("search_open", "Open the file at the match, the focus in the editor"),
        ("changed_up", "Select the file above"),
        ("changed_down", "Select the file below"),
        ("changed_open", "Open the file at its first change"),
        ("git_up", "Select the file above"),
        ("git_down", "Select the file below"),
        ("git_page_up", "Page up"),
        ("git_page_down", "Page down"),
        ("git_first", "First file"),
        ("git_last", "Last file"),
        ("git_open", "Open the diff (since the last look when the file has a dot)"),
        ("git_toggle_diff", "Switch the diff: since the last look / git's"),
        ("git_stage", "Stage the file"),
        ("git_unstage", "Unstage the file"),
        ("git_unstage_all", "Unstage everything"),
        ("git_discard", "Discard the file's changes (y confirms)"),
        ("git_discard_all", "Discard every unstaged change and delete the untracked files (y confirms)"),
        ("git_message", "Write the commit message (Enter commits, Esc leaves)"),
        ("git_retry_term", "Rerun a push/pull/fetch needing credentials in a terminal"),
        ("palette_up", "Select the item above"),
        ("palette_down", "Select the item below"),
        ("palette_page_up", "Page up"),
        ("palette_page_down", "Page down"),
        ("palette_run", "Run the selected item"),
        ("palette_close", "Close (a theme previewed goes back)"),
        ("preview_up", "Scroll up"),
        ("preview_down", "Scroll down"),
        ("preview_page_up", "Page up"),
        ("preview_page_down", "Page down"),
        ("preview_left", "Scroll left (a wide table)"),
        ("preview_right", "Scroll right (a wide table)"),
        ("preview_top", "Top"),
        ("preview_copy", "Copy the selection (drag with the mouse to select)"),
        ("preview_select_all", "Select all"),
        ("preview_bottom", "Bottom"),
        ("help_close", "Close the help"),
        ("help_up", "Scroll up"),
        ("help_down", "Scroll down"),
        ("help_page_up", "Page up"),
        ("help_page_down", "Page down"),
        ("term_restart", "Restart a program that ended"),
        ("conflict_up", "Scroll the diff up"),
        ("conflict_down", "Scroll the diff down"),
        ("conflict_page_up", "Page up"),
        ("conflict_page_down", "Page down"),
    ]

def help_title(command: str) -> str:
    """What a command does, as the help screen says it.

    command: the command.
    returns: the description ("" when none is written).
    """
    for c in commands():
        if c.name == command:
            return c.title
    for m in __more_titles():
        if m[0] == command:
            return m[1]
    return ""

def help_contexts() -> list[(str, str)]:
    """The help screen's groups, in order.

    returns: each context and its title.
    """
    return [
        ("global", "Anywhere (reserved: also while a terminal has the focus)"),
        ("editor", "Editor"),
        ("find", "Find bar"),
        ("replace", "Find bar: the replace field"),
        ("tree", "Sidebar: Files"),
        ("sidebar", "Sidebar: Files, Git, Changed"),
        ("search", "Sidebar: Search (typing edits the query)"),
        ("git", "Sidebar: Git"),
        ("changed", "Sidebar: Changed (outside a repository)"),
        ("conflict", "Conflict view (changed on disk under unsaved edits)"),
        ("palette", "Palette"),
        ("preview", "Markdown preview"),
        ("help", "This help (type to filter)"),
        ("terminal", "Terminals"),
        ("mouse", "Mouse"),
        ("tuner", "Color tuner (Alt+X > Tune color theme)"),
    ]

def help_notes() -> list[(str, str, str)]:
    """The help screen's lines that are not key bindings: what a terminal
    tab does with keys, the mouse, the AZERTY digit row.

    returns: each line's context, key and description.
    """
    return [
        ("global", "Alt+& / Alt+é / Alt+\"", "AZERTY: the digit row without Shift (as Alt+1/2/3)"),
        ("terminal", "any other key", "goes to the program (legacy or kitty encoding)"),
        ("terminal", "Shift+drag", "select when the program reads the mouse"),
        ("terminal", "+ > New agent…", "a form: name, start and resume commands ({session}: the tab's session id); Tab moves, Enter saves, Esc cancels"),
        ("git", "y", "confirm a discard (any other key keeps)"),
        ("git", "click ↑Push / ↓Pull", "push / pull"),
        ("git", "click + / −", "stage / unstage the row's file (a title's: the section's files)"),
        ("git", "click ↶", "discard the row's file (an untracked one is deleted); on a CHANGES or UNTRACKED title, that section's files; y confirms"),
        ("mouse", "click", "place the cursor, select a row, a tab, a button"),
        ("mouse", "Shift+click", "extend the selection"),
        ("mouse", "drag", "select (copied on release); a border: resize; a tab's title: move the tab"),
        ("mouse", "double / triple click", "a word / a line"),
        ("mouse", "wheel, Shift+wheel", "scroll; sideways"),
        ("mouse", "click a link (preview)", "opens it (OSC 8, in terminals that support it)"),
        ("tuner", "mouse up / down", "more / less contrast (the middle row: the theme as it is)"),
        ("tuner", "mouse left / right", "neutral / tinted surfaces (the middle column: as it is)"),
        ("tuner", "wheel", "turn every hue by 15°"),
        ("tuner", "click", "freeze / unfreeze the position"),
        ("tuner", "Up / Down, Left / Right", "contrast, tint (as the mouse; for terminals without mouse motion)"),
        ("tuner", "PageUp / PageDown", "turn the hues (as the wheel)"),
        ("tuner", "Enter", "name the theme and save it to the user's theme file"),
        ("tuner", "Esc", "back to the theme from before tuning"),
    ]

def key_label(k: str) -> str:
    """A key as the help and the palette show it ("ctrl+shift+p" as
    "Ctrl+Shift+P"; a single character as typed).

    k: the key's spec.
    returns: the label.
    """
    if k == "" or len(k) == 1:
        return k
    var parts: list[str] = []
    for p in k.split("+"):
        if p == "":
            parts.append("+")
        elif len(p) == 1:
            parts.append(p.upper())
        elif p == "pageup":
            parts.append("PageUp")
        elif p == "pagedown":
            parts.append("PageDown")
        else:
            parts.append(p.byte_slice(0, 1).upper() + p.byte_slice(1, p.byte_len()))
    var out = "+".join(parts)
    return out.replace("++", "+")
