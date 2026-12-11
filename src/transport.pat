"""patedit.transport: what carries the frames (proto.pat) between the
client and the server.

Local use runs the server in the client's process: `local_link` makes a
link holding it, and `exchange` hands it the client's frames, lets it
look at the world, and returns its frames. The frames are text, encoded
and decoded on both sides as on a real connection: nothing else crosses.

A remote client's link is a stream (`stream_link`): its port
(stream.pat) runs `ssh host patedit --attach dir`, or a local `patedit
--attach dir`, and carries the same frames over its stdin and stdout;
the port reconnects by itself and says when the session resumed.

A link can run on a clock of its own and lose, delay, reorder and
repeat frames (`Loss`, with a fixed seed): the protocol test replays a
session through it. `pipe_link` puts real pipes between the client and
a server in this process, with a port on the client's side: the tests
cut it and mend it as a network failure would.
"""

from std.time import perf_counter
from server import Server, new_server
from proto import unframe, K_HELLO, K_ACK
from stream import Port, Wire, make_pipe, fd_nonblock, random_token, ignore_sigpipe, BEAT, HEARTBEAT

class Loss:
    """How a link mistreats frames, each decided at random (a fixed seed:
    the same run every time).

    seed: the random sequence's seed.
    drop: the chance a frame is lost.
    dup: the chance a frame arrives twice.
    delay: the chance a frame is held back.
    hold: the longest a frame is held back, in seconds (frames held
    different times arrive out of order).
    """
    seed: int = 1
    drop: float = 0.0
    dup: float = 0.0
    delay: float = 0.0
    hold: float = 0.0

class FarEnd:
    """The far end of a pipe link: the server's side of the pipes.

    wire: its bytes.
    up: whether the pipes are mended.
    """
    wire: Wire = Wire()
    up: bool = false

@clone
class InFlight:
    """A frame on its way.

    at: when it arrives.
    data: the frame.
    """
    at: float
    data: str

class Link:
    """The client's link to its server.

    virtual: whether time is the link's own (each exchange a tick), not
    the wall clock's.
    ticks: the exchanges so far (the virtual clock).
    tick_s: the seconds a tick stands for.
    loss: how frames are mistreated (none by default).
    rng: the random sequence's state.
    up: the frames on their way to the server.
    down: the frames on their way to the client.
    sent: the frames sent, both ways.
    dropped: those lost.
    duplicated: those repeated.
    delayed: those held back.
    servers: the server, when it runs in this process (one; none for a
    stream transport).
    ports: the client's port of a stream transport (one; none in
    process).
    far: the server's end of a pipe link (one; none otherwise).
    """
    virtual: bool = false
    ticks: int = 0
    tick_s: float = 0.02
    loss: Loss = Loss()
    rng: int = 1
    up: list[InFlight] = []
    down: list[InFlight] = []
    sent: int = 0
    dropped: int = 0
    duplicated: int = 0
    delayed: int = 0
    private servers: list[Server] = []
    private ports: list[Port] = []
    private far: list[FarEnd] = []

    def now(self) -> float:
        """The link's time.

        returns: seconds (the ticks', or the wall clock's).
        """
        if self.virtual:
            return float(self.ticks) * self.tick_s
        return perf_counter()

    def __rand(var self) -> float:
        """The next number of the random sequence (xorshift64).

        returns: a number in [0, 1).
        """
        var x = self.rng
        x = x ^ (x << 13)
        x = x ^ ((x >> 7) & 0x01ffffffffffffff)
        x = x ^ (x << 17)
        self.rng = x
        return float((x >> 11) & 0x1fffffffffffff) / 9007199254740992.0

    def __put(var self, to_server: bool, f: str, now: float):
        """Send a frame one way, through the loss model.

        to_server: toward the server (else the client).
        f: the frame.
        now: the time.
        """
        self.sent += 1
        var copies = 1
        if self.loss.drop > 0.0 and self.__rand() < self.loss.drop:
            self.dropped += 1
            return
        if self.loss.dup > 0.0 and self.__rand() < self.loss.dup:
            self.duplicated += 1
            copies = 2
        for k in range(copies):
            var at = now
            if self.loss.delay > 0.0 and self.__rand() < self.loss.delay:
                self.delayed += 1
                at = now + self.__rand() * self.loss.hold
            if to_server:
                self.up.append(InFlight(at, f))
            else:
                self.down.append(InFlight(at, f))

    def __arrived(var self, to_server: bool, now: float) -> list[str]:
        """Take the frames arrived one way, in the order they arrive.

        to_server: toward the server (else the client).
        now: the time.
        returns: the frames.
        """
        var q = self.up.clone() if to_server else self.down.clone()
        var out: list[str] = []
        var rest: list[InFlight] = []
        # held frames arrive by their time; frames due together, in order
        var due: list[InFlight] = []
        for x in q:
            if x.at <= now:
                due.append(x.clone())
            else:
                rest.append(x.clone())
        var order = sorted([(due[k].at, k) for k in range(len(due))])
        for o in order:
            out.append(due[o[1]].data)
        if to_server:
            self.up = rest
        else:
            self.down = rest
        return out

    def exchange(var self, frames: list[str]) -> list[str]:
        """Send the client's frames and take the server's: in this process,
        the server takes what arrived, looks at the world, and answers;
        on a stream, the port sends them and takes what arrived.

        frames: the client's frames.
        returns: the server's frames arrived.
        """
        if self.virtual:
            self.ticks += 1
        var now = self.now()
        for f in frames:
            self.__put(true, f, now)
        var got = self.__arrived(true, now)
        if len(self.ports) > 0:
            self.ports[0].tick(now)
            self.ports[0].send(got, now)
            if len(self.far) > 0:
                self.__far_step(now)
            return self.ports[0].take(now)
        if len(self.servers) > 0:
            for f in got:
                self.servers[0].receive(f)
            for f in self.servers[0].step(now):
                self.__put(false, f, now)
        return self.__arrived(false, now)

    def __far_step(var self, now: float):
        """The pipe link's server: it reads its end of the pipes, answers
        a hello, takes the frames, looks at the world, writes its frames
        (through the loss model) and its heartbeat.

        now: the time.
        """
        if not self.far[0].up:
            return
        self.far[0].wire.read_now()
        for f in self.far[0].wire.take(now):
            var kc = unframe(f)
            if kc[0] == K_HELLO:
                var reply = self.servers[0].hello(kc[1])
                self.far[0].wire.send(reply, now)
            elif kc[0] == K_ACK and kc[1] == "":
                pass
            else:
                self.servers[0].receive(f)
        for f in self.servers[0].step(now):
            self.__put(false, f, now)
        for f in self.__arrived(false, now):
            self.far[0].wire.send(f, now)
        if now - self.far[0].wire.last_tx >= BEAT:
            self.far[0].wire.send(HEARTBEAT, now)
        self.far[0].wire.flush()

    def cut(var self):
        """Cut a stream as a network failure would: the pipes of a pipe
        link closed at both ends, a dialed port's command stopped (it
        dials again)."""
        if len(self.ports) == 0:
            return
        if len(self.far) > 0 and self.far[0].up:
            self.far[0].wire.close()
            self.far[0].up = false
        self.ports[0].cut(self.now())

    def mend(var self):
        """Give a pipe link new pipes: the port says hello again (the
        session resumes)."""
        if len(self.far) == 0:
            return
        var up = make_pipe()
        var down = make_pipe()
        self.ports[0].adopt(down[0], up[1], -1, 0, self.now())
        var w = Wire()
        w.rfd = up[0]
        w.wfd = down[1]
        fd_nonblock(w.rfd)
        fd_nonblock(w.wfd)
        w.last_tx = self.now()
        self.far[0].wire = w
        self.far[0].up = true

    def stream(self) -> bool:
        """Whether the link is a stream (a port), not a server in this
        process.

        returns: whether it is.
        """
        return len(self.ports) > 0

    def connected(self) -> bool:
        """Whether the server can be reached now.

        returns: true in process, and while a stream's connection is up.
        """
        return len(self.ports) == 0 or self.ports[0].phase == "up"

    def gone(self) -> bool:
        """Whether a stream's session ended for this client (detached by
        another, or its server ended).

        returns: whether it did.
        """
        return len(self.ports) > 0 and self.ports[0].phase == "gone"

    def status(self) -> str:
        """What the reconnecting bar says.

        returns: it ("" while connected).
        """
        if len(self.ports) == 0:
            return ""
        return self.ports[0].status(self.now())

    def take_resumed(var self) -> bool:
        """Whether a stream's connection resumed the session since the last
        call (the endpoint then sends again what was not acknowledged).

        returns: whether one did.
        """
        if len(self.ports) == 0:
            return false
        return self.ports[0].take_resumed()

    def idle(var self, ms: int):
        """Wait a while for frames to arrive (a stream; nothing in process).

        ms: the longest wait.
        """
        if len(self.ports) > 0 and len(self.far) == 0:
            self.ports[0].idle(ms)

    def set_wake(var self, fd: int):
        """Where a stream's reading task writes when frames arrive (the
        editor's loop waits on it).

        fd: the descriptor.
        """
        if len(self.ports) > 0:
            self.ports[0].set_wake(fd)

    def wait_ms(self) -> int:
        """The longest the editor's loop may wait without looking at the
        link (its heartbeat, its silence, a new attempt).

        returns: milliseconds (a large number in process).
        """
        if len(self.ports) == 0:
            return 1000000
        return 250 if self.ports[0].phase != "up" else 500

    def root(self) -> str:
        """The project's directory as a stream's server named it.

        returns: it ("" before the first connection, and in process).
        """
        return self.ports[0].root if len(self.ports) > 0 else ""

    def phase(self) -> str:
        """A stream's phase: "down", "dialing", "up" or "gone".

        returns: it ("up" in process).
        """
        return self.ports[0].phase if len(self.ports) > 0 else "up"

    def connections(self) -> int:
        """How many times a stream's connection came up.

        returns: the count (1 in process).
        """
        return self.ports[0].connections if len(self.ports) > 0 else 1

    def dial_pid(self) -> int:
        """The process of a stream's command (ssh, or a local attach).

        returns: its pid (0: none).
        """
        return self.ports[0].pid if len(self.ports) > 0 else 0

    def close(var self):
        """End a stream's connection for good."""
        if len(self.ports) > 0:
            self.ports[0].close()
        if len(self.far) > 0 and self.far[0].up:
            self.far[0].wire.close()
            self.far[0].up = false

    def lossy(self) -> bool:
        """Whether frames can be lost or late (a call then keeps
        exchanging until its answer comes).

        returns: whether they can.
        """
        return self.loss.drop > 0.0 or self.loss.delay > 0.0

def local_link(root: str) -> Link:
    """A link to a server of the project in this process.

    root: the project's directory (absolute).
    returns: the link.
    """
    var l = Link()
    l.servers.append(new_server(root))
    return l

def test_link(root: str, loss: own Loss) -> Link:
    """A link to a server in this process, on the link's own clock,
    through a loss model (the protocol test).

    root: the project's directory.
    loss: how frames are mistreated.
    returns: the link.
    """
    var l = local_link(root)
    l.virtual = true
    l.rng = max(1, loss.seed)
    l.loss = move loss
    return l

def stream_link(port: own Port) -> Link:
    """A link to a server through a stream (its port dials it).

    port: the port.
    returns: the link.
    """
    var l = Link()
    l.ports.append(move port)
    return l

def pipe_link(root: str, loss: own Loss) -> Link:
    """A link to a server in this process through real pipes, its port on
    the client's side (read without a task), on the link's own clock,
    through a loss model: the tests of the stream transport.

    root: the project's directory.
    loss: how frames are mistreated (the hello and the heartbeats are
        not).
    returns: the link, its pipes mended.
    """
    ignore_sigpipe()
    var l = test_link(root, move loss)
    var p = Port()
    p.threaded = false
    p.token = random_token()
    p.label = "the test server"
    l.ports.append(move p)
    l.far.append(FarEnd())
    l.mend()
    return l
