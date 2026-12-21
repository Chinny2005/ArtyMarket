import random
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "python"))
from market import Message
from replay import records


# Independent price-time model for storage, priority and routing
def generate(count=10000):
    rng = random.Random(2027)
    orders = {}
    actions = []
    feed = []
    seq = [0, 0]
    shares = fills = 0

    def publish(key, side, price, qty, action):
        v, s, oid = key
        seq[v] += 1
        feed.append(Message(action, side, v, s, seq[v], oid, price if qty else 0, qty))

    def cancel(key):
        side, px, _, _ = orders.pop(key)
        publish(key, side, px, 0, 3)

    def options(venue, symbol, side, limit):
        candidates = []
        for key, (owner, px, qty, t) in orders.items():
            v, s, _ = key
            if symbol != s or owner == side or (venue is not None and venue != v):
                continue
            fee = v if venue is None else 0
            score = (-px if side else px) + fee
            if score <= (-limit if side else limit):
                candidates.append((score, v, t, key))
        return [x[-1] for x in sorted(candidates)]

    # Seeded order stream and expected fills
    for clock in range(count):
        venue = rng.randrange(2)
        symbol = rng.randrange(42, 46)
        oid = rng.randrange(1, 33)
        key = (venue, symbol, oid)
        limit = rng.randrange(101200, 101220)
        qty = rng.randrange(1, 301)
        side = rng.randrange(2)
        route = rng.randrange(7) == 0
        if route:
            actions.append(f"ROUTE {symbol} {side} {limit} {qty}")
        elif key in orders:
            if rng.randrange(4) == 0:
                actions.append(f"CANCEL {venue} {symbol} {oid}")
                cancel(key)
                continue
            side, px, old_qty, age = orders[key]
            actions.append(f"MODIFY {venue} {symbol} {oid} {limit} {qty}")
            if not options(venue, symbol, side, limit):
                t = clock if limit != px or qty > old_qty else age
                orders[key] = (side, limit, qty, t)
                publish(key, side, limit, qty, 2)
                continue
            cancel(key)
        else:
            actions.append(f"ADD {venue} {symbol} {oid} {side} {limit} {qty}")
        for passive in options(None if route else venue, symbol, side, limit):
            maker, px, available, t = orders[passive]
            taken = min(available, qty)
            shares += taken
            fills += 1
            qty -= taken
            if taken == available:
                cancel(passive)
            else:
                orders[passive] = (maker, px, available - taken, t)
                publish(passive, maker, px, available - taken, 2)
            if not qty:
                break
        if qty and not route:
            orders[key] = (side, limit, qty, clock)
            publish(key, side, limit, qty, 1)
    return actions, feed, shares, fills


# Compare every C++ execution event with the Python engine
def main(exe):
    actions, expected, shares, fills = generate()
    with TemporaryDirectory() as temp:
        log = Path(temp) / "market.bin"
        text = Path(temp) / "orders.txt"
        text.write_text("\n".join(actions) + "\n", encoding="ascii")
        p = subprocess.run(
            [str(exe), "--offline", str(log), str(text)],
            text=True,
            stdout=subprocess.PIPE,
            check=True,
            timeout=60,
        )
        assert f"{fills} fills, {shares} shares." in p.stdout
        for i, (actual, want) in enumerate(zip(records(log), expected, strict=True)):
            if actual != want:
                raise AssertionError(f"Event {i} got {actual} instead of {want}")
        print(
            f"PASS  {len(actions)} orders and actions, {len(expected)} updates, {fills} fills, {shares} shares"
        )


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
