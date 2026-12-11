"""patedit: a terminal code editor for watching coding agents work.

    patedit [options] [directory]
    patedit [options] host:directory
    patedit [options] host:

The directory (default: the current one) is the project: its files are
watched, its state (panes, open files, cursors, terminal tabs and their
histories) is kept under ~/.local/state/patedit/ and restored when it
opens again.

`host:directory` opens a project on an ssh host (`ssh host` must work):
the server binary of this version is copied there when missing, the
project's server runs there and outlives the connection (Alt+Q ends it),
and the client reconnects by itself. `host:` lists the host's projects
to choose from.

Options:
    --agent CMD     the agent's command (default: claude, or $PATEDIT_AGENT)
    --resume CMD    the command resuming it on reopen (default: claude --continue)
    --shell CMD     the shell tab's command (default: $SHELL)
    --fresh         ignore the saved state
    --no-agent      no agent tab on a fresh start (a shell only)
    --open-server   no editor: on your own machine, open the files that
                    patedit on an ssh server sends (README: Remote files)
    --server-binary PATH
                    the server binary to copy to a host (development;
                    or $PATEDIT_SERVER_BINARY): default, the one carried
                    beside this client

What a connection runs on the server's machine (not typed by hand):
    --serve DIR     the project's server, detached, on its socket
    --attach DIR    join stdin and stdout to the project's server
                    (started when none runs)
    --list          the projects of this machine, for `patedit host:`

Agent commands run in $SHELL interactively (`$SHELL -ic`), so the
aliases and functions of its rc file are found.
"""

from std.args import argv
from std.process import env_var
from patty.term import open_terminal, TermError, Terminal, headless
from app import App, Options, new_app, new_app_on, open_socket
from server import serve_start, serve_wake, serve_stop
from serve import serve_main, attach_main, list_main
from opener import open_serve
from transport import Link, stream_link
from stream import new_port
from remote import parse_target, deploy, attach_argv, host_projects, pick_project, SSH_BATCH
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
    var server_binary = env_var("PATEDIT_SERVER_BINARY").unwrap_or("")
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
        if (a == "--serve" or a == "--attach" or a == "--server-binary") and i + 1 < len(args):
            match a:
                case "--serve":
                    return serve_main(args[i + 1])
                case "--attach":
                    return attach_main(args[i + 1])
                case _:
                    server_binary = args[i + 1]
            i += 2
            continue
        if a == "--list":
            return list_main()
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
                "usage: patedit [--agent CMD] [--resume CMD] [--shell CMD] [--fresh] [--no-agent] [--server-binary PATH] [directory | host:directory | host:] | patedit --open-server",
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
    var target = parse_target(dir)
    if target.is_some():
        var hd = target.unwrap()
        return remote_main(hd[0], hd[1], opts.clone(), fresh, no_agent, server_binary)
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

def remote_main(
    host: str,
    dir: str,
    opts: own Options,
    fresh: bool,
    no_agent: bool,
    server_binary: str,
) -> int throws TermError:
    """Open a project on an ssh host: deploy the server binary, choose the
    project when none is named, connect, and run the editor until Alt+Q
    (which ends the session) or until the client leaves (which only
    detaches it).

    host: the ssh host.
    dir: the project's directory there ("": choose from its list).
    opts: the options.
    fresh: ignore the saved state (when no session runs there).
    no_agent: no agent tab on a fresh start.
    server_binary: the server binary to copy ("": the carried one).
    returns: the exit status.
    throws TermError: stdin or stdout is not a terminal.
    """
    var bin = ""
    match deploy(host, server_binary):
        case Ok(b):
            bin = b
        case Err(e):
            print("patedit: " + e)
            return 1
    var project = dir
    var t = headless(1, 1)
    var have_t = false
    if project == "":
        match host_projects(host, bin):
            case Ok(ps):
                t = open_terminal()
                have_t = true
                project = pick_project(t, host, ps)
                if project == "":
                    t.restore()
                    return 0
            case Err(e):
                print("patedit: " + e)
                return 1
    # the agents run in the host's own shell, interactively
    var o = opts.clone()
    o.agent_shell = "$SHELL"
    var port = new_port(attach_argv(host, bin, project), host)
    port.batch = SSH_BATCH.clone()
    var link = stream_link(move port)
    # the first connection, before the editor draws (ssh may ask)
    while not link.connected():
        link.exchange([])
        if link.gone() or link.phase() == "down":
            if have_t:
                t.restore()
            print("patedit: " + link.status())
            return 1
        link.idle(50)
    if not have_t:
        t = open_terminal()
    var msg = run_attached(t, move link, move o, fresh, no_agent)
    t.restore()
    if msg == "left: the session goes on":
        msg = msg + " on " + host + " (patedit " + host + ":" + project + " joins it again)"
    if msg != "":
        print("patedit: " + msg)
    return 0

def run_attached(
    t: var Terminal,
    link: own Link,
    opts: own Options,
    fresh: bool,
    no_agent: bool,
) -> str:
    """Run the editor on a server of its own, joined by a stream: the
    session that runs there is joined, else one starts as usual.

    t: the terminal drawn on.
    link: the link (connected).
    opts: the options.
    fresh: ignore the saved state (a new session only).
    no_agent: no agent tab on a fresh start.
    returns: why the client left ("" for Alt+Q, or the input's end).
    """
    var root = link.root()
    var app = new_app_on(root, opts, move link)
    t.ctrl_c_quits = false
    t.tab_focus = false
    t.set_title("patedit " + root)
    app.conn.link.set_wake(t.wake_fd())
    if not app.resume_session(t):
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
        app.start_terms(t, histories, restored)
    while t.frame():
        app.frame(t)
        t.wait_ms = min(t.wait_ms, app.conn.link.wait_ms())
        if app.quitting or app.conn.link.gone():
            break
    if app.conn.link.gone():
        return app.conn.link.status()
    if app.quitting:
        # Alt+Q: the session ends, its terminals and its server with it
        app.save_state()
        app.close_terms()
        app.quit_server()
        app.conn.link.close()
        return ""
    # the client leaves: the session goes on
    if app.conn.link.connected():
        app.save_state()
    app.conn.link.close()
    return "left: the session goes on"
