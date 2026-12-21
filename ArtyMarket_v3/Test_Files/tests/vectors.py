import binascii
import socket
import struct
import sys
from pathlib import Path
from dataclasses import replace

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))
from market import Message, BOARD, BROADCAST, HOST
from reference import Book
from demo import scenario

# Synthetic PC network adapter
PC = bytes.fromhex("0223456789ab")
FPGA = bytes.fromhex("020000000002")
PRE = b"\x55" * 7 + b"\xd5"


# Internet checksum
def checksum(raw):
    raw += bytes(len(raw) & 1)
    total = sum(n[0] for n in struct.iter_unpack("!H", raw))
    while total >> 16:
        total = (total & 65535) + (total >> 16)
    return 65535 ^ total


# Ethernet preamble and frame check sequence
def wrap(body):
    return PRE + body + struct.pack("<I", binascii.crc32(body))


# Independent Ethernet, IPv4 and UDP frame generator
def frame(
    payload,
    sport=40000,
    dport=5005,
    reply=False,
    frag=0x4000,
    proto=17,
    src=HOST,
    dst=BROADCAST,
    dest_mac=b"\xff" * 6,
    src_mac=PC,
    zero=False,
    broken_ip=False,
    broken_udp=False,
    iplen=52,
    udplen=32,
    ihl=0x45,
    ttl=64,
    etype=0x800,
):
    if reply:
        src, dst, dest_mac, src_mac, sport, dport = BOARD, HOST, PC, FPGA, 5005, sport
    addrs = socket.inet_aton(src) + socket.inet_aton(dst)
    ip = struct.pack("!BBHHHBBH", ihl, 0, iplen, 0, frag, ttl, proto, 0) + addrs
    ip = ip[:10] + struct.pack("!H", checksum(ip) ^ int(broken_ip)) + ip[12:]
    udp = struct.pack("!HHHH", sport, dport, udplen, 0) + payload
    pseudo = addrs + struct.pack("!BBH", 0, proto, udplen)
    check = 0 if zero else (checksum(pseudo + udp) or 65535)
    udp = udp[:6] + struct.pack("!H", check ^ int(broken_udp)) + payload
    return wrap(dest_mac + src_mac + struct.pack("!H", etype) + ip + udp)


# Deterministic receive and transmit cases
def cases():
    book = Book()
    result = []

    def reject(data, flag=0):
        result.append((flag, data, b""))

    def good(m, kill=False, version=2, sport=40000, **kwargs):
        wire = frame(m.encode(version), sport=sport, **kwargs)
        reply = book.process(m, kill=kill)
        result.append((int(kill), wire, frame(reply.encode(), sport=sport, reply=True)))

    sample = scenario()[0].encode()
    wire = frame(sample)
    reject(wire[:-1] + bytes([wire[-1] ^ 1]))
    reject(wire, 2)
    reject(wire, 4)
    reject(wire[:45])
    reject(wrap(wire[8:-4] + b"z"))
    reject(b"\x55\xd5" + wire[8:])
    for patch in (
        dict(broken_ip=True),
        dict(broken_udp=True),
        dict(frag=0x2000),
        dict(frag=1),
        dict(frag=0x8000),
        dict(proto=6),
        dict(etype=0x806),
        dict(dst="10.0.0.1"),
        dict(src="192.168.50.3"),
        dict(sport=0),
        dict(dport=5006),
        dict(ihl=0x46),
        dict(ihl=0x65),
        dict(udplen=31),
        dict(iplen=51),
        dict(ttl=0),
        dict(dest_mac=PC),
        dict(src_mac=b"\xff" * 6),
    ):
        reject(frame(sample, **patch))
    for i, x in ((0, 0), (1, 0), (2, 3), (3, 4), (4, 2), (5, 2)):
        reject(frame(sample[:i] + bytes([x]) + sample[i + 1 :]))
    reject(frame(b"FPGA_TEST_0".ljust(24, b" ")))

    # Captured feed from the C++ exchange
    for line in (ROOT / "sim/exchange_feed.hex").read_text().splitlines():
        good(Message.decode(bytes.fromhex(line)), sport=47001)

    # Continue the same venue sequence numbers
    for i, m in enumerate(scenario()):
        m = replace(m, seq=book.expected[m.venue])
        good(m, version=1 if i == 0 else 2, sport=60000 + i, zero=(i == 2))
    good(scenario()[0])

    # Queue wrap, aggregations, price extremes and phase changes
    for i in range(64):
        v = i & 1
        m = Message(1, v, v, 43, book.expected[v], i + 1, 101120 + 255 * v, 1000000)
        good(m, dst=BOARD, dest_mac=FPGA, sport=51200 + i)
    for i in range(64):
        v = i & 1
        good(Message(3, v, v, 43, book.expected[v], i + 1, 0, 0))

    # Kill switch, clipping, disarm, sequence gap and frozen venue
    for m, kill in (
        (Message(1, 1, 0, 44, book.expected[0], 1, 101200, 200), False),
        (Message(1, 0, 1, 44, book.expected[1], 2, 101210, 500), True),
        (Message(2, 0, 1, 44, book.expected[1] + 1, 2, 101211, 500), False),
        (Message(2, 0, 1, 44, book.expected[1] + 2, 2, 101212, 500), False),
    ):
        good(m, kill=kill)
    good(Message(2, 0, 1, 44, book.expected[1] + 1, 2, 101213, 90))
    good(Message(2, 0, 1, 44, book.expected[1], 2, 101213, 90))
    good(Message(1, 1, 0, 44, book.expected[0], 513, 101200, 20))
    return result


# Portable XSim stimulus and expected reply words
def write_vectors():
    rows = cases()
    lines = []
    for control, raw, reply in rows:
        assert len(raw) <= 80 and len(reply) in (0, 78)
        lines.append(
            (bytes([control, len(raw)]) + raw.ljust(80, b"\0") + reply.ljust(78, b"\0")).hex()
        )
    (ROOT / "sim" / "frames.mem").write_text("\n".join(lines) + "\n", encoding="ascii")
    (ROOT / "sim" / "case_count.svh").write_text(
        f"localparam integer CASE_COUNT = {len(rows)};\n", encoding="ascii"
    )
    print(len(rows), "frames", sum(bool(x[2]) for x in rows), "replies")


if __name__ == "__main__":
    write_vectors()
