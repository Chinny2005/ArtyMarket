import argparse
import socket
from market import PORT, Message
from reference import Book


# Local UDP model for the C++ demo
def serve(sock, count):
    book = Book()
    received = []
    for _ in range(count):
        raw, source = sock.recvfrom(2048)
        request = Message.decode(raw)
        result = book.process(request)
        sock.sendto(result.encode(), source)
        if result.status:
            raise RuntimeError(str(result))
        received.append(raw)
    return b"".join(received)


# Bounded local session
def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--count", type=int, default=13)
    args = parser.parse_args()
    if args.count < 1:
        parser.error("Choose a positive message count")
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", PORT))
        sock.settimeout(60)
        print("Ready for exchange --loopback", flush=True)
        serve(sock, args.count)
        print("PASS ", args.count, "updates processed")


if __name__ == "__main__":
    main()
