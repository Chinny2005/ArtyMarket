from dataclasses import replace
from demo import scenario
from market import exchange, open_link
from reference import Book


# Controlled replay, sequence gap and frozen venue test
def main():
    first = scenario()[0]
    book = Book()
    cases = [first, first, replace(first, seq=3, oid=12346), replace(first, seq=2, oid=12346)]
    with open_link() as sock:
        for command in cases:
            received, _ = exchange(sock, command)
            expected = book.process(command)
            print(received)
            if received != expected:
                raise SystemExit(f"Expected {expected}. Start with SW0 low and a new session.")
    print("PASS  Venue A is frozen. Reset with BTN0 and wait for link before restarting.")


if __name__ == "__main__":
    main()
