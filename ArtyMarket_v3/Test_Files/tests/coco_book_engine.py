from dataclasses import replace
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge, RisingEdge, ClockCycles
from market import Message, Reply
from reference import Book


# Synchronous command handshake
async def transaction(dut, m, kill=False):
    await FallingEdge(dut.clk)
    dut.request.value = int.from_bytes(m.encode(), "big")
    dut.kill.value = int(kill)
    dut.request_valid.value = 1
    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.request_valid.value = 0
    for _ in range(32):
        if dut.reply_valid.value:
            r = Reply.decode(int(dut.response.value).to_bytes(32, "big")[8:])
            await RisingEdge(dut.clk)
            return r
        await FallingEdge(dut.clk)
    raise AssertionError("Core stalled")


# Distinguish aged quotes, live quotes, duplicates and missing data
@cocotb.test()
async def stale_and_gap(dut):
    dut.rst_n.value = 0
    dut.request_valid.value = 0
    dut.reply_ready.value = 1
    dut.kill.value = 0
    dut.overflow.value = 0
    dut.request.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await ClockCycles(dut.clk, 4)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 4100)
    model = Book(stale=100)
    m = Message(1, 1, 0, 42, 1, 1, 101200, 70)
    assert await transaction(dut, m) == model.process(m)
    await ClockCycles(dut.clk, 140)
    n = Message(1, 0, 1, 42, 1, 2, 101205, 90)
    stale = await transaction(dut, n)
    assert stale == model.process(n, tick=150)
    assert stale.clip == 0 and stale.flags & 8
    fresh = replace(m, kind=2, seq=2)
    assert (await transaction(dut, fresh)).clip == 70
    assert (await transaction(dut, fresh)).status == 1
    assert (await transaction(dut, replace(fresh, seq=5))).status == 2
    assert (await transaction(dut, replace(fresh, seq=3))).status == 3
    assert dut.halted.value == 1


# Independent venue directions and session quota
@cocotb.test()
async def session_budget(dut):
    dut.rst_n.value = 0
    dut.request_valid.value = 0
    dut.reply_ready.value = 1
    dut.kill.value = 0
    dut.overflow.value = 0
    dut.request.value = 0
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await ClockCycles(dut.clk, 4)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 4100)
    for i in range(102):
        side = 1 - i % 2
        a = Message(1, side, 0, 45, 2 * i + 1, 11, 101200 if side else 101210, 250)
        b = Message(1, 1 - side, 1, 45, 2 * i + 1, 21, 101210 if side else 101200, 100)
        assert (await transaction(dut, a)).status == 0
        reply = await transaction(dut, b)
        assert reply.status == 0
        if i < 100:
            assert reply.clip == 100 and (reply.flags & 3) == 1 + 2 * (i % 2)
        else:
            assert reply.clip == 0 and reply.flags == 0x44
        for order in (a, b):
            cancel = replace(order, kind=3, seq=order.seq + 1, price=0, qty=0)
            assert (await transaction(dut, cancel)).status == 0
    assert dut.intent_count.value == 100
