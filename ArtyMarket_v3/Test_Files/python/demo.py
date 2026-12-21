import argparse
import time
from market import Message
from market import PORT, BROADCAST, open_link, exchange
from reference import Book


# Repeatable ADD, MODIFY, CANCEL and cross-venue scenarios
def scenario():
    return [
        Message(1, 0, 0, 42, 1, 12345, 101250, 100),
        Message(1, 1, 0, 42, 2, 12346, 101260, 80),
        Message(1, 0, 1, 42, 1, 22345, 101259, 90),
        Message(2, 0, 1, 42, 2, 22345, 101266, 90),
        Message(2, 0, 1, 42, 3, 22345, 101265, 60),
        Message(3, 0, 1, 42, 4, 22345, 0, 0),
        Message(1, 1, 1, 42, 5, 22346, 101240, 45),
        Message(3, 1, 1, 42, 6, 22346, 0, 0),
        Message(3, 1, 0, 42, 3, 12346, 0, 0),
        Message(3, 0, 0, 42, 4, 12345, 0, 0),
    ]


# Invalid traffic must not generate replies
def negative_tests(sock):
    packet = scenario()[0].encode()
    sock.settimeout(0.30)
    for data, port in [(b"FPGA_TEST_0", PORT), (b"XX" + packet[2:], PORT), (packet, 5006)]:
        sock.sendto(data, (BROADCAST, port))
        try:
            data, peer = sock.recvfrom(1024)
        except TimeoutError:
            continue
        raise RuntimeError(f"Unexpected response from {peer} {data.hex()}")
    sock.settimeout(1.0)
    print("PASS  All three invalid datagrams were silent")


# Interactive board test or local reference run
def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--kill", action="store_true", help="Expect physical SW0 high")
    parser.add_argument("--interval", type=float, default=0.5)
    opt = parser.parse_args()
    if not 0 <= opt.interval <= 0.8:
        parser.error("Choose an interval from 0 to 0.8 seconds")
    book = Book()
    sock = None
    try:
        if not opt.offline:
            sock = open_link()
            negative_tests(sock)
        for i, msg in enumerate(scenario()):
            expected = book.process(msg, kill=opt.kill)
            if sock:
                received, elapsed = exchange(sock, msg, version=1 if i == 0 else 2)
                print(f"{received}  host RTT {elapsed / 1000:.1f} us")
                if received != expected:
                    raise RuntimeError(
                        f"Expected {expected}. Check SW0 and reset with BTN0 before each demo."
                    )
                time.sleep(opt.interval)
            else:
                print("MODEL", expected)
        print(
            "Offline model complete"
            if opt.offline
            else "PASS  All 10 board replies match the model"
        )
    except (OSError, RuntimeError, ValueError) as exc:
        raise SystemExit(
            f"Demo stopped. {exc}. Check the adapter, board and firewall guidance in README.md."
        ) from exc
    finally:
        if sock:
            sock.close()


if __name__ == "__main__":
    main()
