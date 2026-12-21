import subprocess
from pathlib import Path
from book_vectors import generate
from vectors import write_vectors

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
BUILD.mkdir(exist_ok=True)


# Reproducible Verilator simulation
def call(*args, cwd=ROOT):
    subprocess.run([str(x) for x in args], cwd=cwd, check=True)


def main():
    write_vectors()
    opts = ["-j", "4", "-CFLAGS", "-std=c++20"]
    call(
        "verilator",
        "--binary",
        "--timing",
        *opts,
        "--Mdir",
        BUILD / "mii",
        "-Irtl",
        "-Isim",
        "--top-module",
        "tb_market",
        *sorted((ROOT / "rtl").glob("*.sv")),
        ROOT / "sim/tb_market.sv",
    )
    call(BUILD / "mii/Vtb_market", cwd=ROOT / "sim")
    generate(BUILD / "book.txt")
    call(
        "verilator",
        "--cc",
        "--exe",
        "--build",
        *opts,
        "--Mdir",
        BUILD / "diff",
        "--top-module",
        "book_engine",
        "rtl/book_engine.sv",
        ROOT / "tests/book_diff.cpp",
    )
    call(BUILD / "diff/Vbook_engine", BUILD / "book.txt")


if __name__ == "__main__":
    main()
