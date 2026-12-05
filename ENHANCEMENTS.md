# Enhancements

Things patedit could do, noted when they came up. This is not a plan: each
one is decided when the need for it arises.

## Find and replace

Noted on 2026-11-29, with the replace field of the find bar and the
sidebar's Search tab.

- **Replace across the project's files.** The Search tab would get a
  replace field under its query, its list of matches being the preview of
  what changes. To settle then: one undo step a file, and what happens to
  a file that is not open (changed on disk, or opened with the change
  unsaved).
- **Regular expressions**, as an option of the find bar and of the search
  (pat has `std.re`). `matcher()` in `src/matcher.pat` is the one place
  that decides what matches: the find bar, the match count, the
  highlighting, replace and the search all go through it.
- **Whole word, and case as a choice.** Today a query without capitals
  ignores case and one with a capital does not; there is no way to ask
  for the other.
- **Replace within the selection.** Replace all works on the whole file.
- **A key for the search from the editor's text that works through mosh
  and tmux.** There the search opens with Ctrl+Shift+F (kitty protocol
  only) or the palette: Alt+F is word-right in the editor, the bytes
  Option+Right sends.
- **Unsaved text.** The search reads the files on disk: what an open
  buffer holds and has not saved is not searched.
- **Several workers.** The search reads the files on one task: 30 to
  50 ms on a tree of 476 files, 2.3 s on one of 37,555 files (820 MB) for
  a word found nowhere. Workers sharing the files, the results kept in
  the tree's order, would divide the second figure.
- **The bounds as settings.** The list stops at 2,000 lines and a file
  over 2 MB is not searched; both are constants in `src/search.pat`.

## Seen on the way

- With three tabs, the sidebar's tab strip does not fit in a narrow
  sidebar outside a git repository (27 columns: `Files`, `Changed 0`,
  `Search`); it scrolls to the selected tab.
- A single click in the tree opens a regular tab, where the README says a
  preview tab; a click on a search result does the same.
