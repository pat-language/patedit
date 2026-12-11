"""patedit.sync: the two ends of a connection, as the protocol
(proto.pat) has them: each end's numbered stream (sent until
acknowledged, taken once and in order), the server's numbered states
(each sent as the difference from the state the client acknowledged)
and the client's copies of them.

Nothing here knows what the messages mean: the server (server.pat) and
the client (client.pat) each own an `Endpoint`, give it the frames that
arrive, and send the frames it returns. Time is the caller's (`now`, in
seconds), so a test can run a connection on a clock of its own.
"""

from proto import (
    Writer,
    Reader,
    frame,
    unframe,
    K_REQ,
    K_EDIT,
    K_INPUT,
    K_REPLY,
    K_NOTE,
    K_STATE,
    K_ACK,
)

# a message or a state not acknowledged after this long is sent again
RTO = 0.25

# the states a server keeps per object while their acknowledgement is
# awaited (beyond: the next difference is the whole state)
KEPT = 32

@clone
class Pending:
    """A message of the numbered stream not acknowledged yet.

    seq: its number.
    data: its frame.
    sent_at: when it was last sent (-1: not yet).
    """
    seq: int
    data: str
    sent_at: float = -1.0

class Outbox:
    """The numbered stream this end sends.

    next: the next message's number.
    pending: the messages sent and not acknowledged, oldest first.
    """
    next: int = 1
    pending: list[Pending] = []

    def push(var self, kind: str, content: str) -> int:
        """Add a message to the stream.

        kind: its kind (proto's K_).
        content: its content after its number.
        returns: its number.
        """
        var seq = self.next
        self.next += 1
        var w = Writer()
        w.i(seq)
        w.raw(content)
        self.pending.append(Pending(seq, frame(kind, w.text())))
        return seq

    def ack(var self, n: int):
        """The other end took the messages up to a number.

        n: the number.
        """
        if len(self.pending) == 0 or self.pending[0].seq > n:
            return
        var keep: list[Pending] = []
        for p in self.pending:
            if p.seq > n:
                keep.append(p.clone())
        self.pending = keep

    def due(var self, now: float, rto: float) -> list[str]:
        """The frames to send now: those never sent, and those sent long
        enough ago without acknowledgement.

        now: the time.
        rto: how long an acknowledgement is awaited.
        returns: the frames, in order.
        """
        var out: list[str] = []
        for k in range(len(self.pending)):
            var at = self.pending[k].sent_at
            if at < 0.0 or now - at >= rto:
                out.append(self.pending[k].data)
                self.pending[k].sent_at = now
        return out

class Inbox:
    """The other end's numbered stream as received.

    next: the number of the next message to take.
    held: the messages received ahead of their turn: kind and content.
    fresh: whether something arrived since the last acknowledgement.
    """
    next: int = 1
    held: dict[int, (str, str)] = {}
    fresh: bool = false

    def accept(var self, seq: int, kind: str, content: str) -> list[(str, str)]:
        """Take a message: it and those it frees, in order (a repeat is
        dropped).

        seq: its number.
        kind: its kind.
        content: its content after its number.
        returns: the messages now in order: kind and content.
        """
        self.fresh = true
        var out: list[(str, str)] = []
        if seq < self.next:
            return out
        if seq > self.next:
            self.held[seq] = (kind, content)
            return out
        out.append((kind, content))
        self.next += 1
        while self.held.contains(self.next):
            match self.held.remove(self.next):
                case Some(m):
                    out.append(m)
                case None:
                    pass
            self.next += 1
        return out

class StateOut:
    """A state the server keeps for the client: entries by key, numbered.

    name: the object's name ("tree", "git", "term:3", ...).
    cur: the entries now.
    num: the number of the last state sent (0: none).
    dirty: whether `cur` changed since.
    acked: the number the client acknowledged (0: none, the empty state).
    base: the entries of the state `acked`.
    sent: the states sent and not acknowledged, by number.
    sent_at: when the last difference went.
    """
    name: str
    cur: dict[str, str] = {}
    num: int = 0
    dirty: bool = false
    acked: int = 0
    base: dict[str, str] = {}
    sent: dict[int, dict[str, str]] = {}
    sent_at: float = -1.0

    def set(var self, key: str, value: str):
        """Set an entry.

        key: its key.
        value: its value.
        """
        if self.cur.get(key) == Some(value):
            return
        self.cur[key] = value
        self.dirty = true

    # pat gap: a method named `drop` is taken for the destructor whatever
    # its signature, and a compiled program then crashes when the object
    # goes out of scope (the interpreter runs it): hence `unset`

    def unset(var self, key: str):
        """Remove an entry.

        key: its key.
        """
        if self.cur.contains(key):
            self.cur.remove(key)
            self.dirty = true

    def keys(self) -> list[str]:
        """The entries' keys.

        returns: them.
        """
        return self.cur.keys()

    def known(var self, entries: dict[str, str]):
        """Take a state the client already holds as state 1 (its entries
        went in a reply).

        entries: the entries.
        """
        self.cur = entries.clone()
        self.base = entries.clone()
        self.num = 1
        self.acked = 1
        self.dirty = false

    def ack(var self, n: int):
        """The client took a state.

        n: its number.
        """
        if n <= self.acked or n > self.num:
            return
        match self.sent.remove(n):
            case Some(s):
                self.base = s
                self.acked = n
            case None:
                # forgotten: the next difference is the whole state
                self.base = {}
                self.acked = 0
        var old: list[int] = []
        for k in self.sent.keys():
            if k < n:
                old.append(k)
        for k in old:
            self.sent.remove(k)

    def diff(var self, now: float, rto: float) -> Option[str]:
        """The frame to send now: the difference from the acknowledged
        state to the current one, when it changed or when the last went
        unacknowledged too long.

        now: the time.
        rto: how long an acknowledgement is awaited.
        returns: the frame, None when nothing is to send.
        """
        if self.dirty:
            self.num += 1
            self.dirty = false
            if len(self.sent) >= KEPT:
                self.sent = {}
            self.sent[self.num] = self.cur.clone()
        elif self.num <= self.acked or now - self.sent_at < rto:
            return None
        self.sent_at = now
        var sets = Writer()
        var nset = 0
        for k in self.cur.keys():
            var v = self.cur[k]
            if self.base.get(k) != Some(v):
                sets.s(k)
                sets.s(v)
                nset += 1
        var dels = Writer()
        var ndel = 0
        for k in self.base.keys():
            if not self.cur.contains(k):
                dels.s(k)
                ndel += 1
        var w = Writer()
        w.s(self.name)
        w.i(self.acked)
        w.i(self.num)
        w.i(self.acked)
        w.i(nset)
        w.raw(sets.text())
        w.i(ndel)
        w.raw(dels.text())
        return Some(frame(K_STATE, w.text()))

class StateIn:
    """The client's copy of a server state.

    name: the object's name.
    states: the states received and still needed, by number (0: the
        empty one).
    latest: the number of the newest.
    """
    name: str
    states: dict[int, dict[str, str]] = {}
    latest: int = 0

    def entries(self) -> dict[str, str]:
        """The newest state's entries.

        returns: them (a copy).
        """
        match self.states.get(self.latest):
            case Some(s):
                return s
            case None:
                return {}

    def get(self, key: str) -> str:
        """An entry of the newest state.

        key: its key.
        returns: its value ("" when absent).
        """
        match self.states.get(self.latest):
            case Some(s):
                return s.get(key).unwrap_or("")
            case None:
                return ""

    def known(var self, entries: dict[str, str]):
        """Take a state received in a reply as state 1.

        entries: its entries.
        """
        self.states = {}
        self.states[1] = entries.clone()
        self.latest = 1

    def apply(var self, r: var Reader) -> bool:
        """Take a difference (its name read already).

        r: the rest of the `S` message.
        returns: whether it gave a newer state.
        """
        var base = r.i()
        var num = r.i()
        var throwaway = r.i()
        if num <= self.latest:
            return false
        var s: dict[str, str] = {}
        if base > 0:
            match self.states.get(base):
                case Some(b):
                    s = move b
                case None:
                    # a base forgotten: the server sends the next from an
                    # acknowledged one
                    return false
        var nset = r.i()
        for k in range(nset):
            var key = r.s()
            var v = r.s()
            s[key] = v
        var ndel = r.i()
        for k in range(ndel):
            var key = r.s()
            s.remove(key)
        self.states[num] = s
        self.latest = num
        var old: list[int] = []
        for k in self.states.keys():
            if k < throwaway and k != num:
                old.append(k)
        for k in old:
            self.states.remove(k)
        return true

class Endpoint:
    """One end of the connection: its numbered stream out, the other's
    in, and the states (the server's, or the client's copies).

    out: the stream sent.
    inbox: the stream received.
    states: the states sent (the server).
    copies: the states received (the client).
    touched: the copies changed since the caller last looked.
    acks_due: the copies whose newest number is to acknowledge.
    nums: the last number of each state forgotten (a state made again
        under its name goes on from there, so the other end takes it as
        newer).
    """
    out: Outbox = Outbox()
    inbox: Inbox = Inbox()
    states: dict[str, StateOut] = {}
    copies: dict[str, StateIn] = {}
    touched: set[str] = set()
    acks_due: set[str] = set()
    nums: dict[str, int] = {}

    def push(var self, kind: str, w: Writer) -> int:
        """Add a message to the numbered stream.

        kind: its kind.
        w: its content after its number.
        returns: its number.
        """
        return self.out.push(kind, w.text())

    def put(var self, name: str, key: str, value: str):
        """Set an entry of a state of this end (the state made when new).

        name: the state's name.
        key: the entry's key.
        value: its value.
        """
        if not self.states.contains(name):
            var s = StateOut(name)
            s.num = self.nums.get(name).unwrap_or(0)
            self.states[name] = s
        self.states[name].set(key, value)

    def unput(var self, name: str, key: str):
        """Remove an entry of a state of this end.

        name: the state's name.
        key: the entry's key.
        """
        if self.states.contains(name):
            self.states[name].unset(key)

    def has(self, name: str, key: str) -> bool:
        """Whether a state of this end has an entry.

        name: the state's name.
        key: the entry's key.
        returns: whether it has.
        """
        if self.states.contains(name):
            return self.states[name].cur.contains(key)
        return false

    def state_keys(self, name: str) -> list[str]:
        """A state's keys.

        name: the state's name.
        returns: its entries' keys ([] for no such state).
        """
        if self.states.contains(name):
            return self.states[name].keys()
        return []

    def state_known(var self, name: str, entries: dict[str, str]):
        """Make a state that the other end already holds as state 1 (its
        entries went in a reply).

        name: the state's name.
        entries: its entries.
        """
        var s = StateOut(name)
        s.known(entries)
        self.states[name] = s

    def forget(var self, name: str):
        """Stop sending a state.

        name: its name.
        """
        match self.states.remove(name):
            case Some(s):
                self.nums[name] = s.num
            case None:
                pass

    def copy_known(var self, name: str, entries: dict[str, str]):
        """Take a state received in a reply as the copy's state 1.

        name: the state's name.
        entries: its entries.
        """
        var c = StateIn(name)
        c.known(entries)
        self.copies[name] = c

    def copy_entries(self, name: str) -> dict[str, str]:
        """A copy's newest entries.

        name: the state's name.
        returns: them ({} for none).
        """
        if self.copies.contains(name):
            return self.copies[name].entries()
        return {}

    def copy_get(self, name: str, key: str) -> str:
        """An entry of a copy's newest state.

        name: the state's name.
        key: the entry's key.
        returns: its value ("" when absent).
        """
        if self.copies.contains(name):
            return self.copies[name].get(key)
        return ""

    def copy_num(self, name: str) -> int:
        """The number of a copy's newest state.

        name: the state's name.
        returns: it (0 for none).
        """
        if self.copies.contains(name):
            return self.copies[name].latest
        return 0

    def drop_copy(var self, name: str):
        """Forget a copy (its object closed).

        name: the state's name.
        """
        if self.copies.contains(name):
            self.copies.remove(name)

    def receive(var self, f: str) -> list[(str, str)]:
        """Take a frame: acknowledgements and state differences are
        handled here; the stream's messages come back in order.

        f: the frame.
        returns: the stream's messages now in order: kind and content
            after the number.
        """
        var nothing: list[(str, str)] = []
        var kc = unframe(f)
        var kind = kc[0]
        var r = Reader(kc[1])
        if kind == K_ACK:
            self.out.ack(r.i())
            var n = r.i()
            for k in range(n):
                var name = r.s()
                var num = r.i()
                if self.states.contains(name):
                    self.states[name].ack(num)
            return nothing
        if kind == K_STATE:
            var name = r.s()
            if not self.copies.contains(name):
                self.copies[name] = StateIn(name)
            if self.copies[name].apply(r):
                self.touched.add(name)
            self.acks_due.add(name)
            return nothing
        if kind == K_REQ or kind == K_EDIT or kind == K_INPUT or kind == K_REPLY or kind == K_NOTE:
            var seq = r.i()
            return self.inbox.accept(seq, kind, r.rest())
        return nothing

    def frames(var self, now: float, rto: float) -> list[str]:
        """The frames to send now: the states' differences, the stream's
        messages due, the acknowledgements due.

        now: the time.
        rto: how long an acknowledgement is awaited.
        returns: the frames, in order.
        """
        var out: list[str] = []
        for name in self.states.keys():
            match self.states[name].diff(now, rto):
                case Some(f):
                    out.append(f)
                case None:
                    pass
        for f in self.out.due(now, rto):
            out.append(f)
        if self.inbox.fresh or len(self.acks_due) > 0:
            self.inbox.fresh = false
            var w = Writer()
            w.i(self.inbox.next - 1)
            w.i(len(self.acks_due))
            for name in self.acks_due:
                w.s(name)
                w.i(self.copies[name].latest if self.copies.contains(name) else 0)
            self.acks_due = set()
            out.append(frame(K_ACK, w.text()))
        return out

    def rewind(var self):
        """Send again at once what is not acknowledged (a connection
        resumed: what was in flight on the old one is lost)."""
        for k in range(len(self.out.pending)):
            self.out.pending[k].sent_at = -1.0
        for name in self.states.keys():
            self.states[name].sent_at = -1.0
        self.inbox.fresh = true

    def restart(var self):
        """Begin a session with a new client: the streams start again from
        1, and each state goes as a whole, as the client holds none (the
        states keep their numbers, which only grow)."""
        self.out = Outbox()
        self.inbox = Inbox()
        self.copies = {}
        self.touched = set()
        self.acks_due = set()
        for name in self.states.keys():
            self.states[name].acked = 0
            self.states[name].base = {}
            self.states[name].sent = {}
            self.states[name].sent_at = -1.0
            self.states[name].dirty = true

    def take_touched(var self) -> set[str]:
        """The copies changed since the last call.

        returns: their names.
        """
        var t = self.touched.clone()
        self.touched = set()
        return t
