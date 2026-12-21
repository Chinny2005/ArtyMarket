import socket
import struct
import time
from dataclasses import dataclass

# Direct Ethernet link configuration
HOST = "192.168.50.1"
BOARD = "192.168.50.2"
BROADCAST = "192.168.50.255"
PORT = 5005
BASE = 101120
WIRE = struct.Struct("!2sBBBBHIIII")
RETURN = struct.Struct("!2sBBBBHIIIHBB")
STATUS = (
    "OK",
    "STALE_SEQ",
    "GAP",
    "HALTED",
    "COLLISION",
    "DUPLICATE",
    "MISSING",
    "INVALID",
    "OVERRUN",
)
KINDS = ("", "ADD", "MODIFY", "CANCEL")


# Feed message
@dataclass(frozen=True)
class Message:
    kind: int
    side: int
    venue: int
    symbol: int
    seq: int
    oid: int
    price: int
    qty: int

    def encode(self, version=2):
        if version == 1 and self.venue != 0:
            raise ValueError("Version 1 has a reserved zero byte")
        return WIRE.pack(
            b"MD",
            version,
            self.kind,
            self.side,
            self.venue,
            self.symbol,
            self.seq,
            self.oid,
            self.price,
            self.qty,
        )

    @classmethod
    def decode(cls, data):
        tag, ver, kind, side, venue, *fields = WIRE.unpack(data)
        if tag != b"MD" or ver not in (1, 2) or venue >= ver or kind not in (1, 2, 3) or side > 1:
            raise ValueError("Unsupported market message")
        return cls(kind, side, venue, *fields)


# FPGA response
@dataclass(frozen=True)
class Reply:
    status: int
    venue: int
    flags: int
    symbol: int
    seq: int
    bid: int
    ask: int
    clip: int
    buy: int
    sell: int

    def encode(self):
        return RETURN.pack(
            b"MR",
            1,
            self.status,
            self.venue,
            self.flags,
            self.symbol,
            self.seq,
            self.bid,
            self.ask,
            self.clip,
            self.buy,
            self.sell,
        )

    @classmethod
    def decode(cls, data):
        magic, version, *fields = RETURN.unpack(data)
        if magic != b"MR" or version != 1 or fields[0] >= len(STATUS):
            raise ValueError("Invalid reply")
        return cls(*fields)

    def __str__(self):
        text = (
            f"{'AB'[self.venue]} #{self.seq} {STATUS[self.status]} symbol={self.symbol} "
            f"bid={self.bid} ask={self.ask} flags=0x{self.flags:02x}"
        )
        if self.flags & 1:
            ab = "BA" if self.flags & 2 else "AB"
            text += (
                f"  INTENT buy {self.clip} on {ab[0]} at {BASE + self.buy}"
                f" / sell on {ab[1]} at {BASE + self.sell}"
            )
        return text


# Dedicated adapter and ephemeral reply port
def open_link(timeout=1.0):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        sock.bind((HOST, 0))
        sock.settimeout(timeout)
        return sock
    except Exception:
        sock.close()
        raise


# Match replies to the current message
def exchange(sock, msg, version=2):
    start = time.perf_counter_ns()
    sock.sendto(msg.encode(version), (BROADCAST, PORT))
    deadline = time.monotonic() + 1
    while time.monotonic() < deadline:
        data, peer = sock.recvfrom(2048)
        elapsed = time.perf_counter_ns() - start
        if peer != (BOARD, PORT) or len(data) != RETURN.size:
            continue
        reply = Reply.decode(data)
        if (reply.venue, reply.seq, reply.symbol) == (msg.venue, msg.seq, msg.symbol):
            return reply, elapsed
    raise TimeoutError("No matching response")
