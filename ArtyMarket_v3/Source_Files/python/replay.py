import argparse
import csv
import math
import time
from contextlib import ExitStack
from pathlib import Path
from market import Message, BASE, exchange, open_link
from reference import Book


# Deterministic exchange log reader
def records(path):
    with path.open("rb") as f:
        while raw := f.read(24):
            if len(raw) != 24:
                raise ValueError("Last record is truncated")
            yield Message.decode(raw)


# Alternating two-venue update workload
def workload(count):
    for i in range(count):
        v = i % 2
        seq = i // 2 + 1
        yield Message(
            1 if seq == 1 else 2, v, v, 42, seq, v + 1, BASE + 64 + 64 * v + seq % 32, 10 + seq % 90
        )


# Host round-trip distribution
def summarize(samples):
    ns = sorted(samples)

    def pct(p):
        return ns[math.ceil(p * len(ns)) - 1] / 1000

    print(
        f"Host UDP RTT in us for {len(ns)} replies. "
        f"p50 {pct(0.50):.2f}  p99 {pct(0.99):.2f}  p99.9 {pct(0.999):.2f}  max {pct(1):.2f}"
    )


# Fresh-session replay and per-message verification
def main():
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--log", type=Path)
    source.add_argument("--generated", type=int)
    parser.add_argument("--board", action="store_true")
    parser.add_argument("--kill", action="store_true")
    parser.add_argument("--csv", type=Path)
    opt = parser.parse_args()
    if opt.generated is not None and not 1 <= opt.generated <= 1000000:
        parser.error("Use between 1 and 1000000 messages")
    source = records(opt.log) if opt.log else workload(opt.generated)
    model = Book()
    samples = []
    count = intents = 0
    with ExitStack() as stack:
        link = stack.enter_context(open_link()) if opt.board else None
        if opt.csv:
            out = csv.writer(stack.enter_context(opt.csv.open("x", newline="", encoding="ascii")))
            out.writerow(
                ("index", "venue", "sequence", "symbol", "bid", "ask", "flags", "clip", "rtt_ns")
            )
        start = time.perf_counter_ns()
        for count, m in enumerate(source, 1):
            tick = (time.perf_counter_ns() - start) // 10 if link else 0
            want = model.process(m, tick=tick, kill=opt.kill)
            elapsed = ""
            if link:
                actual, elapsed = exchange(link, m)
                if actual != want:
                    raise RuntimeError(
                        f"Mismatch at record {count}. Expected {want}. Received {actual}."
                    )
                samples.append(elapsed)
            if want.status:
                raise RuntimeError(f"Feed rejected at {count}. {want}")
            if opt.csv:
                out.writerow(
                    (
                        count,
                        m.venue,
                        m.seq,
                        m.symbol,
                        want.bid,
                        want.ask,
                        want.flags,
                        want.clip,
                        elapsed,
                    )
                )
            if opt.log:
                print(want)
            intents += want.flags & 1
    if not count:
        raise ValueError("Empty input")
    print(
        "PASS ",
        "Board" if opt.board else "Offline model",
        count,
        "updates, paired intents",
        intents,
    )
    if samples:
        summarize(samples)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, RuntimeError, OSError) as exc:
        raise SystemExit(f"Replay stopped. {exc}") from exc
