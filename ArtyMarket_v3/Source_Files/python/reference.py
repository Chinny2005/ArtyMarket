from collections import defaultdict
from market import BASE, Reply


# Independent order dictionary and aggregate depth model
class Book:
    def __init__(self, stale=500_000_000):
        self.stale = stale
        self.slots = {}
        self.depth = defaultdict(dict)
        self.expected = [1, 1]
        self.frozen = [False, False]
        self.last = {}
        self.positions = defaultdict(int)
        self.armed = defaultdict(lambda: True)
        self.reserved = 0

    def best(self, symbol, venue, side):
        levels = self.depth[symbol, venue, side]
        if not levels:
            return 0, 0
        px = (min if side else max)(levels)
        return px, levels[px]

    def _validate(self, m, old, overflow):
        if overflow:
            return 8
        if self.frozen[m.venue]:
            return 3
        delta = (m.seq - self.expected[m.venue]) & 0xFFFFFFFF
        if delta:
            return 1 if delta >= (1 << 31) else 2
        if m.symbol not in range(42, 46) or not m.oid:
            return 7
        if m.kind != 3 and not (BASE <= m.price < BASE + 256 and 1 <= m.qty <= 1_000_000):
            return 7
        if old and old.oid != m.oid:
            return 4
        if m.kind == 1 and old:
            return 5
        if m.kind != 1 and not old:
            return 6
        if m.kind == 2 and m.side != old.side:
            return 7
        return 0

    def process(self, m, tick=0, kill=False, overflow=False):
        s, v = m.symbol, m.venue
        key = s, v, m.oid % 512
        old = self.slots.get(key)
        status = self._validate(m, old, overflow)
        if status == 0:
            self.expected[v] = (m.seq + 1) & 0xFFFFFFFF
            self.last[s, v] = tick
            if old:
                levels = self.depth[s, v, old.side]
                levels[old.price] -= old.qty
                if not levels[old.price]:
                    del levels[old.price]
                del self.slots[key]
            if m.kind != 3:
                levels = self.depth[s, v, m.side]
                levels[m.price] = levels.get(m.price, 0) + m.qty
                self.slots[key] = m
        elif status != 1:
            self.frozen[v] = True

        # Price comparison and paired simulated exposure
        stale = any((s, x) not in self.last or tick - self.last[s, x] >= self.stale for x in (0, 1))
        halted = any(self.frozen) or overflow
        edges = []
        for buy_venue in (0, 1):
            ask, aq = self.best(s, buy_venue, 1)
            bid, bq = self.best(s, 1 - buy_venue, 0)
            if aq and bq and bid - ask >= 3:
                edges.append((bid - ask, -buy_venue, min(100, aq, bq), ask, bid))
        flags = (
            (int(overflow) << 7)
            | (int(bool(edges)) << 6)
            | (int(halted) << 5)
            | (int(kill) << 4)
            | (int(stale) << 3)
        )
        clip = buy = sell = 0
        if edges:
            _, neg_venue, n, a, b = max(edges)
            proposed = self.positions[s] + (-n if neg_venue else n)
            if (
                status == 0
                and self.armed[s]
                and not kill
                and not stale
                and not halted
                and abs(proposed) <= 200
                and self.reserved + n <= 10000
            ):
                flags |= 3 if neg_venue else 1
                clip, buy, sell = n, a - BASE, b - BASE
                self.positions[s] = proposed
                self.reserved += n
                self.armed[s] = False
            else:
                flags |= 4
        elif status == 0:
            self.armed[s] = True

        # Updated venue quote
        return Reply(
            status,
            v,
            flags,
            s,
            m.seq,
            self.best(s, v, 0)[0],
            self.best(s, v, 1)[0],
            clip,
            buy,
            sell,
        )
