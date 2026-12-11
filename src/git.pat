"""patedit.git: the project's git repository through the `git` command:
its status (porcelain v2, NUL-separated), the texts a file's diff
compares, staging, discarding, committing.

Paths are relative to the project's directory, as git reports them when
it runs there (`../x` for a file of the repository outside it).
"""

from std.process import run_process, env_var
from std.sync import Arc, Mutex
from native import wake
from std.fs import read_file, exists

@clone
class GitFile:
    """A file in a section of the status.

    path: its path, relative to the project.
    orig: the path it was renamed or copied from ("" for none).
    letter: its status letter in this section (M A D R C T U, or the two
    letters of a conflict).
    section: "staged", "changes", "untracked" or "conflicts".
    """
    path: str
    orig: str
    letter: str
    section: str

class GitStatus:
    """The repository's state.

    repo: whether the project is in a git repository.
    error: why the status could not be read ("" when it was).
    branch: the current branch ("(detached)" when HEAD is detached).
    oid: the commit HEAD names ("" before the first commit).
    upstream: the upstream branch ("" for none).
    ahead: commits ahead of the upstream.
    behind: commits behind it.
    files: the files, by section: conflicts, staged, changes, untracked.
    """
    repo: bool = false
    error: str = ""
    branch: str = ""
    oid: str = ""
    upstream: str = ""
    ahead: int = 0
    behind: int = 0
    files: list[GitFile] = []

    def count(self, section: str) -> int:
        """How many files a section has.

        section: the section.
        returns: the count.
        """
        var n = 0
        for f in self.files:
            if f.section == section:
                n += 1
        return n

@clone
class GitResult:
    """What a git command did.

    status: its exit status (-1: it did not start).
    out: its standard output.
    err: its standard error (or why it did not start).
    """
    status: int
    out: str
    err: str

    def ok(self) -> bool:
        """Whether it succeeded.

        returns: true for status 0.
        """
        return self.status == 0

    def message(self) -> str:
        """Its error's first line.

        returns: the line.
        """
        var e = self.err.trim()
        if e == "":
            e = self.out.trim()
        return e.split("\n")[0]

def git(root: str, args: list[str]) -> GitResult:
    """Run git in the project's directory.

    root: the project's directory.
    args: git's arguments.
    returns: what it did.
    """
    var argv: list[str] = ["git", "-C", root, "-c", "core.quotepath=false"]
    for a in args:
        argv.append(a)
    match run_process(argv):
        case Ok(o):
            return GitResult(o.status, o.out, o.err)
        case Err(e):
            return GitResult(-1, "", "git: " + e.message())

def __field_end(s: str, n: int) -> int:
    """Where the text after n space-separated fields starts.

    s: the record.
    n: the fields to skip.
    returns: the byte offset (-1 when there are fewer).
    """
    var i = 0
    var k = 0
    while k < n:
        var j = s.find_from(" ", i)
        if j < 0:
            return -1
        i = j + 1
        k += 1
    return i

def parse_status(out: str) -> GitStatus:
    """A status from `git status --porcelain=v2 --branch -z`'s output.

    out: the output (NUL-separated records).
    returns: the status.
    """
    var st = GitStatus(true)
    var nul = str(char(0))
    var recs = out.split(nul)
    var conflicts: list[GitFile] = []
    var staged: list[GitFile] = []
    var changes: list[GitFile] = []
    var untracked: list[GitFile] = []
    var i = 0
    while i < len(recs):
        var r = recs[i]
        i += 1
        if r.byte_len() < 2:
            continue
        if r.starts_with("# branch.head "):
            st.branch = r.byte_slice(14, r.byte_len())
        elif r.starts_with("# branch.oid "):
            var o = r.byte_slice(13, r.byte_len())
            st.oid = "" if o == "(initial)" else o
        elif r.starts_with("# branch.upstream "):
            st.upstream = r.byte_slice(18, r.byte_len())
        elif r.starts_with("# branch.ab "):
            var ab = r.byte_slice(12, r.byte_len()).split(" ")
            if len(ab) == 2:
                st.ahead = ab[0].byte_slice(1, ab[0].byte_len()).parse_int().unwrap_or(0)
                st.behind = ab[1].byte_slice(1, ab[1].byte_len()).parse_int().unwrap_or(0)
        elif r.starts_with("1 ") or r.starts_with("2 "):
            var x = r.byte_slice(2, 3)
            var y = r.byte_slice(3, 4)
            var renamed = r.starts_with("2 ")
            var p = __field_end(r, 9 if renamed else 8)
            if p < 0:
                continue
            var path = r.byte_slice(p, r.byte_len())
            var orig = ""
            if renamed and i < len(recs):
                orig = recs[i]
                i += 1
            if x != ".":
                staged.append(GitFile(path, orig, x, "staged"))
            if y != ".":
                changes.append(GitFile(path, "", y, "changes"))
        elif r.starts_with("u "):
            var p = __field_end(r, 10)
            if p >= 0:
                conflicts.append(
                    GitFile(r.byte_slice(p, r.byte_len()), "", r.byte_slice(2, 4), "conflicts"),
                )
        elif r.starts_with("? "):
            untracked.append(GitFile(r.byte_slice(2, r.byte_len()), "", "U", "untracked"))
    for f in move conflicts:
        st.files.append(move f)
    for f in move staged:
        st.files.append(move f)
    for f in move changes:
        st.files.append(move f)
    for f in move untracked:
        st.files.append(move f)
    return st

def read_status(root: str) -> GitStatus:
    """The repository's status.

    root: the project's directory.
    returns: the status (`repo` false outside a repository).
    """
    var r = git(root, ["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all"])
    if not r.ok():
        var st = GitStatus(false)
        if r.status < 0:
            st.error = r.message()
        elif not r.err.contains("not a git repository"):
            st.error = r.message()
        return st
    return parse_status(r.out)

def git_dir(root: str) -> str:
    """The repository's git directory.

    root: the project's directory.
    returns: its absolute path ("" outside a repository).
    """
    var r = git(root, ["rev-parse", "--absolute-git-dir"])
    if not r.ok():
        return ""
    return r.out.trim()

def __blob(root: str, spec: str) -> str:
    """A file's text as git keeps it (`HEAD:./path`, `:./path`).

    root: the project's directory.
    spec: the object.
    returns: the text ("" when there is none).
    """
    var r = git(root, ["show", spec])
    return r.out if r.ok() else ""

def diff_sides(root: str, f: GitFile) -> (str, str, str, str):
    """The two texts a file's diff compares: the index and the working
    file for a change (HEAD and the working file in a conflict, nothing
    and the file when untracked), HEAD and the index when staged.

    root: the project's directory.
    f: the file.
    returns: the old text, the new text, and their names.
    """
    var p = "./" + f.path
    if f.section == "staged":
        var old = "./" + (f.orig if f.orig != "" else f.path)
        return (__blob(root, "HEAD:" + old), __blob(root, ":" + p), "HEAD", "index")
    var work = ""
    if exists(root + "/" + f.path):
        work = read_file(root + "/" + f.path).unwrap_or("")
    if f.section == "untracked":
        return ("", work, "nothing", "working tree")
    if f.section == "conflicts":
        return (__blob(root, "HEAD:" + p), work, "HEAD", "working tree")
    return (__blob(root, ":" + p), work, "index", "working tree")

def stage(root: str, path: str) -> GitResult:
    """Stage a file (its deletion too).

    root: the project's directory.
    path: the file.
    returns: what git did.
    """
    return git(root, ["add", "-A", "--", path])

def unstage(root: str, path: str, has_head: bool) -> GitResult:
    """Take a file's staged change back out of the index.

    root: the project's directory.
    path: the file.
    has_head: whether there is a commit (else the file leaves the index).
    returns: what git did.
    """
    if has_head:
        return git(root, ["restore", "--staged", "--", path])
    return git(root, ["rm", "-q", "--cached", "--", path])

def stage_all(root: str) -> GitResult:
    """Stage every change and untracked file.

    root: the project's directory.
    returns: what git did.
    """
    return git(root, ["add", "-A"])

def unstage_all(root: str, has_head: bool) -> GitResult:
    """Empty the index of staged changes.

    root: the project's directory.
    has_head: whether there is a commit.
    returns: what git did.
    """
    if has_head:
        return git(root, ["reset", "-q"])
    return git(root, ["rm", "-r", "-q", "--cached", "."])

def discard(root: str, f: GitFile) -> GitResult:
    """Throw a file's working changes away: back to the index's text, or
    removed when untracked.

    root: the project's directory.
    f: the file.
    returns: what git did.
    """
    if f.section == "untracked":
        return git(root, ["clean", "-f", "-q", "--", f.path])
    return git(root, ["restore", "--", f.path])

def discard_many(root: str, files: list[GitFile]) -> GitResult:
    """Throw several files' working changes away (`discard`'s rule for
    each), in as few git commands as the command line allows.

    root: the project's directory.
    files: the files.
    returns: what git did (the first failure's, else the last success's).
    """
    var tracked: list[str] = []
    var untracked: list[str] = []
    for f in files:
        if f.section == "untracked":
            untracked.append(f.path)
        else:
            tracked.append(f.path)
    var last = GitResult(0, "", "")
    for kind in range(2):
        var paths = tracked if kind == 0 else untracked
        var i = 0
        while i < len(paths):
            var args = ["restore", "--"] if kind == 0 else ["clean", "-f", "-q", "--"]
            for j in range(i, min(i + 200, len(paths))):
                args.append(paths[j])
            last = git(root, args)
            if not last.ok():
                return last
            i += 200
    return last

def commit(root: str, message: str) -> GitResult:
    """Commit the staged changes.

    root: the project's directory.
    message: the commit message.
    returns: what git did.
    """
    return git(root, ["commit", "-q", "-m", message])

# ---- remotes: push, pull, fetch, in the background -----------------------

class GitJob:
    """A git command run in the background (it may wait on the network).

    out: where the task puts its result: the status, its output and its
    error, separated by \\x01 ("" while it runs).
    kind: "push", "pull" or "fetch" ("" when none runs).
    args: git's arguments.
    note: what the status bar says while it runs.
    """
    out: Arc[Mutex[str]]
    kind: str = ""
    args: list[str] = []
    note: str = ""

    def busy(self) -> bool:
        """Whether a command runs.

        returns: true while it runs.
        """
        return self.kind != ""

def no_job() -> GitJob:
    """The job of a project where nothing runs.

    returns: the job.
    """
    return GitJob(Arc(Mutex("")))

def remote_env() -> dict[str, str]:
    """The variables of a git command that may reach a remote: it never
    waits for a password or a passphrase (GIT_TERMINAL_PROMPT=0; ssh in
    batch mode unless GIT_SSH_COMMAND is the user's).

    returns: the variables.
    """
    var env: dict[str, str] = {"GIT_TERMINAL_PROMPT": "0"}
    if env_var("GIT_SSH_COMMAND").is_none():
        env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
    return env

def run_job(argv: list[str], env: dict[str, str], out: Arc[Mutex[str]]) -> int:
    """Run a command to its end, its stdin closed, and put its result where
    the loop reads it, then wake the loop (a task of the pool).

    argv: the command line.
    env: the variables set for it.
    out: the result's place.
    returns: 0.
    """
    var res = ""
    match run_process(argv, "", env = env):
        case Ok(o):
            res = f"{o.status}\x01{o.out}\x01{o.err}"
        case Err(e):
            res = "-1\x01\x01" + e.message()
    var g = out.lock()
    g.set(res)
    wake()
    return 0

def start_job(root: str, kind: str, args: list[str], note: str) -> GitJob:
    """Start a git command in the background.

    root: the project's directory.
    kind: "push", "pull" or "fetch".
    args: git's arguments.
    note: what the status bar says meanwhile.
    returns: the job.
    """
    var j = GitJob(Arc(Mutex("")), kind, args.clone(), note)
    var argv: list[str] = ["git", "-C", root]
    for a in args:
        argv.append(a)
    var o = j.out.clone()
    (spawn run_job(argv, remote_env(), o)).detach()
    return j

def job_result(j: GitJob) -> Option[GitResult]:
    """A background command's result, once it ended.

    j: the job.
    returns: the result, None while it runs.
    """
    var g = j.out.lock()
    var v = g.get()
    if v == "":
        return None
    var p = v.split("\x01")
    if len(p) < 3:
        return Some(GitResult(-1, "", v))
    return Some(GitResult(p[0].parse_int().unwrap_or(-1), p[1], "\x01".join(p[2:len(p)])))

def push_args(root: str, st: GitStatus) -> (list[str], str):
    """How to push the current branch: plainly when it has an upstream,
    else setting one on `origin` (or the only remote).

    root: the project's directory.
    st: the status.
    returns: git's arguments ([] when it cannot push) and a note (why
    not, or the upstream it sets).
    """
    if st.branch == "" or st.branch == "(detached)":
        return ([], "HEAD is detached: nothing to push")
    if st.upstream != "":
        return (["push"], "")
    var r = git(root, ["remote"])
    var remotes: list[str] = []
    for l in r.out.split("\n"):
        if l.trim() != "":
            remotes.append(l.trim())
    var remote = ""
    if remotes.contains("origin"):
        remote = "origin"
    elif len(remotes) == 1:
        remote = remotes[0]
    elif len(remotes) == 0:
        return ([], "no remote to push to (git remote add origin URL)")
    else:
        return (
            [],
            "no upstream and no origin: push from a terminal with git push -u REMOTE " + st.branch,
        )
    return (["push", "-u", remote, st.branch], f"sets the upstream {remote}/{st.branch}")

def failure_kind(err: str) -> str:
    """Why a push, pull or fetch failed, from git's error.

    err: the error output.
    returns: "auth" (credentials needed), "rejected" (the remote has
    commits the branch lacks), "diverged" (a pull cannot fast-forward), or
    "" for another reason.
    """
    var e = err.lower()
    if (
        e.contains("terminal prompts disabled")
        or e.contains("could not read username")
        or e.contains("could not read password")
        or e.contains("authentication failed")
        or e.contains("permission denied (publickey")
        or e.contains("host key verification failed")
        or e.contains("passphrase")
    ):
        return "auth"
    if e.contains("[rejected]") or e.contains("non-fast-forward") or e.contains("fetch first"):
        return "rejected"
    if e.contains("not possible to fast-forward") or e.contains("diverg"):
        return "diverged"
    return ""

def last_lines(text: str, n: int) -> str:
    """A text's last non-empty lines, joined.

    text: the text.
    n: how many.
    returns: the lines, separated by " / ".
    """
    var ls: list[str] = []
    for l in text.split("\n"):
        if l.trim() != "":
            ls.append(l.trim())
    var k = max(0, len(ls) - n)
    return " / ".join(ls[k:len(ls)])

def ref_range(err: str) -> str:
    """The ref update a push reports (`abc123..def456  main -> main`).

    err: git push's error output (where it reports).
    returns: the line, "" when none.
    """
    for l in err.split("\n"):
        var t = l.trim()
        if t.contains(" -> ") and (t.contains("..") or t.starts_with("*")):
            return t
    return ""
