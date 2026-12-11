"""patedit: a terminal code editor for watching coding agents work.

    patedit [options] [directory]

The directory (default: the current one) is the project: its files are
watched, its state (panes, open files, cursors, terminal tabs and their
histories) is kept under ~/.local/state/patedit/ and restored when it
opens again.

Options:
    --agent CMD     the agent's command (default: claude, or $PATEDIT_AGENT)
    --resume CMD    the command resuming it on reopen (default: claude --continue)
    --shell CMD     the shell tab's command (default: $SHELL)
    --fresh         ignore the saved state
    --no-agent      no agent tab on a fresh start (a shell only)
    --open-server   no editor: on your own machine, open the files that
                    patedit on an ssh server sends (README: Remote files)

Agent commands run in $SHELL interactively (`$SHELL -ic`), so the
aliases and functions of its rc file are found.
"""

from std.args import argv
from std.process import env_var
from patty.term import open_terminal, TermError
from app import App, Options, new_app, open_socket
from server import serve_start, serve_wake, serve_stop
from opener import open_serve
from std.fs import realpath, getcwd

def main() -> int throws TermError:
    """Run patedit until Alt+Q.

    returns: the exit status (2 for a bad command line).
    throws TermError: stdin or stdout is not a terminal.
    """
    var opts = Options()
    opts.agent_shell = env_var("SHELL").unwrap_or("")
    var agent = env_var("PATEDIT_AGENT")
    match agent:
        case Some(a):
            opts.agent = a
            opts.agent_resume = a
        case None:
            pass
    var dir = ""
    var fresh = false
    var no_agent = false
    var args = argv()
    var i = 0
    while i < len(args):
        var a = args[i]
        if (a == "--agent" or a == "--resume" or a == "--shell") and i + 1 < len(args):
            match a:
                case "--agent":
                    opts.agent = args[i + 1]
                    if agent.is_none():
                        opts.agent_resume = args[i + 1]
                case "--resume":
                    opts.agent_resume = args[i + 1]
                case _:
                    opts.shell = args[i + 1]
            i += 2
            continue
        if a == "--":
            pass
        elif a == "--fresh":
            fresh = true
        elif a == "--no-agent":
            no_agent = true
        elif a == "--open-server":
            var err = open_serve(open_socket())
            print("patedit: " + err)
            return 1
        elif a == "-h" or a == "--help":
            print(
                "usage: patedit [--agent CMD] [--resume CMD] [--shell CMD] [--fresh] [--no-agent] [directory] | patedit --open-server",
            )
            return 0
        elif a.starts_with("-"):
            print("patedit: unknown option " + a)
            return 2
        else:
            dir = a
        i += 1
    if opts.agent == "claude" and agent.is_none():
        opts.agent_resume = "claude --continue"
    var root = realpath(dir if dir != "" else getcwd()).unwrap_or("")
    if root == "":
        print("patedit: no such directory: " + dir)
        return 2
    # the server's side runs in this process: its watcher, then the editor
    # joined to it by the protocol in memory
    serve_start(root)
    var app = new_app(root, opts)
    var histories: list[str] = []
    var restored = false
    if fresh:
        app.load_theme()
    else:
        try:
            histories = app.load_state()
            restored = len(app.terms) > 0
        except ValueError as e:
            app.say("state file unreadable: " + e.message())
    if not restored:
        app.default_terms()
        if no_agent:
            app.close_term(0)
    var t = open_terminal()
    t.ctrl_c_quits = false
    t.tab_focus = false
    t.wait_ms = 5000
    t.set_title("patedit " + root)
    serve_wake(t.wake_fd())
    app.start_terms(t, histories, restored)
    while t.frame():
        app.frame(t)
        if app.quitting:
            break
    app.save_state()
    app.close_terms()
    serve_stop()
    return 0
