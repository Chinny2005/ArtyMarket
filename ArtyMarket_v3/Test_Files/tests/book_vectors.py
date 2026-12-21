import random
import sys
from pathlib import Path
from dataclasses import replace

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))
from market import Message, BASE
from reference import Book


# Command-level golden vectors including risk and rejection paths
def generate(path, count=100000, seed=2027):
    rand = random.Random(seed)
    out = Path(path).open("w", encoding="ascii")
    model = Book()
    status = [0] * 9
    intents = 0
    controls = 0

    def restart():
        nonlocal model, controls
        model = Book()
        controls = 4

    def emit(m, kill=False, lost=False):
        nonlocal intents, controls
        r = model.process(m, kill=kill, overflow=lost)
        intents += r.flags & 1
        status[r.status] += 1
        tag = rand.getrandbits(64).to_bytes(8, "big")
        request = tag + m.encode()
        response = tag + r.encode()
        out.write(f"{controls + int(kill) + 2 * int(lost)} {request.hex()} {response.hex()}\n")
        controls = 0

    # Directed failure recovery
    add = Message(1, 0, 0, 42, 1, 1, BASE + 16, 100)
    for bad in [
        replace(add, seq=2),
        replace(add, seq=2, oid=513),
        replace(add, seq=2, kind=2, side=1),
        replace(add, seq=2, kind=3, oid=2),
        replace(add, seq=2, qty=0),
        replace(add, seq=2, symbol=46),
        replace(add, seq=3),
        replace(add, seq=2, price=BASE + 256),
    ]:
        restart()
        emit(add)
        emit(bad)
        emit(replace(add, seq=2, oid=2))
    restart()
    emit(add, lost=True)

    # Position interlock and rearming
    restart()
    emit(replace(add, side=1, qty=500))
    for i in range(4):
        emit(replace(add, venue=1, price=BASE + 20, seq=2 * i + 1))
        emit(replace(add, venue=1, seq=2 * i + 2, kind=3))

    # All 4096 physical slots
    restart()
    for s in range(42, 46):
        for v in range(2):
            for i in range(512):
                emit(Message(1, i % 2, v, s, model.expected[v], i + 1, BASE + i % 256, 1_000_000))
    assert len(model.slots) == 4096

    # Reproducible randomized book operations
    restart()
    for i in range(count):
        if i and i % 12500 == 0:
            restart()
        v = rand.randrange(2)
        s = rand.randrange(42, 46)
        oid = rand.randint(1, 512)
        old = model.slots.get((s, v, oid % 512))
        seq = model.expected[v]
        if rand.random() < 0.03:
            seq -= 1
        if old:
            action = 2 if rand.randrange(3) else 3
            side = old.side
        else:
            action, side = 1, rand.randrange(2)
        emit(
            Message(action, side, v, s, seq, oid, BASE + rand.randrange(256), rand.randint(1, 200)),
            kill=rand.random() < 0.03,
        )
    out.close()
    print(f"seed={seed} random={count} total={sum(status)} status={status} intents={intents}")


if __name__ == "__main__":
    generate(sys.argv[1])
