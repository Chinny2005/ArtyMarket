import random
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, ClockCycles


# Independent clocks, full and empty stalls and pointer wraparound
@cocotb.test(timeout_time=1, timeout_unit="ms")
async def fifo_order(dut):
    rng = random.Random(2027)
    trace = [rng.getrandbits(256) for _ in range(1500)]
    dut.wrst_n.value = dut.rrst_n.value = 0
    dut.push.value = dut.pop.value = 0
    dut.din.value = 0
    cocotb.start_soon(Clock(dut.wclk, 10, unit="ns").start())
    cocotb.start_soon(Clock(dut.rclk, 38, unit="ns").start())
    await ClockCycles(dut.rclk, 4)
    await FallingEdge(dut.rclk)
    dut.wrst_n.value = dut.rrst_n.value = 1

    async def producer():
        for data in trace:
            await FallingEdge(dut.wclk)
            while dut.full.value or rng.random() < 0.15:
                dut.push.value = 0
                await FallingEdge(dut.wclk)
            dut.push.value = 1
            dut.din.value = data
        await FallingEdge(dut.wclk)
        dut.push.value = 0

    worker = cocotb.start_soon(producer())
    await ClockCycles(dut.rclk, 12)
    assert dut.full.value == 1
    for expected in trace:
        await FallingEdge(dut.rclk)
        while dut.empty.value or rng.random() < 0.25:
            dut.pop.value = 0
            await FallingEdge(dut.rclk)
        assert int(dut.dout.value) == expected
        dut.pop.value = 1
    await FallingEdge(dut.rclk)
    dut.pop.value = 0
    await worker
    await ClockCycles(dut.rclk, 5)
    assert dut.empty.value == 1
