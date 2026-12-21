import argparse
import time
from market import Message, PORT, BROADCAST, open_link


# Original version 1 binary feed
def main():
    arg = argparse.ArgumentParser()
    arg.add_argument("--port", type=int, default=PORT)
    opt = arg.parse_args()
    with open_link() as sock:
        for i in range(20):
            msg = Message(1, 0, 0, 42, i + 1, 12345 + i, 101250 + i, 100)
            data = msg.encode(version=1)
            sock.sendto(data, (BROADCAST, opt.port))
            print(msg, data.hex())
            time.sleep(1)


if __name__ == "__main__":
    main()
