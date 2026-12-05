"""patedit.agents: the coding agents a terminal tab can run, and the
command that resumes each one's session when the project reopens.

Claude Code is started with a session id of patedit's (`--session-id`)
and resumed by it (`--resume`), so several Claude tabs in one project
each come back to their own conversation. Agents without a way to name
the session at its start resume their most recent one in the folder:
Codex with `codex resume --last`, Mistral's Vibe with `vibe --continue`.

A command holding `{session}` gets a fresh session id there when its tab
starts, and its resume command the same id: `claude-work --session-id
{session}` started, `claude-work --resume {session}` resumed (an alias of
Claude Code under another subscription comes back to its own
conversation too).

The list is Claude Code, Codex, Vibe, then the lines of
`~/.config/patedit/agents` (or `$XDG_CONFIG_HOME/patedit/agents`): an
agent per line, `name: command | resume command` (the name and the
resume command optional); `#` starts a comment. The editor's *New
agent* form appends such lines.

Agent commands run in the user's shell, interactively (`$SHELL -ic`),
so the aliases and functions of its rc file are found.
"""

from std.fs import read_file, write_file, exists
from std.process import env_var
from std.crypto import random_bytes
from files import mkdir_p

@clone
class Agent:
    """An agent the new-terminal list offers.

    command: the command starting it (`{session}` in it: a fresh session
    id).
    resume: the command resuming its session ("" for none known: it
    starts afresh).
    name: what the list and its tabs call it ("" for the command's
    program).
    """
    command: str
    resume: str
    name: str = ""

    def label(self) -> str:
        """What the new-terminal list shows.

        returns: the name, else the command.
        """
        return self.name if self.name != "" else self.command

private HEX = "0123456789abcdef"

# the placeholder of a session id in an agent's commands
SESSION = "{session}"

def new_uuid() -> str:
    """A random UUID (version 4).

    returns: the UUID, lower-case hex with dashes.
    """
    var b = random_bytes(16)
    var parts: list[str] = []
    for i in range(16):
        var v = int(b[i])
        if i == 6:
            v = (v & 15) | 64
        if i == 8:
            v = (v & 63) | 128
        if i == 4 or i == 6 or i == 8 or i == 10:
            parts.append("-")
        parts.append(HEX.byte_slice(v >> 4, (v >> 4) + 1) + HEX.byte_slice(v & 15, (v & 15) + 1))
    return "".join(parts)

def first_word(cmd: str) -> str:
    """A command's program name.

    cmd: the command line.
    returns: its first word, without a directory.
    """
    var w = cmd.trim().split(" ")[0]
    var parts = w.split("/")
    return parts[len(parts) - 1]

def session_commands(cmd: str, resume: str, id: str) -> (str, str):
    """The commands a new agent tab runs. `{session}` in them becomes the
    session id (the resume command falling back to the starting one, for a
    session never written to); a plain `claude` command gets the id as
    `--session-id` and resumes by it; others keep theirs.

    cmd: the agent's command.
    resume: its resume command.
    id: a fresh session id.
    returns: the starting command and the resuming one.
    """
    if cmd.contains(SESSION) or resume.contains(SESSION):
        var s = cmd.replace(SESSION, id)
        var r = resume.replace(SESSION, id)
        if r.trim() == "" or r == s:
            return (s, s)
        if not resume.contains(SESSION) or not cmd.contains(SESSION):
            return (s, r)
        return (s, r + " || " + s)
    var c = cmd.trim()
    if first_word(c) != "claude" or c.contains("--resume") or c.contains("--continue") or c.contains("--session-id") or c.contains(" -c") or c.contains(" -r"):
        return (cmd, resume)
    var start = c + " --session-id " + id
    return (start, c + " --resume " + id + " || " + start)

def shell_quote(s: str) -> str:
    """A word as a POSIX shell reads it back unchanged.

    s: the text.
    returns: it in single quotes (a quote inside as `'\\''`).
    """
    return "'" + s.replace("'", "'\\''") + "'"

def interactive(cmd: str, shell: str) -> str:
    """The `/bin/sh -c` line running a command in an interactive shell,
    which reads its rc file first (zsh's `.zshrc`, bash's `.bashrc`): the
    user's aliases and functions are found.

    cmd: the command.
    shell: the shell's path ("" for none: the command as it is).
    returns: the line.
    """
    if shell.trim() == "" or cmd.trim() == "":
        return cmd
    return "exec " + shell_quote(shell) + " -ic " + shell_quote(cmd)

def default_resume(cmd: str) -> str:
    """How a known agent resumes its latest session in a folder.

    cmd: the agent's command.
    returns: the resume command ("" for none known).
    """
    var c = cmd.trim()
    match first_word(c):
        case "claude":
            return c + " --continue"
        case "codex":
            return "codex resume --last"
        case "vibe":
            return c + " --continue"
        case _:
            return ""

def valid_name(name: str) -> bool:
    """Whether a text can name an agent in the configuration file: letters,
    digits, spaces and `-_.+()@`, not empty.

    name: the text.
    returns: true when it can.
    """
    var n = name.trim()
    if n == "":
        return false
    for i in range(n.byte_len()):
        var b = n.byte(i)
        var ok = (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b >= 128
        if not ok and "-_.+()@ ".find(n.byte_slice(i, i + 1)) < 0:
            return false
    return true

def __name_end(l: str) -> int:
    """Where a configuration line's name ends: its `:` followed by a space
    (or the line's end), after name characters only.

    l: the line, trimmed.
    returns: the colon's index, -1 for a line without a name.
    """
    var c = l.find(":")
    if c <= 0:
        return -1
    if c + 1 < l.byte_len() and l.byte(c + 1) != 32:
        return -1
    if not valid_name(l.byte_slice(0, c)):
        return -1
    return c

def parse_agents(text: str) -> list[Agent]:
    """The agents of a configuration file.

    text: the file (`name: command | resume` per line, the name and the
    resume command optional).
    returns: the agents.
    """
    var out: list[Agent] = []
    for raw in text.split("\n"):
        var l = raw.trim()
        if l == "" or l.starts_with("#"):
            continue
        var name = ""
        var c = __name_end(l)
        if c > 0:
            name = l.byte_slice(0, c).trim()
            l = l.byte_slice(c + 1, l.byte_len()).trim()
            if l == "":
                continue
        var bar = l.find(" | ")
        if bar >= 0:
            out.append(
                Agent(l.byte_slice(0, bar).trim(), l.byte_slice(bar + 3, l.byte_len()).trim(), name),
            )
        else:
            out.append(Agent(l, default_resume(l), name))
    return out

def agent_line(a: Agent) -> str:
    """An agent as a line of the configuration file.

    a: the agent.
    returns: the line, without its newline.
    """
    var l = a.command.trim()
    if a.resume.trim() != "":
        l = l + " | " + a.resume.trim()
    if a.name.trim() != "":
        l = a.name.trim() + ": " + l
    return l

def check_agent(a: Agent) -> str:
    """What keeps an agent out of the configuration file.

    a: the agent.
    returns: the reason, "" when it can be saved.
    """
    if not valid_name(a.name):
        return "a name: letters, digits, spaces, -_.+()@"
    if a.command.trim() == "":
        return "a start command"
    if a.command.contains(" | "):
        return "the start command cannot hold ` | ` (it separates the resume command)"
    return ""

def agents_file() -> str:
    """The configuration file of the agents.

    returns: `$XDG_CONFIG_HOME/patedit/agents` (`~/.config/...` by
    default).
    """
    var home = env_var("HOME").unwrap_or("/tmp")
    return env_var("XDG_CONFIG_HOME").unwrap_or(home + "/.config") + "/patedit/agents"

def add_agent(conf: str, a: Agent) -> str:
    """Append an agent to a configuration file (made with its directory
    when missing).

    conf: the file's path.
    a: the agent.
    returns: what went wrong, "" when saved.
    """
    var why = check_agent(a)
    if why != "":
        return why
    var parts = conf.split("/")
    var dir = "/".join(parts[0:len(parts) - 1])
    if dir != "" and not mkdir_p(dir):
        return "cannot make " + dir
    var text = read_file(conf).unwrap_or("") if exists(conf) else ""
    if text != "" and not text.ends_with("\n"):
        text = text + "\n"
    match write_file(conf, text + agent_line(a) + "\n"):
        case Ok(_):
            return ""
        case Err(e):
            return "cannot write " + conf

def agent_list(first: str, first_resume: str) -> list[Agent]:
    """The agents the new-terminal list offers: the default one, Claude
    Code, Codex, Vibe, then the configured ones (each name and command
    once).

    first: the default agent's command.
    first_resume: its resume command.
    returns: the agents.
    """
    var out: list[Agent] = [Agent(first, first_resume)]
    var more: list[Agent] = [Agent("claude", "claude --continue"), Agent("codex", "codex resume --last"), Agent("vibe", "vibe --continue")]
    var path = agents_file()
    if exists(path):
        for a in parse_agents(read_file(path).unwrap_or("")):
            more.append(a.clone())
    for a in more:
        var dup = false
        for b in out:
            if b.command == a.command and b.name == a.name:
                dup = true
        if not dup:
            out.append(a.clone())
    return out
