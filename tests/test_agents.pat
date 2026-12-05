"""Agent terminals: the `+` of the bottom pane lists a shell, the agents
(Claude Code, Codex, Vibe, configured ones), *New agent…* and a typed
command; several agent tabs at once, each saved with the command
resuming its session; Claude Code tabs, and commands with `{session}`,
get session ids of their own; agent commands find the shell's aliases."""

from std.fs import read_file, write_file, exists
from std.process import run_process
from patty.term import headless, Terminal
from patedit.app import App
from patedit.agents import Agent, session_commands, default_resume, parse_agents, new_uuid, first_word, agent_line, check_agent, shell_quote, interactive, agents_file
from patedit.json import parse, jfield, jitems, jkeys, jstr_or, jint_or, jbool_or
from util import scratch, editor, frames, wait_screen, state_of

def test_session_commands():
    """A plain `claude` gets a session id and resumes by it (starting that
    session when there is none yet); a command that already names its
    session, and other agents, keep theirs."""
    var id = new_uuid()
    assert id.byte_len() == 36
    assert id.byte_slice(14, 15) == "4"
    assert len(id.split("-")) == 5
    assert new_uuid() != id
    var c = session_commands("claude", "claude --continue", id)
    assert c[0] == "claude --session-id " + id
    assert c[1] == "claude --resume " + id + " || claude --session-id " + id
    var m = session_commands("claude --model opus", "x", id)
    assert m[0] == "claude --model opus --session-id " + id
    assert session_commands("claude --continue", "claude --continue", id)[0] == "claude --continue"
    assert session_commands("vibe", "vibe --continue", id)[1] == "vibe --continue"
    assert default_resume("vibe") == "vibe --continue"
    assert default_resume("codex") == "codex resume --last"
    assert default_resume("aider") == ""
    assert first_word("/usr/local/bin/claude --x") == "claude"
    var ags = parse_agents("# mine\naider --yes\nmy-agent --go | my-agent --again\n\n")
    assert len(ags) == 2
    assert ags[0].command == "aider --yes"
    assert ags[0].resume == ""
    assert ags[1].command == "my-agent --go"
    assert ags[1].resume == "my-agent --again"

def __plus(a: var App, t: var Terminal):
    """Click the bottom pane's `+`.

    a: the editor.
    t: the terminal.
    """
    var y = a.term_rect.y - 1
    var x = t.size()[0] - 2
    t.send_mouse("press", "left", x, y)
    t.send_mouse("release", "left", x, y)
    frames(a, t)

def __choose(a: var App, t: var Terminal, value: str):
    """Select an item of the palette by its value and run it.

    a: the editor.
    t: the terminal.
    value: the item's value.
    """
    for k in range(len(a.palette.values)):
        if a.palette.values[k] == value:
            a.palette.sel = k
    t.send("enter")
    frames(a, t)

def test_plus_offers_agents_and_runs_several() throws ValueError:
    """`+` lists Shell, the default agent, Claude Code, Codex and Vibe, and
    a typed command; two typed agents run side by side in their own tabs;
    the state file keeps each tab's command and resume command, and a new
    editor restores them all.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var t = headless(110, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    frames(a, t)
    __plus(a, t)
    assert a.palette.open
    assert a.palette.mode == "terminals"
    var s = t.screen()
    print(s)
    assert s.contains("Shell")
    assert s.contains("Agent: claude")
    assert s.contains("Agent: codex")
    assert s.contains("Agent: vibe")
    t.send_text("sh -c 'echo first-agent-up; exec sh'")
    frames(a, t)
    assert t.screen().contains("Run as agent: sh -c")
    __choose(a, t, "run:sh -c 'echo first-agent-up; exec sh'")
    assert len(a.terms) == 3
    assert a.terms[2].name == "sh"
    assert a.terms[2].kind == "agent"
    assert wait_screen(a, t, "first-agent-up")
    __plus(a, t)
    t.send_text("sh -c 'echo second-agent-up; exec sh'")
    frames(a, t)
    __choose(a, t, "run:sh -c 'echo second-agent-up; exec sh'")
    assert len(a.terms) == 4
    assert a.terms[3].name == "sh 2"
    assert wait_screen(a, t, "second-agent-up")
    # the first still runs
    a.term_active = 2
    a.focus = "term"
    frames(a, t)
    t.send_text("echo still-$((20+1))")
    t.send("enter")
    assert wait_screen(a, t, "still-21")
    # a shell from the list
    __plus(a, t)
    __choose(a, t, "shell")
    assert len(a.terms) == 5
    assert a.terms[4].kind == "shell"
    a.save_state()
    a.close_terms()
    var st = parse(read_file(state_of(root) + "/state.json").unwrap_or(""))
    var terms = jitems(jfield(st, "terms"))
    assert len(terms) == 5
    assert jstr_or(jfield(terms[2], "command"), "") == "sh -c 'echo first-agent-up; exec sh'"
    assert jstr_or(jfield(terms[3], "resume"), "") == "sh -c 'echo second-agent-up; exec sh'"
    var b = editor(root)
    b.load_state()
    assert len(b.terms) == 5
    assert b.terms[3].name == "sh 2"
    assert b.terms[3].kind == "agent"

def test_session_placeholder_and_named_lines():
    """`{session}` becomes the tab's session id in both commands (the
    resume falling back to the start); configuration lines with and
    without a name; a saved line read back; the quoting of a command
    run in the user's shell."""
    var id = new_uuid()
    var c = session_commands(
        "claude-work --session-id {session}",
        "claude-work --resume {session}",
        id,
    )
    assert c[0] == "claude-work --session-id " + id
    assert c[1] == "claude-work --resume " + id + " || claude-work --session-id " + id
    # a resume without the placeholder, none, or a start without it
    assert session_commands("ag --id {session}", "ag --last", id)[1] == "ag --last"
    assert session_commands("ag --id {session}", "", id)[1] == "ag --id " + id
    assert session_commands("ag", "ag --resume {session}", id)[0] == "ag"
    assert session_commands("ag", "ag --resume {session}", id)[1] == "ag --resume " + id
    # the plain claude stays as it was
    assert session_commands("claude", "claude --continue", id)[0] == "claude --session-id " + id
    var ags = parse_agents(
        "aider --yes\nClaude Work: claude-work --session-id {session} | claude-work --resume {session}\nmine (2): my-agent\nsh -c 'echo a:b'\nbad:x\n",
    )
    assert len(ags) == 5
    assert ags[0].name == ""
    assert ags[0].command == "aider --yes"
    assert ags[1].name == "Claude Work"
    assert ags[1].command == "claude-work --session-id {session}"
    assert ags[1].resume == "claude-work --resume {session}"
    assert ags[1].label() == "Claude Work"
    assert ags[2].name == "mine (2)"
    assert ags[2].command == "my-agent"
    assert ags[3].name == ""
    assert ags[3].command == "sh -c 'echo a:b'"
    assert ags[4].name == ""
    assert ags[4].command == "bad:x"
    var a = Agent("x --s {session}", "x --r {session}", "My X")
    assert agent_line(a) == "My X: x --s {session} | x --r {session}"
    var back = parse_agents(agent_line(a))[0]
    assert back.name == "My X" and back.command == a.command and back.resume == a.resume
    assert check_agent(Agent("x", "", "")) != ""
    assert check_agent(Agent("x", "", "a:b")) != ""
    assert check_agent(Agent("", "", "ok")) != ""
    assert check_agent(Agent("x | y", "", "ok")) != ""
    assert check_agent(Agent("x", "", "ok")) == ""
    # quoting: the command comes back as it was, quotes and $ included
    assert shell_quote("it's") == "'it'\\''s'"
    assert interactive("say 'it''s' $HOME", "") == "say 'it''s' $HOME"
    assert interactive("say", "/bin/zsh") == "exec '/bin/zsh' -ic 'say'"
    var r = run_process(
        ["/bin/sh", "-c", interactive("printf '%s|' \"it's\" '$HOME' a\\ b", "/bin/sh")],
    )
    assert r.unwrap().out == "it's|$HOME|a b|"

def __rc_dir() -> str:
    """A scratch directory with a `.zshrc` and a `.bashrc` defining an
    alias and a function, and a `zsh` wrapper reading that `.zshrc`.

    returns: its path.
    """
    var rc = "alias hello-agent='echo alias-ran'\nhi_fn() { echo \"function-ran $1\"; }\n"
    var d = scratch([(".zshrc", rc), (".bashrc", rc)])
    write_file(d + "/zsh", "#!/bin/sh\nZDOTDIR='" + d + "' exec /bin/zsh \"$@\"\n")
    run_process(["chmod", "+x", d + "/zsh"])
    return d

def test_agent_commands_find_shell_aliases():
    """An agent command runs in the user's shell, interactively: zsh (its
    `.zshrc`) and bash (its `.bashrc`) find the aliases and functions
    defined there; in a tab, an alias as the agent's command runs."""
    var d = __rc_dir()
    if exists("/bin/zsh"):
        var z = run_process(
            ["/bin/sh", "-c", interactive("hello-agent; hi_fn 'x y'", "/bin/zsh")],
            env = {"ZDOTDIR": d},
        )
        var zo = z.unwrap().out
        assert zo.contains("alias-ran")
        assert zo.contains("function-ran x y")
    if exists("/bin/bash"):
        var b = run_process(
            ["/bin/sh", "-c", interactive("hello-agent; hi_fn 'x y'", "/bin/bash")],
            env = {"HOME": d},
        )
        var bo = b.unwrap().out
        assert bo.contains("alias-ran")
        assert bo.contains("function-ran x y")
    if not exists("/bin/zsh"):
        return
    # in a tab: patedit's own pty, the wrapper standing for $SHELL
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    a.opts.agent_shell = d + "/zsh"
    var t = headless(110, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    a.new_agent(t, "hello-agent; hi_fn tab; exec sh", "")
    assert wait_screen(a, t, "alias-ran")
    assert wait_screen(a, t, "function-ran tab")
    a.close_terms()

def __field_text(t: var Terminal, s: str):
    """Replace the focused field's text.

    t: the terminal.
    s: the new text.
    """
    t.send("ctrl+e")
    t.send("ctrl+u")
    t.send_text(s)

def test_new_agent_form_saves_and_resumes() throws ValueError:
    """`+` > *New agent…* opens the form, prefilled for Claude Code; Esc
    cancels; a missing name keeps it open with its reason; Enter saves the
    agent to the configuration file, in the list by its name since; its
    tab gets the session id in both commands and, the project reopened,
    resumes by it.

    throws ValueError: the state file is not JSON.
    """
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root, true)
    var conf = agents_file()
    var t = headless(110, 30)
    frames(a, t)
    a.start_terms(t, [], false)
    frames(a, t)
    __plus(a, t)
    assert t.screen().contains("New agent…")
    __choose(a, t, "add_agent")
    assert a.agent_form.open
    var s = t.screen()
    assert s.contains("New agent")
    assert s.contains("claude --session-id {session}")
    assert s.contains("claude --resume {session}")
    t.send("esc")
    frames(a, t)
    assert not a.agent_form.open
    assert not exists(conf)
    # from the command palette; Enter without a name stays
    a.run("add_agent", t)
    frames(a, t)
    assert a.agent_form.open
    t.send("enter")
    frames(a, t)
    assert a.agent_form.open
    assert t.screen().contains("needs a name")
    assert not exists(conf)
    t.send_text("Claude Work")
    t.send("tab")
    frames(a, t)
    __field_text(t, "sh -c 'echo work-start-{session}; exec sh'")
    t.send("tab")
    frames(a, t)
    __field_text(t, "sh -c 'echo work-again-{session}; exec sh'")
    frames(a, t)
    assert a.agent_form.name == "Claude Work"
    assert a.agent_form.start == "sh -c 'echo work-start-{session}; exec sh'"
    t.send("enter")
    frames(a, t)
    assert not a.agent_form.open
    assert read_file(conf).unwrap_or("") == "Claude Work: sh -c 'echo work-start-{session}; exec sh' | sh -c 'echo work-again-{session}; exec sh'\n"
    # in the list by its name; its tab
    __plus(a, t)
    assert t.screen().contains("Agent: Claude Work")
    var v = ""
    for k in range(len(a.palette.labels)):
        if a.palette.labels[k] == "Agent: Claude Work":
            v = a.palette.values[k]
    assert v != ""
    __choose(a, t, v)
    var n = len(a.terms) - 1
    assert a.terms[n].name == "Claude Work"
    var cmd = a.terms[n].command
    assert cmd.starts_with("sh -c 'echo work-start-") and not cmd.contains("{session}")
    var pre = "sh -c 'echo work-start-"
    var id = cmd.byte_slice(pre.byte_len(), pre.byte_len() + 36)
    assert id.byte_len() == 36 and len(id.split("-")) == 5
    assert a.terms[n].resume == "sh -c 'echo work-again-" + id + "; exec sh' || " + cmd
    assert wait_screen(a, t, "work-start-" + id)
    a.save_state()
    a.close_terms()
    # the project reopened: the tab resumes by its id
    var b = editor(root)
    var hist = b.load_state()
    assert b.terms[n].name == "Claude Work"
    var t2 = headless(110, 30)
    frames(b, t2)
    b.start_terms(t2, hist, true)
    b.term_active = n
    assert wait_screen(b, t2, "work-again-" + id)
    b.close_terms()

def test_edit_agents_opens_the_file():
    """*Agents: edit the list* opens the configuration file in a tab, made
    with a comment saying the format when missing."""
    var root = scratch([("a.txt", "x\n")])
    var a = editor(root)
    var conf = agents_file()
    var t = headless(100, 30)
    frames(a, t)
    a.run("edit_agents", t)
    frames(a, t)
    assert exists(conf)
    assert a.docs[a.active].name == conf
    assert a.docs[a.active].text().contains("{session}")
