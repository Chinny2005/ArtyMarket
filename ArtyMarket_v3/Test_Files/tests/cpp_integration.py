import socket
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))
from market import PORT, Message
from paper_peer import serve
from replay import records
from reference import Book


# Compare the C++ matching output to an independently specified trade sequence
def expected():
    rows = [
        (0, 1, 0, 100, 101240, 120),
        (0, 1, 1, 101, 101260, 70),
        (0, 1, 1, 102, 101260, 40),
        (1, 1, 0, 200, 101258, 90),
        (1, 2, 0, 200, 101266, 90),
        (0, 3, 1, 101, 0, 0),
        (0, 2, 1, 102, 101260, 30),
        (1, 3, 0, 200, 0, 0),
        (1, 1, 1, 201, 101250, 40),
        (1, 3, 1, 201, 0, 0),
        (0, 2, 1, 102, 101260, 15),
        (0, 3, 1, 102, 0, 0),
        (0, 3, 0, 100, 0, 0),
    ]
    seq = [0, 0]
    for v, kind, side, oid, px, qty in rows:
        seq[v] += 1
        yield Message(kind, side, v, 42, seq[v], oid, px, qty)


# Real localhost UDP traffic, persistent log and simulation fixture
def main(exe):
    with TemporaryDirectory() as temp, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        log = Path(temp) / "trace.bin"
        sock.bind(("127.0.0.1", PORT))
        sock.settimeout(5)
        with ThreadPoolExecutor(max_workers=1) as pool:
            job = pool.submit(serve, sock, 13)
            subprocess.run([str(exe), "--loopback", str(log)], check=True, timeout=15)
            stream = job.result()
        replay = Path(temp) / "replay.bin"
        subprocess.run(
            [str(exe), "--offline", str(replay), str(ROOT / "examples/orders.txt")],
            check=True,
            stdout=subprocess.PIPE,
            timeout=10,
        )
        assert replay.read_bytes() == stream
        updates = list(records(log))
        model = Book()
        replies = [model.process(x) for x in updates]
        assert [x.clip for x in replies if x.clip] == [90]
        assert not model.slots
        assert updates == list(expected())
        assert (
            stream
            == log.read_bytes()
            == bytes.fromhex((ROOT / "sim/exchange_feed.hex").read_text())
        )
        print("PASS  C++ matching, Python model, UDP log and RTL input fixture agree")


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
