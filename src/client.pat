"""patedit.client: the client's end of the connection: requests (sent,
or sent and waited for), document edits, terminal input, the server's
states as copies, its notices.

The editor (app.pat) reaches the server only through a `Conn`: every
call here becomes frames (proto.pat) that the link (transport.pat)
carries.
"""

from std.time import perf_counter
from proto import Writer, Reader, K_REQ, K_EDIT, K_INPUT, K_REPLY, K_NOTE
from sync import Endpoint, RTO
from transport import Link

# a call gives up after this many exchanges without its answer (a server
# gone)
CALL_TRIES = 100000

# ... or after this long (seconds) on a stream, or at once while the
# connection is down: its answer, if it comes, comes after
CALL_WAIT = 30.0

# the terminal input held while the connection is down (bytes): beyond,
# input is refused (`refused`) rather than dropped silently
INPUT_HOLD = 16384

class Conn:
    """The client's connection to its server.

    link: what carries the frames.
    ep: this end's streams and the copies of the server's states.
    next_id: the next request's number.
    replies: the answers received and not taken yet, by request number.
    notices: the notices received and not taken yet: what each is and
        its fields.
    inputs: each terminal's input count (its inputs' numbers).
    held: the terminal input bytes typed while the connection is down.
    refused: the terminal inputs refused since the last look (the bound
        `INPUT_HOLD` reached).
    dropped: the requests whose answers nobody awaits any more (a
        transfer that failed): dropped as they come.
    """
    link: Link
    ep: Endpoint = Endpoint()
    next_id: int = 1
    replies: dict[int, str] = {}
    notices: list[(str, str)] = []
    inputs: dict[int, int] = {}
    held: int = 0
    refused: int = 0
    dropped: set[int] = set()

    def request(var self, op: str, args: Writer) -> int:
        """Send a request (its answer, if awaited, through `wait`).

        op: what is asked.
        args: its arguments.
        returns: its number.
        """
        var id = self.next_id
        self.next_id += 1
        var w = Writer()
        w.i(id)
        w.s(op)
        w.w(args)
        self.ep.push(K_REQ, w)
        return id

    def wait(var self, id: int) -> Reader:
        """Exchange frames until a request's answer comes.

        id: the request's number.
        returns: the answer's fields (empty when the server never
            answered).
        """
        var tries = 0
        var start = perf_counter()
        while not self.replies.contains(id) and tries < CALL_TRIES:
            if self.link.stream():
                if not self.link.connected() or perf_counter() - start > CALL_WAIT:
                    break
            self.pump()
            tries += 1
            if not self.replies.contains(id):
                self.link.idle(10)
        match self.replies.remove(id):
            case Some(s):
                return Reader(s)
            case None:
                return Reader("")

    def take_reply(var self, id: int) -> Option[str]:
        """A request's answer when it came, without waiting.

        id: the request's number.
        returns: the answer's fields, None while it has not come.
        """
        return self.replies.remove(id)

    def drop_replies(var self, ids: list[int]):
        """Forget requests' answers: those come are dropped now, the others
        as they come.

        ids: the requests' numbers.
        """
        for id in ids:
            match self.replies.remove(id):
                case Some(_):
                    pass
                case None:
                    self.dropped.add(id)

    def call(var self, op: str, args: Writer) -> Reader:
        """Send a request and wait for its answer.

        op: what is asked.
        args: its arguments.
        returns: the answer's fields.
        """
        var id = self.request(op, args)
        return self.wait(id)

    def edit(var self, doc: int, version: int, l0: int, c0: int, l1: int, c1: int, text: str):
        """Send a document edit.

        doc: the document's number.
        version: the version the edit makes.
        l0: the first line replaced.
        c0: the byte where the replaced text starts in it.
        l1: the last line replaced.
        c1: the byte where the replaced text ends in it.
        text: the new text.
        """
        var w = Writer()
        w.i(doc)
        w.i(version)
        w.i(l0)
        w.i(c0)
        w.i(l1)
        w.i(c1)
        w.s(text)
        self.ep.push(K_EDIT, w)

    def input(var self, tid: int, op: str, args: Writer):
        """Send terminal input (numbered by terminal).

        tid: the terminal's number.
        op: "bytes", "nul", "resize", "scroll", "select" or "watch".
        args: its arguments.
        """
        if (op == "bytes" or op == "nul") and not self.link.connected():
            var size = args.text().byte_len()
            if self.held + size > INPUT_HOLD:
                self.refused += 1
                return
            self.held += size
        var n = self.inputs.get(tid).unwrap_or(0) + 1
        self.inputs[tid] = n
        var w = Writer()
        w.i(tid)
        w.i(n)
        w.s(op)
        w.w(args)
        self.ep.push(K_INPUT, w)

    def pump(var self):
        """Send what is due and take what arrived: replies are kept by
        number, notices queued, states copied."""
        var now = self.link.now()
        var got = self.link.exchange(self.ep.frames(now, RTO))
        if self.link.take_resumed():
            # a new connection: what was in flight on the old one is lost
            self.ep.rewind()
        if self.link.connected():
            self.held = 0
        for f in got:
            for m in self.ep.receive(f):
                var r = Reader(m[1])
                if m[0] == K_REPLY:
                    var id = r.i()
                    if self.dropped.contains(id):
                        self.dropped.remove(id)
                    else:
                        self.replies[id] = r.s()
                elif m[0] == K_NOTE:
                    var op = r.s()
                    self.notices.append((op, r.s()))

    def take_notices(var self) -> list[(str, str)]:
        """The notices received since the last call.

        returns: each one's kind and fields, in order.
        """
        var n = self.notices.clone()
        self.notices = []
        return n

    def touched(var self) -> set[str]:
        """The states that changed since the last call.

        returns: their names.
        """
        return self.ep.take_touched()

    def entries(self, name: str) -> dict[str, str]:
        """A state's entries.

        name: its name.
        returns: them.
        """
        return self.ep.copy_entries(name)

    def get(self, name: str, key: str) -> str:
        """An entry of a state.

        name: the state's name.
        key: the entry's key.
        returns: its value ("" when absent).
        """
        return self.ep.copy_get(name, key)

    def known(var self, name: str, entries: dict[str, str]):
        """Take a state's entries received in an answer as its first state.

        name: the state's name.
        entries: its entries.
        """
        self.ep.copy_known(name, entries)

    def forget(var self, name: str):
        """Forget a state's copy (its object closed).

        name: the state's name.
        """
        self.ep.drop_copy(name)

    def settled(self) -> bool:
        """Whether every message sent was acknowledged.

        returns: whether it was.
        """
        return len(self.ep.out.pending) == 0
