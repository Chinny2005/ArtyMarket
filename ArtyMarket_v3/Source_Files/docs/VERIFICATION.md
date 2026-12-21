# Verification and measurements

## Results from the packaged sources

The portable tests were run in a Linux environment using Python 3.12, GCC 14, Verilator 5.054, cocotb 2.1 and Yosys 0.47. The original Windows Vivado 2025.2 build passed all 190 XSim frames but missed timing by 0.562 ns and fell back to distributed RAM for the order tables. Revision 2 corrected RAM inference and the bus skew definitions. The user's second routed checkpoint confirmed 12 RAMB36 and one RAMB18, 2,404 LUTs, 2,748 flip-flops, WNS of -0.382 ns, TNS of -4.242 ns, WHS of +0.036 ns, and 20 failing setup endpoints, all on the system clock. No internal timing endpoints lacked constraints.

The revision 2 critical-path report identified bid_b to clip (14 logic levels) and orders RAM to groups RAM (up to 10 logic levels). Revision 3 adds explicit register boundaries to those chains and separates the final risk calculation. Size is capped at 100 before choosing the minimum, and a removal determines zero occupancy through an equality check in parallel with subtraction. All output formats and functional limits are unchanged. The tests below describe the new RTL. The C++ sources and fixture are unchanged and retain their earlier results. Revision 3 subsequently passed the Windows Vivado build and physical board demonstrations. The portable results below are from the packaged-source development suite. See the next section for the later physical and Windows results. No measured on-fabric core latency or sustained hardware throughput is claimed.

| Check | Observed result |
|---|---|
| Host unit tests | 8 passed, including the legacy wire encoding, reply round trip, risk, sequence and vector checks |
| End-to-end RTL simulation | 190 MII frames, 31 silent drops, 159 exact replies, 155 successful updates, 4 rejected commands, 4 paired intents |
| Book differential test | All 104,130 transactions matched all 256 output bits under reply backpressure. Includes a complete 4,096-slot fill and 100,000 seeded random transactions |
| cocotb book tests | Stale-book suppression and refresh, stale sequence, gap and halt, alternating buy directions and the 10,000-share session boundary passed |
| cocotb FIFO test | 1,500 random 256-bit words in order with independent 10 ns and 38 ns clocks, wraparound and stalls |
| C++ deterministic scenario | 13 updates, 4 fills and 135 matched shares. The log, editable example, UDP loopback and MII fixture matched byte for byte |
| Independent Python matching reference | 10,000 input actions, 12,852 market updates, 5,913 fills and 469,822 shares matched the C++ engine for seed 2027 |
| Yosys structural check | Artix-7 mapping with FlowMap completed, 13 RAMB36E1 blocks inferred and zero problems in the final structural check |

The top-level structural run reports RAM primitive port resizing, real-to-string MMCM parameters and expansion of the age array to registers. Use Vivado's utilization and clock reports for the actual target. Yosys does not place the design, verify the board constraints or simulate the physical MMCM.

## Windows and physical-board results (December 21, 2026)

The following values were reported from the actual Windows desktop and programmed Arty A7-100T, rather than inferred from the portable benchmark. The timing report, utilization report, XSim transcript and host replay CSV from the original run were reviewed as underlying implementation and test evidence. Generated artifacts are excluded from the source-only repository; the commands documented here reproduce them.

| Check | Observed result |
|---|---|
| Vivado 2025.2 routed design | Setup WNS +1.369 ns, hold WHS +0.037 ns; TNS and THS zero, zero failing setup and hold endpoints; bitstream generated and programmed |
| Actual routed resource use | 2,307 LUTs, 2,972 flip-flops, 12 RAMB36, 1 RAMB18, 0 DSP blocks |
| Python hardware demo | Three invalid datagrams silent, ten exact replies, two intents (80 and 45 shares) |
| C++ compilation | Visual Studio Build Tools 2026, MSVC 14.52.37025, x64, `/std:c++20 /O2 /EHsc` |
| C++ self-test | 13 updates, 4 simulated fills, 135 shares, deterministic replay |
| C++ physical board feed | 13 replies; one paired 90-share intent |
| Python replay on physical board | 13/13 replies agree with reference model |
| C++ UDP loopback test | User confirmed pass |
| Independent randomized matching test | User confirmed pass |
| C++ matching-only benchmark | 161,561 scenarios/s; p50 4,500 ns, p99 18,100 ns, p99.9 57,800 ns; digest 34011110000 |
| Host UDP round trip, physical replay | 13 samples; p50 515.20 µs; observed maximum 1,422.40 µs |

The C++ benchmark processes 20,000 complete built-in scenarios and excludes the publisher, log, UDP and FPGA. CPU model was not recorded. The host UDP round trip includes the software/network stack, transmission and FPGA; the reported p99 and p99.9 both equal the maximum because the replay contained only 13 samples. Do not interpret them as statistically robust tail estimates. The four fills belong to the simulated C++ exchange, not external orders.

These demonstrations verify the implemented scope under the tested workloads. A longer board replay, physical ILA core-latency capture, dedicated kill-switch/fault demonstrations and sustained-load characterization are additional tests, not yet confirmed on the physical board.

## Reproduce the tests

For the normal Windows path, follow [the main instructions](../README.md). The included `sim/frames.mem` is ready for XSim. The self-checking bench waits for initialization, drives the PHY at nibble granularity and compares the output to precomputed independent frames, including address, ports, payload, checksums, preamble, FCS and minimum interframe gap. It fails on unexpected or missing replies. The simulation instantiates `accelerator` directly with independent clocks. Clock generation and the physical I/O buffers reside in `top`.

The longer developer suite is optional. For a Unix shell, use Python 3.10 or newer, GNU Make, a C++20 compiler and a recent Verilator 5 with timing support on PATH. Install the optional dependencies into a virtual environment.

```sh
python3 -m venv .venv
. .venv/bin/activate
python3 -m pip install -r requirements-dev.txt
python3 tests/test_host.py
python3 tests/regress.py
python3 -m pytest -q tests
```

`tests/regress.py` regenerates `sim/frames.mem` and `sim/case_count.svh` from `tests/vectors.py`, runs the MII simulation, generates the differential workload in `build/book.txt` and compiles the C++ cycle driver against the RTL. If you deliberately change the stimulus, update the expected counts in `sim/tb_market.sv`. Run the host tests before regeneration to detect an out-of-date packaged fixture. Pytest reports ten tests because it counts the two cocotb target modules as one item each, in addition to eight host tests.

For the C++ publisher and independent matching checks, follow [Exchange simulator](EXCHANGE.md). For the optional Yosys check, use the tested version in a separate environment or install it alongside the developer tools.

```sh
python3 -m pip install yowasp-yosys==0.47.0.0.post805
yowasp-yosys -s tests/structure.ys
```

The script uses the built-in FlowMap pass for LUT mapping. Check for the final `End of script` line. The Windows build uses Vivado's own synthesis and implementation flow.

## Interpreting latency

The cycle driver counts both the edge that accepts a request and the edge after which `reply_valid` first becomes high. The elapsed intervals are one fewer than the printed inclusive count. These results describe just the serialized order engine.

| Outcome | Cases | Inclusive count | Elapsed clock intervals | Nominal time at 100 MHz |
|---|---:|---:|---:|---:|
| Rejected | 2,854 | 11 | 10 | 100 ns |
| ADD or CANCEL | 64,704 | 20 | 19 | 190 ns |
| MODIFY | 36,572 | 25 | 24 | 240 ns |

These times exclude Ethernet reception, checksum validation, FIFO synchronization, waiting for a free transmitter, Ethernet transmission and operating-system scheduling. Both accepted requests and replies are 78 bytes each including preamble, delimiter and FCS. At 100 Mbps the serialization time is 6.24 microseconds per frame. A 12-byte interframe gap adds 0.96 microseconds at sustained load. The resulting theoretical per-direction ceiling is about 138,889 such frames per second. The host demos wait for a response after each request.

To measure PC round-trip times, run `py python\replay.py --generated 10000 --board --csv rtt.csv` on a fresh board session. This uses the PC's performance counter around UDP send and receive. The CSV column `rtt_ns` includes the host, network interface, cable and FPGA. The percentiles summarize one run. For a physical core measurement, capture the core's `take` and `reply_valid` signals in the 100 MHz domain with a Vivado ILA. Use separate probes or timestamps for RX and TX events.

## Physical checks in Vivado

1. Confirm the requested part is `xc7a100tcsg324-1` and the board matches the Arty A7-100T revision D/E pinout. Review the XDC against your PCB revision before loading.
2. Inspect `build/hw/routes.rpt` and `drc.rpt`. Resolve unrouted nets or DRC errors. The script attempts post-route optimization when needed, then stops if the worst returned setup or hold path has negative slack or the skew report contains a violated check. Read the complete reports for any other violations.
3. Check `timing.rpt` for WNS and WHS at least zero, TNS and THS zero, clean pulse widths and constraints on the actual MII pins. Look for the 10 ns system clock, 40 ns RX and TX clocks and generated 25 MHz reference. Inspect `utilization.rpt` to confirm block RAM inference.
4. Inspect `cdc.rpt`, `clocks.rpt` and `skew.rpt`. RX, TX and system are independent. Verify that each Gray pointer reaches only its first synchronizer stage before the second stage. Review the distributed-memory data paths, status synchronizer and asynchronous reset release circuits. Bus skew is constrained to 8 ns between each Gray pointer register bank and its matching first synchronizer stage using the implementation-only fifo_skew.xdc. Inter-domain datapath delay remains constrained to 9 ns. A custom FIFO can trigger structural CDC diagnostics. Trace each reported path and retain the timing bounds. Avoid broad asynchronous clock cuts that override those bounds.
5. The DP83848 100 Mbps timing table gives a 10–30 ns RX delay, 10 ns TX setup and 0 ns TX hold. The supplied XDC budgets an extra 1 ns for board skew, using RX min/max of 9/31 ns and TX min/max of −1/11 ns. This is an engineering assumption. Verify it against the board and PHY revision. LED and PHY reset outputs have no synchronous external sampling clock in this design. The reset interval is generated by a counter. The mechanical switch and button feed synchronizers.
6. Program with SW0 low. Run `demo.py`, then with a fresh reset run `demo.py --kill` with SW0 high, and finally run `fault_demo.py` in a fresh session with SW0 low. Save the actual reports, host CSV and console results for any performance claims.

## Design references

- [Digilent Arty A7-100T master pin map](https://raw.githubusercontent.com/Digilent/digilent-xdc/master/Arty-A7-100-Master.xdc)
- [TI DP83848x PHY data sheet, timing parameters T2.4 and T2.5](https://www.ti.com/lit/ds/symlink/dp83848j.pdf)
- [AMD Vivado 2025.2 Tcl reference for bus skew](https://docs.amd.com/r/2025.2-English/ug835-vivado-tcl-commands/set_bus_skew)
- [AMD Vivado 2025.2 synthesis command](https://docs.amd.com/r/2025.2-English/ug835-vivado-tcl-commands/synth_design)

If revision 3 fails timing, inspect or share build/hw/critical_paths.rpt, timing.rpt, cdc.rpt and skew.rpt. The original routed checkpoint and reports can remain in the first project.
