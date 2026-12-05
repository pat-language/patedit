"""patedit.ignore: which paths a project's ignore files leave out, as git
reads them: `.gitignore` and `.ignore` files (the root's, its parents',
each directory's), `.git/info/exclude` and the user's global file
(`$XDG_CONFIG_HOME/git/ignore`, else `~/.config/git/ignore`). The last
rule that matches decides; a directory left out hides all it holds."""

from std.fs import read_file, is_dir, exists
from std.process import env_var

class Rule:
    """One line of an ignore file.

    base: the absolute directory the rule is relative to.
    pattern: the glob, without its `!`, leading or trailing `/`.
    negate: `!`: the rule takes a path back.
    dir_only: a trailing `/`: the rule matches directories only.
    anchored: the pattern has a `/`: it matches the path from `base`;
        else it matches a name at any depth.
    prefix: `base` and a `/`: the paths the rule applies to start with it.
    skip: how many characters `prefix` has (where an anchored pattern's
        match starts in the path).
    literal: the pattern has no wildcard: it is compared as a string.
    head: what a matching path starts with: `prefix` and the pattern's
        text before its first wildcard (anchored), else that text at the
        start of the name.
    tail: the pattern's text after its last wildcard: what a matching
        path ends with.
    """
    base: str
    pattern: list[char]
    negate: bool
    dir_only: bool
    anchored: bool
    prefix: str
    skip: int
    literal: bool
    head: str
    tail: str

def __is_wild(c: char) -> bool:
    """Whether a pattern character is a wildcard (or an escape, which a
    plain comparison would not honour).

    c: the character.
    returns: whether it is.
    """
    return c == '*' or c == '?' or c == '[' or c == ']' or c == '\\'

def __rule(base: str, pattern: str, negate: bool, dir_only: bool, anchored: bool) -> Rule:
    """A rule with what is computed once to test it fast: its literal
    start and end, whether it is a plain string.

    base: the directory it applies to.
    pattern: its glob.
    negate: `!`.
    dir_only: a trailing `/`.
    anchored: it has a `/`.
    returns: the rule.
    """
    var p = list(pattern)
    var first = len(p)
    var last = -1
    for k in range(len(p)):
        if __is_wild(p[k]):
            if first == len(p):
                first = k
            last = k
    var prefix = base + "/"
    var head = "".join([str(c) for c in p[0:first]])
    var tail = "".join([str(c) for c in p[last + 1:]])
    return Rule(
        base,
        p,
        negate,
        dir_only,
        anchored,
        prefix,
        len(list(prefix)),
        last < 0,
        prefix + head if anchored else head,
        tail,
    )

def parse_rules(text: str, base: str) -> list[Rule]:
    """An ignore file's rules.

    text: the file's text.
    base: the directory it applies to (absolute).
    returns: its rules, in order.
    """
    var out: list[Rule] = []
    for raw in text.split("\n"):
        var line = raw
        if line.ends_with("\r"):
            line = line[0:len(line) - 1]
        if line == "" or line.starts_with("#"):
            continue
        # trailing spaces go, unless the last one is escaped
        while line.ends_with(" ") and not line.ends_with("\\ "):
            line = line[0:len(line) - 1]
        if line == "":
            continue
        var negate = false
        if line.starts_with("!"):
            negate = true
            line = line[1:]
        elif line.starts_with("\\!") or line.starts_with("\\#"):
            line = line[1:]
        var dir_only = false
        if line.ends_with("/"):
            dir_only = true
            line = line[0:len(line) - 1]
        var anchored = line.contains("/")
        if line.starts_with("/"):
            line = line[1:]
        if line == "":
            continue
        out.append(__rule(base, line, negate, dir_only, anchored))
    return out

def __class_end(p: list[char], i: int) -> int:
    """Where a `[...]` class ends.

    p: the pattern.
    i: the position of its `[`.
    returns: the position of its `]`, -1 when it has none.
    """
    var k = i + 1
    if k < len(p) and (p[k] == '!' or p[k] == '^'):
        k += 1
    if k < len(p) and p[k] == ']':
        k += 1
    while k < len(p):
        if p[k] == ']':
            return k
        k += 1
    return -1

def __in_class(p: list[char], i: int, end: int, c: char) -> bool:
    """Whether a character is in the `[...]` class at `i`.

    p: the pattern.
    i: the position of its `[`.
    end: the position of its `]`.
    c: the character.
    returns: whether it is in.
    """
    var k = i + 1
    var neg = false
    if p[k] == '!' or p[k] == '^':
        neg = true
        k += 1
    var hit = false
    while k < end:
        var a = p[k]
        if k + 2 < end and p[k + 1] == '-':
            if int(a) <= int(c) and int(c) <= int(p[k + 2]):
                hit = true
            k += 3
        else:
            if a == c:
                hit = true
            k += 1
    return hit != neg

def glob_match(p: list[char], i: int, s: list[char], j: int) -> bool:
    """Whether a glob matches a path, from positions on: `*` any run
    within a name, `?` one character of a name, `[...]` a class, `**/`
    any directories (none included), a trailing `/**` all inside, `\\`
    escaping the next character.

    p: the pattern.
    i: where in it.
    s: the path.
    j: where in it.
    returns: whether the rest matches.
    """
    var pi = i
    var sj = j
    while pi < len(p):
        var c = p[pi]
        if c == '*':
            var double = pi + 1 < len(p) and p[pi + 1] == '*'
            var seg_start = pi == 0 or p[pi - 1] == '/'
            if double and seg_start and pi + 2 == len(p):
                return true
            if double and seg_start and p[pi + 2] == '/':
                var rest = pi + 3
                if glob_match(p, rest, s, sj):
                    return true
                for t in range(sj, len(s)):
                    if s[t] == '/' and glob_match(p, rest, s, t + 1):
                        return true
                return false
            var after = pi + 2 if double else pi + 1
            for t in range(sj, len(s) + 1):
                if glob_match(p, after, s, t):
                    return true
                if t < len(s) and s[t] == '/':
                    return false
            return false
        if sj >= len(s):
            return false
        if c == '?':
            if s[sj] == '/':
                return false
        elif c == '[' and __class_end(p, pi) > 0:
            var end = __class_end(p, pi)
            if s[sj] == '/' or not __in_class(p, pi, end, s[sj]):
                return false
            pi = end
        else:
            if c == '\\' and pi + 1 < len(p):
                pi += 1
                c = p[pi]
            if s[sj] != c:
                return false
        pi += 1
        sj += 1
    return sj == len(s)

def ignored(rules: list[Rule], path: str, dir: bool) -> bool:
    """Whether the rules leave a path out (the last match decides).

    rules: the rules, outermost first.
    path: the absolute path.
    dir: whether it is a directory.
    returns: whether it is left out.
    """
    var out = false
    var cut = path.byte_len()
    while cut > 0 and path.byte(cut - 1) != uint8(47):
        cut -= 1
    var name = path.byte_slice(cut, path.byte_len())
    # the path as characters, made at the first rule a glob decides
    var chars: list[char] = []
    var name_at = -1
    for r in rules:
        # a rule that cannot change the outcome is not tested
        if r.negate != out:
            continue
        if r.dir_only and not dir:
            continue
        if not path.starts_with(r.prefix) or not path.ends_with(r.tail):
            continue
        var hit = false
        if r.anchored:
            if not path.starts_with(r.head):
                continue
            if r.literal:
                hit = path.byte_len() == r.head.byte_len()
            else:
                if name_at < 0:
                    chars = list(path)
                    name_at = len(chars) - len(list(name))
                hit = glob_match(r.pattern, 0, chars, r.skip)
        else:
            if not name.starts_with(r.head):
                continue
            if r.literal:
                hit = name.byte_len() == r.head.byte_len()
            else:
                if name_at < 0:
                    chars = list(path)
                    name_at = len(chars) - len(list(name))
                hit = glob_match(r.pattern, 0, chars, name_at)
        if hit:
            out = not r.negate
    return out

def dir_rules(dir: str) -> list[Rule]:
    """A directory's own ignore files' rules (`.gitignore`, then `.ignore`,
    which takes precedence).

    dir: the directory (absolute).
    returns: the rules.
    """
    return dir_rules_in(dir, [".gitignore", ".ignore"])

def dir_rules_in(dir: str, names: list[str]) -> list[Rule]:
    """A directory's own ignore files' rules, its entries known (only the
    ignore files among them are read).

    dir: the directory (absolute).
    names: its entries' names.
    returns: the rules.
    """
    var out: list[Rule] = []
    for f in [".gitignore", ".ignore"]:
        if not names.contains(f):
            continue
        match read_file(dir + "/" + f):
            case Ok(t):
                out.extend(parse_rules(t, dir))
            case Err(e):
                pass
    return out

def root_rules(root: str) -> list[Rule]:
    """The rules that apply at a project's root: the user's global file,
    the repository's `.git/info/exclude`, the parents' ignore files
    (outermost first) and the root's own.

    root: the project's directory (absolute).
    returns: the rules, outermost first.
    """
    var out: list[Rule] = []
    var conf = env_var("XDG_CONFIG_HOME").unwrap_or("")
    if conf == "":
        conf = env_var("HOME").unwrap_or("") + "/.config"
    var parts = root.split("/")
    # the repository: the nearest directory with a .git, the root included
    var repo = ""
    var k = len(parts)
    while k > 1 and repo == "":
        var d = "/".join(parts[0:k])
        if exists(d + "/.git"):
            repo = d
        k -= 1
    match read_file(conf + "/git/ignore"):
        case Ok(t):
            # the global rules apply from the repository (else the root)
            out.extend(parse_rules(t, repo if repo != "" else root))
        case Err(e):
            pass
    if repo != "":
        match read_file(repo + "/.git/info/exclude"):
            case Ok(t):
                out.extend(parse_rules(t, repo))
            case Err(e):
                pass
    for n in range(2, len(parts)):
        out.extend(dir_rules("/".join(parts[0:n])))
    out.extend(dir_rules(root))
    return out
