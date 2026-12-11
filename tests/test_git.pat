"""The sidebar's Git tab: the status by section with its letters, the
branch, a file's diff in the main pane (working and staged), staging and
unstaging (a file, all), discarding with a confirmation, committing with
a message; a project outside a repository."""

from std.fs import read_file, write_file, exists
from std.process import run_process
from patty.term import headless, Terminal
from patty.width import text_width
from patedit.app import App
from patedit.git import parse_status, git, failure_kind
from util import scratch, editor, frames, state_of, sleep_ms
from patedit.watcher import watch_scan
from patedit.files import mkdir_p

def __sh(root: str, args: list[str]) -> str:
    """Run git in a project.

    root: the project.
    args: git's arguments.
    returns: its output.
    """
    var r = git(root, args)
    if not r.ok():
        print("git failed: " + r.err)
    return r.out

def __repo() -> str:
    """A repository with one commit (a.txt, b.txt), then a.txt changed,
    c.txt staged, d.txt untracked.

    returns: its directory.
    """
    var root = scratch([("a.txt", "one\ntwo\nthree\n"), ("b.txt", "bee\n"), (".gitignore", "")])
    __sh(root, ["init", "-q", "-b", "main"])
    __sh(root, ["config", "user.name", "Test"])
    __sh(root, ["config", "user.email", "test@example.com"])
    __sh(root, ["config", "commit.gpgsign", "false"])
    __sh(root, ["add", "-A"])
    __sh(root, ["commit", "-q", "-m", "first"])
    write_file(root + "/a.txt", "one\nTWO\nthree\nfour\n")
    write_file(root + "/c.txt", "sea\n")
    __sh(root, ["add", "c.txt"])
    write_file(root + "/d.txt", "dee\n")
    return root

def __git_tab(a: var App, t: var Terminal):
    """Show and focus the Git tab.

    a: the editor.
    t: the terminal.
    """
    a.run("side_git", t)
    frames(a, t)

def __select(a: var App, path: str, section: str):
    """Select a file of the status.

    a: the editor.
    path: its path.
    section: its section.
    """
    for i in range(len(a.git.all)):
        if a.git.all[i].path == path and a.git.all[i].section == section:
            a.git.sel = i

def test_parse_status():
    """Porcelain v2 records: the branch and its upstream, a changed file in
    both sections, a rename, a conflict, an untracked file; paths with
    spaces."""
    var z = str(char(0))
    var out = (
        "# branch.oid abc"
        + z
        + "# branch.head main"
        + z
        + "# branch.upstream origin/main"
        + z
        + "# branch.ab +2 -1"
        + z
    )
    out = out + "1 MM N... 100644 100644 100644 h1 h2 a b.txt" + z
    out = out + "2 R. N... 100644 100644 100644 h1 h2 R100 new name.txt" + z + "old.txt" + z
    out = out + "u UU N... 100644 100644 100644 100644 h1 h2 h3 conf.txt" + z
    out = out + "? new file.txt" + z
    var st = parse_status(out)
    assert st.repo
    assert st.branch == "main"
    assert st.upstream == "origin/main"
    assert st.ahead == 2
    assert st.behind == 1
    assert len(st.files) == 5
    assert st.files[0].section == "conflicts"
    assert st.files[0].letter == "UU"
    assert st.files[1].section == "staged"
    assert st.files[1].path == "a b.txt"
    assert st.files[2].path == "new name.txt"
    assert st.files[2].orig == "old.txt"
    assert st.files[2].letter == "R"
    assert st.files[3].section == "changes"
    assert st.files[3].path == "a b.txt"
    assert st.files[4].section == "untracked"
    assert st.files[4].path == "new file.txt"

def test_git_panel_sections_and_diffs():
    """The tab lists the branch, then Staged (c.txt A), Changes (a.txt M),
    Untracked (d.txt U); Enter on a change opens its diff against the
    index, on a staged file its diff against HEAD."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    var s = t.screen()
    print(s)
    assert s.contains("Git 3")
    assert s.contains("⎇ main")
    assert s.contains("STAGED CHANGES (1)")
    assert s.contains("A c.txt")
    assert s.contains("CHANGES (1)")
    assert s.contains("M a.txt")
    assert s.contains("UNTRACKED (1)")
    assert s.contains("U d.txt")
    __select(a, "a.txt", "changes")
    t.send("enter")
    frames(a, t)
    s = t.screen()
    print(s)
    assert s.contains("a.txt (working)")
    assert s.contains("a.txt: index → working tree")
    assert s.contains("-two")
    assert s.contains("+TWO")
    assert s.contains("+four")
    assert a.docs[a.active].readonly
    # the added line in the theme's green
    var y = 0
    var lines = s.split("\n")
    for k in range(len(lines)):
        if lines[k].contains("+four"):
            y = k
    var x = text_width(lines[y].byte_slice(0, lines[y].find("+four")))
    assert t.style_at(x, y).fg == a.theme.green()
    # the staged file against HEAD
    __select(a, "c.txt", "staged")
    t.send("enter")
    frames(a, t)
    s = t.screen()
    assert s.contains("c.txt (index)")
    assert s.contains("c.txt: HEAD → index")
    assert s.contains("+sea")
    # the diff follows the file
    __select(a, "a.txt", "changes")
    t.send("enter")
    frames(a, t)
    write_file(root + "/a.txt", "one\nTWO\nthree\nfour\nfive\n")
    a.git_refresh()
    frames(a, t)
    assert t.screen().contains("+five")
    # diffs are not kept in the state file
    a.save_state()
    var st = read_file(state_of(root) + "/state.json").unwrap_or("")
    assert not st.contains("git:")

def test_git_stage_unstage_discard_commit():
    """s stages, u unstages, S and U every file; d asks before discarding
    (n keeps, y discards); c and a message, Enter commits."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    __select(a, "a.txt", "changes")
    t.send_text("s")
    frames(a, t)
    assert __sh(root, ["diff", "--cached", "--name-only"]).contains("a.txt")
    assert a.git.st.count("staged") == 2
    assert t.screen().contains("STAGED CHANGES (2)")
    __select(a, "a.txt", "staged")
    t.send_text("u")
    frames(a, t)
    assert not __sh(root, ["diff", "--cached", "--name-only"]).contains("a.txt")
    t.send_text("S")
    frames(a, t)
    assert a.git.st.count("staged") == 3
    assert a.git.st.count("untracked") == 0
    t.send_text("U")
    frames(a, t)
    assert a.git.st.count("staged") == 0
    assert a.git.st.count("untracked") == 2
    # discard: asked, refused, then confirmed
    __select(a, "a.txt", "changes")
    t.send_text("d")
    frames(a, t)
    assert t.screen().contains("Discard changes to a.txt?")
    t.send_text("n")
    frames(a, t)
    assert not t.screen().contains("Discard changes")
    assert read_file(root + "/a.txt").unwrap_or("").contains("TWO")
    t.send_text("d")
    frames(a, t)
    t.send_text("y")
    frames(a, t)
    assert read_file(root + "/a.txt").unwrap_or("") == "one\ntwo\nthree\n"
    assert a.git.st.count("changes") == 0
    # an untracked file: deleted after the confirmation
    __select(a, "d.txt", "untracked")
    t.send_text("d")
    frames(a, t)
    assert t.screen().contains("Delete untracked d.txt?")
    t.send_text("y")
    frames(a, t)
    assert not exists(root + "/d.txt")
    # commit: nothing staged says so; then stage, write, Enter
    t.send("ctrl+enter")
    frames(a, t)
    assert a.message.contains("nothing staged")
    __select(a, "c.txt", "untracked")
    t.send_text("s")
    frames(a, t)
    t.send_text("c")
    frames(a, t)
    assert a.git.editing
    t.send_text("add the sea")
    frames(a, t)
    t.send("enter")
    frames(a, t)
    print(t.screen())
    assert __sh(root, ["log", "--format=%s", "-1"]).trim() == "add the sea"
    assert a.git.st.count("staged") == 0
    assert a.git.message == ""
    assert not a.git.editing
    assert a.message.contains("committed")

def test_git_click_stages_and_opens():
    """A click on a file's row opens its diff; on its `+` at the row's end
    it stages it; on Commit it commits (a message written)."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    var lines = t.screen().split("\n")
    var y = -1
    for k in range(len(lines)):
        if lines[k].contains("M a.txt"):
            y = k
    assert y > 0
    t.send_mouse("press", "left", 4, y)
    t.send_mouse("release", "left", 4, y)
    frames(a, t)
    assert t.screen().contains("a.txt (working)")
    t.send_mouse("press", "left", a.side_w - 2, y)
    t.send_mouse("release", "left", a.side_w - 2, y)
    frames(a, t)
    assert __sh(root, ["diff", "--cached", "--name-only"]).contains("a.txt")
    a.git.message = "from the button"
    frames(a, t)
    var by = -1
    lines = t.screen().split("\n")
    for k in range(len(lines)):
        if lines[k].contains("✓ Commit"):
            by = k
    t.send_mouse("press", "left", 3, by)
    t.send_mouse("release", "left", 3, by)
    frames(a, t)
    assert __sh(root, ["log", "--format=%s", "-1"]).trim() == "from the button"

def test_git_title_plus_minus_stages_and_unstages_all():
    """A section title ends in the global + / -: clicking the CHANGES
    title's `+` stages every change and untracked file at once (as S
    does), clicking the STAGED title's `−` unstages everything (as U
    does)."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    var lines = t.screen().split("\n")
    var y = -1
    for k in range(len(lines)):
        if lines[k].contains("CHANGES ("):
            y = k
    assert y > 0
    assert lines[y].contains("+")
    t.send_mouse("press", "left", a.side_w - 2, y)
    t.send_mouse("release", "left", a.side_w - 2, y)
    frames(a, t)
    var staged = __sh(root, ["diff", "--cached", "--name-only"])
    assert staged.contains("a.txt")
    assert staged.contains("c.txt")
    assert staged.contains("d.txt")
    lines = t.screen().split("\n")
    y = -1
    for k in range(len(lines)):
        if lines[k].contains("STAGED CHANGES ("):
            y = k
    assert y > 0
    assert lines[y].contains("−")
    t.send_mouse("press", "left", a.side_w - 2, y)
    t.send_mouse("release", "left", a.side_w - 2, y)
    frames(a, t)
    assert __sh(root, ["diff", "--cached", "--name-only"]).trim() == ""

def __until_count(a: var App, t: var Terminal, section: str, n: int) -> bool:
    """Run frames until the Git tab's status lists some files in a section
    (the server reads the status by itself: at most twice a second after
    a change the watcher saw, and when the index or HEAD changed, looked
    at every 2 seconds).

    a: the editor.
    t: the terminal.
    section: the section.
    n: the files awaited there.
    returns: whether they were listed within 5 seconds.
    """
    var waited = 0
    while waited < 5000:
        frames(a, t)
        if a.git.st.count(section) == n:
            return true
        sleep_ms(20)
        waited += 20
    return false

def __click_at(a: var App, t: var Terminal, needle: str, dx: int):
    """Click on the screen row that holds a text, `dx` columns left of the
    sidebar's right edge.

    a: the editor.
    t: the terminal.
    needle: the row's text.
    dx: the distance from the sidebar's edge.
    """
    var lines = t.screen().split("\n")
    var y = -1
    for k in range(len(lines)):
        if lines[k].contains(needle):
            y = k
    assert y > 0
    t.send_mouse("press", "left", a.side_w - dx, y)
    t.send_mouse("release", "left", a.side_w - dx, y)
    frames(a, t)

def test_git_row_discard_button_asks_then_restores_or_deletes():
    """An unstaged row ends in a discard button before its +: a click asks
    (naming the file, saying it cannot be undone), any other key than y
    keeps the file, y restores a modified file to the index and deletes
    an untracked one. A staged row has only its unstage button."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    assert t.screen().contains("↶")
    var staged_row = ""
    for l in t.screen().split("\n"):
        if l.contains("A c.txt"):
            staged_row = l
    assert staged_row != ""
    assert not staged_row.contains("↶")
    __click_at(a, t, "M a.txt", 4)
    assert t.screen().contains("Discard changes to a.txt?")
    assert t.screen().contains("This cannot be undone.")
    t.send_text("n")
    frames(a, t)
    assert not t.screen().contains("Discard changes")
    assert read_file(root + "/a.txt").unwrap_or("").contains("TWO")
    __click_at(a, t, "M a.txt", 4)
    t.send_text("y")
    frames(a, t)
    assert read_file(root + "/a.txt").unwrap_or("") == "one\ntwo\nthree\n"
    assert a.git.st.count("changes") == 0
    __click_at(a, t, "U d.txt", 4)
    assert t.screen().contains("Delete untracked d.txt?")
    t.send_text("y")
    frames(a, t)
    assert not exists(root + "/d.txt")
    assert exists(root + "/c.txt")
    assert a.git.st.count("staged") == 1

def test_git_global_discard_title_button_and_key():
    """The CHANGES title's discard asks with the count, a refusal leaves
    every file as it is, y restores the section's files; D discards every
    unstaged file (modified restored, untracked deleted), the staged one
    stays."""
    var root = __repo()
    write_file(root + "/b.txt", "BEE\n")
    write_file(root + "/e.txt", "eee\n")
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    __click_at(a, t, "CHANGES (", 4)
    assert t.screen().contains("Discard 2 changed files?")
    assert not t.screen().contains("Delete")
    t.send_text("n")
    frames(a, t)
    assert read_file(root + "/b.txt").unwrap_or("") == "BEE\n"
    assert read_file(root + "/a.txt").unwrap_or("").contains("TWO")
    __click_at(a, t, "CHANGES (", 4)
    t.send_text("y")
    frames(a, t)
    assert read_file(root + "/a.txt").unwrap_or("") == "one\ntwo\nthree\n"
    assert read_file(root + "/b.txt").unwrap_or("") == "bee\n"
    assert exists(root + "/d.txt")
    assert exists(root + "/e.txt")
    write_file(root + "/b.txt", "BEE\n")
    a.git_refresh()
    frames(a, t)
    __git_tab(a, t)
    t.send_text("D")
    frames(a, t)
    assert t.screen().contains("Discard 1 changed file?")
    assert t.screen().contains("Delete 2 untracked files?")
    t.send_text("y")
    frames(a, t)
    assert read_file(root + "/b.txt").unwrap_or("") == "bee\n"
    assert not exists(root + "/d.txt")
    assert not exists(root + "/e.txt")
    assert exists(root + "/c.txt")
    assert a.git.st.count("staged") == 1
    assert a.git.st.count("changes") == 0
    assert a.git.st.count("untracked") == 0

def test_git_discard_names_unsaved_edits_of_an_open_tab():
    """A file open in a tab with unsaved edits: the confirmation says so,
    and after y the disk has the index's text (the tab then offers k / t,
    as for any change on disk under edits)."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    a.open_file("a.txt")
    a.docs[a.doc_index("a.txt")].insert("zzz")
    frames(a, t)
    __git_tab(a, t)
    __select(a, "a.txt", "changes")
    t.send_text("d")
    frames(a, t)
    assert t.screen().contains("unsaved edits")
    assert a.git.confirm_dirty == 1
    t.send_text("y")
    frames(a, t)
    assert read_file(root + "/a.txt").unwrap_or("") == "one\ntwo\nthree\n"

def test_git_outside_a_repository():
    """A project outside any repository: the tab says so."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    var t = headless(80, 20)
    frames(a, t)
    __git_tab(a, t)
    assert not a.git.st.repo
    assert t.screen().contains("not a git repository")

def test_git_refreshes_on_changes():
    """A change seen by the watcher, or a commit made in a terminal (the
    index changed), shows in the tab."""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    assert a.git.st.count("changes") == 1
    write_file(root + "/b.txt", "bee2\n")
    watch_scan()
    assert __until_count(a, t, "changes", 2)
    __sh(root, ["add", "b.txt"])
    assert __until_count(a, t, "staged", 2)

def test_unseen_marks_and_head_reset():
    """In a repository the sidebar's tabs are Files and Git: a file changed
    since the last look has a dot on its rows; Enter opens its diff since
    the last look, Tab switches to the diff against the index and back;
    a file git no longer lists but changed since the look gets a section
    of its own; a commit made in a terminal (HEAD moved) marks every file
    as seen."""
    var root = __repo()
    write_file(root + "/b.txt", "bee, edited before\n")
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    var s = t.screen()
    assert s.contains("Files │ Git ")
    assert not s.contains("Changed")
    # b.txt looked at as it is, then put back to HEAD's text by git
    var bi = a.open_file("b.txt")
    a.mark_seen(bi)
    a.close_doc(bi)
    __sh(root, ["checkout", "--", "b.txt"])
    # the agent edits a.txt
    write_file(root + "/a.txt", "one\nTWO\nthree\nfour\nagent line\n")
    watch_scan()
    frames(a, t)
    a.git_refresh()
    frames(a, t)
    s = t.screen()
    print(s)
    assert a.changed.contains("a.txt")
    assert s.contains("●M a.txt")
    assert s.contains("CHANGED SINCE LAST LOOK (1)")
    assert s.contains("●• b.txt")
    __select(a, "a.txt", "changes")
    t.send("enter")
    frames(a, t)
    s = t.screen()
    assert s.contains("a.txt (since look)")
    assert s.contains("a.txt: last look → now")
    assert s.contains("+agent line")
    t.send("tab")
    frames(a, t)
    s = t.screen()
    assert s.contains("a.txt (working)")
    assert s.contains("a.txt: index → working tree")
    t.send("tab")
    frames(a, t)
    assert t.screen().contains("a.txt (since look)")
    # the diff since the look of b.txt: back to HEAD's text
    __select(a, "b.txt", "unseen")
    t.send("enter")
    frames(a, t)
    assert t.screen().contains("-bee, edited before")
    # a commit in a terminal: HEAD moves, everything is seen
    __sh(root, ["commit", "-q", "-am", "from a terminal"])
    var waited = 0
    while a.changed != [] and waited < 5000:
        frames(a, t)
        sleep_ms(20)
        waited += 20
    assert a.changed == []
    s = t.screen()
    assert not s.contains("●M")
    assert not s.contains("CHANGED SINCE LAST LOOK")
    assert a.message.contains("HEAD moved")

def test_old_state_changed_list_loads() throws ValueError:
    """A state file written before the Git tab took the changed list (a
    "changed" entry, no "git_head") still loads: the file is marked.

    throws ValueError: the state file is not JSON.
    """
    var root = __repo()
    mkdir_p(state_of(root))
    write_file(state_of(root) + "/seen-0.txt", "one\ntwo\nthree\n")
    write_file(
        state_of(root) + "/state.json",
        "{\"version\": 1, \"side_tab\": 1, \"changed\": [{\"path\": \"a.txt\", \"seen\": \"seen-0.txt\"}]}\n",
    )
    var a = editor(root)
    a.load_state()
    var t = headless(110, 30)
    frames(a, t)
    assert a.changed == ["a.txt"]
    assert a.side_tab == 2
    assert t.screen().contains("●M a.txt")

def __wait_job(a: var App, t: var Terminal) -> bool:
    """Run frames until the background push, pull or fetch ends.

    a: the editor.
    t: the terminal.
    returns: whether it ended within 20 seconds.
    """
    var waited = 0
    frames(a, t)
    while a.git_job.busy() and waited < 2000:
        sleep_ms(10)
        frames(a, t)
        waited += 1
    frames(a, t)
    return not a.git_job.busy()

def __clone_repo(remote: str, name: str) -> str:
    """A clone of the bare remote, configured to commit.

    remote: the bare repository.
    name: the clone's directory name.
    returns: the clone's path.
    """
    var root = scratch([("README", "x\n")])
    var r = git(root, ["clone", "-q", remote, name])
    if not r.ok():
        print(r.err)
    var c = root + "/" + name
    __sh(c, ["config", "user.name", "Other"])
    __sh(c, ["config", "user.email", "other@example.com"])
    __sh(c, ["config", "commit.gpgsign", "false"])
    return c

def test_push_pull_fetch_with_a_remote():
    """A bare repository as the remote: the first push (no upstream) sets
    it with -u; p pushes a commit (the ref range reported); f fetches and
    P pulls another clone's commit (fast-forward); a push behind the
    remote is rejected with the reason. They run in the background: the
    panel says so meanwhile."""
    var root = __repo()
    var base = scratch([("README", "x\n")])
    var remote = base + "/remote.git"
    __sh(base, ["init", "-q", "--bare", "-b", "main", remote])
    __sh(root, ["remote", "add", "origin", remote])
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    assert t.screen().contains("↑Push ↓Pull")
    t.send_text("p")
    frames(a, t)
    assert a.git_job.busy() or a.message.contains("pushed")
    assert __wait_job(a, t)
    print(a.message)
    assert a.message.contains("pushed")
    assert a.message.contains("upstream set")
    assert __sh(remote, ["log", "--format=%s", "-1", "main"]).trim() == "first"
    assert a.git.st.upstream == "origin/main"
    # a commit, then p: the range is reported
    __select(a, "c.txt", "staged")
    a.git.message = "second"
    a.git_action("commit")
    frames(a, t)
    assert a.message.contains("p pushes")
    t.send_text("p")
    assert __wait_job(a, t)
    assert a.message.contains("pushed: ")
    assert a.message.contains("main -> main")
    assert __sh(remote, ["log", "--format=%s", "-1", "main"]).trim() == "second"
    # another clone pushes: fetch shows it behind, P fast-forwards
    var other = __clone_repo(remote, "other")
    write_file(other + "/e.txt", "from the other clone\n")
    __sh(other, ["add", "e.txt"])
    __sh(other, ["commit", "-q", "-m", "third"])
    __sh(other, ["push", "-q"])
    t.send_text("f")
    assert __wait_job(a, t)
    assert a.message.contains("fetched")
    assert a.git.st.behind == 1
    assert t.screen().contains("↓1")
    t.send_text("P")
    assert __wait_job(a, t)
    print(a.message)
    assert a.message.contains("pulled")
    assert __sh(root, ["log", "--format=%s", "-1"]).trim() == "third"
    # behind again, with a commit of ours: the push is rejected
    write_file(other + "/e.txt", "again\n")
    __sh(other, ["commit", "-q", "-am", "fourth"])
    __sh(other, ["push", "-q"])
    __sh(root, ["add", "a.txt"])
    __sh(root, ["commit", "-q", "-m", "ours"])
    a.git_refresh()
    t.send_text("p")
    assert __wait_job(a, t)
    print(a.message)
    assert a.message.contains("rejected")
    # and the pull cannot fast-forward
    t.send_text("P")
    assert __wait_job(a, t)
    print(a.message)
    assert a.message.contains("diverged")

def test_remote_failures_explained():
    """Why a push, pull or fetch failed, from git's words; a branch without
    remote cannot be pushed."""
    assert (
        failure_kind("fatal: could not read Username for 'https://github.com': terminal prompts disabled")
        == "auth"
    )
    assert failure_kind("git@github.com: Permission denied (publickey).") == "auth"
    assert failure_kind(" ! [rejected]        main -> main (fetch first)") == "rejected"
    assert failure_kind("fatal: Not possible to fast-forward, aborting.") == "diverged"
    assert failure_kind("fatal: unable to access") == ""
    var root = __repo()
    var a = editor(root)
    var t = headless(110, 30)
    frames(a, t)
    __git_tab(a, t)
    t.send_text("p")
    frames(a, t)
    assert a.message.contains("no remote")
    assert not a.git_job.busy()
