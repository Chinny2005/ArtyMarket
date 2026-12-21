import sys
from pathlib import Path
import pytest

ROOT = Path(__file__).resolve().parents[1]


# Optional cocotb tests on Verilator
@pytest.mark.parametrize("target", ["book_engine", "async_fifo"])
def test_rtl(target):
    from cocotb_tools.runner import get_runner

    sys.path[:0] = [str(ROOT / "tests"), str(ROOT / "python")]
    runner = get_runner("verilator")
    build = ROOT / "build" / ("coco_" + target)
    params = {"STALE_CYCLES": 100} if target == "book_engine" else {}
    runner.build(
        sources=[ROOT / "rtl" / (target + ".sv")],
        hdl_toplevel=target,
        parameters=params,
        build_dir=build,
        build_args=["-CFLAGS", "-std=c++20"],
    )
    runner.test(hdl_toplevel=target, test_module="coco_" + target, build_dir=build)
