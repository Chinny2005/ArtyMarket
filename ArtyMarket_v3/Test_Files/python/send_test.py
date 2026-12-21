import argparse
import time
from market import PORT, BROADCAST, open_link


# Plain-text negative test
def main():
    arg = argparse.ArgumentParser()
    arg.add_argument("--port", type=int, default=PORT)
    opt = arg.parse_args()
    with open_link() as sock:
        for i in range(20):
            data = f"FPGA_TEST_{i}".encode()
            sock.sendto(data, (BROADCAST, opt.port))
            print("Sent", data)
            time.sleep(1)


if __name__ == "__main__":
    main()
