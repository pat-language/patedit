"""patedit.transport: what carries the frames (proto.pat) between the
client and the server.

Local use runs the server in the client's process: `local_link` makes a
link holding it, and `exchange` hands it the client's frames, lets it
look at the world, and returns its frames. The frames are text, encoded
and decoded on both sides as on a real connection: nothing else crosses.

A link can run on a clock of its own and lose, delay, reorder and
repeat frames (`Loss`, with a fixed seed): the protocol test replays a
session through it. A stream transport (ssh, stage 2) is another way to
`exchange`: write the frames, read those that arrived (proto's
`split_frames`).
"""

from std.time import perf_counter
from server import Server, new_server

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
        the server takes what arrived, looks at the world, and answers.

        frames: the client's frames.
        returns: the server's frames arrived.
        """
        if self.virtual:
            self.ticks += 1
        var now = self.now()
        for f in frames:
            self.__put(true, f, now)
        var got = self.__arrived(true, now)
        if len(self.servers) > 0:
            for f in got:
                self.servers[0].receive(f)
            for f in self.servers[0].step(now):
                self.__put(false, f, now)
        return self.__arrived(false, now)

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
