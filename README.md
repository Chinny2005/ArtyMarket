[README (3).md](https://github.com/user-attachments/files/36682933/README.3.md)
# ArtyMarket — FPGA Market Data Accelerator & C++ Exchange Simulator

A hardware–software trading systems project built around a **Digilent Arty A7-100T**, a **C++20 multi-venue exchange simulator**, and an **independent Python verification suite**. The system processes binary market-data messages sent over a physical 100 Mbps Ethernet connection, maintains FPGA-resident order books, and generates deterministic bid/ask responses and risk-gated simulated cross-venue order intents.

This project is a closed, local laboratory simulation. It does not connect to live exchanges or brokers, submit real orders, or execute real trades.

| Component | Technology | Responsibility |
|---|---|---|
| FPGA data plane | SystemVerilog, Artix-7, MII, Ethernet, IPv4/UDP | Frame validation, clock-domain crossing, hardware order books, risk logic, reply serialization |
| Software exchange | C++20, Winsock/POSIX UDP, atomics | Price-time-priority matching, routed liquidity, binary feed publishing, deterministic logging |
| Verification and tooling | Python, XSim, Verilator, cocotb, pytest | Independent models, traffic generation, replay, protocol checks, differential testing and latency measurement |
| Implementation | Vivado 2025.2, Tcl, XDC | Synthesis, physical implementation, timing closure, programming, and hardware validation |

## Contents

- [Measured results](#measured-results)
- [System architecture](#system-architecture)
- [FPGA hardware and SystemVerilog](#1-fpga-hardware-and-systemverilog)
- [C++20 exchange simulator](#2-c20-exchange-simulator)
- [Python software and verification](#3-python-software-and-verification)
- [Vivado implementation and constraints](#4-vivado-implementation-and-constraints)
- [Simulation, tests and fixtures](#5-simulation-tests-and-fixtures)
- [Run the project](#run-the-project)
- [Repository artifacts and configuration](#repository-artifacts-and-configuration)
- [Engineering tradeoffs and limitations](#engineering-tradeoffs-and-limitations)

## Measured results

The results below distinguish physical-board measurements, host software measurements and RTL simulation. They are based on the successfully tested revision 3.

### Physical FPGA implementation

| Metric | Measured result |
|---|---:|
| FPGA part | XC7A100T-CSG324-1 |
| System clock frequency | 100 MHz |
| PHY RX/TX clock frequencies | 25 MHz |
| Worst negative slack (WNS) | **+1.369 ns** |
| Worst hold slack (WHS) | **+0.037 ns** |
| Total negative slack (TNS) / total hold slack (THS) | 0.000 ns / 0.000 ns |
| Failing setup / hold endpoints | 0 / 0 |
| Fully routed nets | 5,112 / 5,112 |
| Routing errors / DRC checks | 0 / 0 |
| Total LUTs | 2,307 |
| Flip-flops | 2,972 |
| Block RAM | 12 RAMB36 + 1 RAMB18 |
| DSP blocks | 0 |

These values were verified against the original Vivado timing, utilization, routing and DRC reports. The final report stated that all user-specified timing constraints were met. The implemented bitstream was programmed and tested on the physical Arty. The source-only repository omits generated build artifacts; running the supplied Vivado Tcl flow regenerates those reports and the bitstream.

The timing-closure iteration separated synchronous RAM reads, quantity arithmetic, occupancy updates, spread comparison, direction selection, size clipping and risk calculations into registered stages. Revision 2 had −0.382 ns setup slack; revision 3 reached +1.369 ns while preserving the message format and book capacity.

### Integrated hardware and software verification

| Test | Observed result |
|---|---|
| Python physical-board demonstration | 10/10 responses matched the reference model |
| Invalid datagrams in physical demonstration | 3/3 silent |
| C++ matching self-test | 13 published updates, 4 simulated fills, 135 matched shares |
| C++ → FPGA feed → Python replay | 13/13 FPGA replies matched, 1 paired 90-share intent |
| Windows C++ loopback and randomized matching tests | Both passed |
| End-to-end RTL frame simulation | 190 MII frames, 159 matched replies, 31 silent drops |
| Command-level RTL differential regression (portable developer suite) | 104,130 transactions matched, including 100,000 seeded random operations |
| Independent C++ matching reference (portable developer suite) | 10,000 actions, 12,852 matching feed updates, 5,913 fills and 469,822 simulated shares |

The original hardware run produced a binary feed, a per-message reply/RTT CSV and an XSim transcript. Their verified results are reproduced here. Machine-generated logs and binaries are not checked into this repository. The portable regressions are documented in [VERIFICATION.md](docs/VERIFICATION.md), separately from the physical tests.

#### Actual terminal output

C++ deterministic scenario:

```text
PASS  13 market updates, 4 fills, 135 shares, deterministic replay
```

Selected reply from the physical-board replay:

```text
B #2 OK symbol=42 bid=101266 ask=0 flags=0x41  INTENT buy 90 on A at 101260 / sell on B at 101266
PASS  Board 13 updates, paired intents 1
Host UDP RTT in us for 13 replies. p50 515.20  p99 1422.40  p99.9 1422.40  max 1422.40
```

The pair is a **simulated hardware-generated intent**, not a real execution. The difference between the two prices is six gross ticks. The four simulated fills in the C++ output were executed by the software matching engine, not by an external exchange.

XSim RTL scoreboard:

```text
PASS  190 MII frames, 159 replies, 155 updates, 4 rejections, 4 intents
```

### Performance benchmark

C++ matching-engine benchmark (the actual Windows run, MSVC x64 14.52.37025 with `/std:c++20 /O2 /EHsc`):

```text
Scenarios/s 161561  scenario ns p50 4500 p99 18100 p99.9 57800  digest 34011110000
```

| Metric | Observed value |
|---|---:|
| Matching-only workload | 20,000 complete scenarios |
| Throughput | **161,561 scenarios/s** |
| Median complete-scenario latency | **4.5 µs** |
| P99 complete-scenario latency | 18.1 µs |
| P99.9 complete-scenario latency | 57.8 µs |
| Physical host UDP RTT, median of 13 replies | **515.2 µs** |
| Physical host UDP RTT, maximum of 13 replies | 1,422.4 µs |

These measure different scopes:

- The C++ benchmark times the whole built-in matching scenario, including its multiple actions. It excludes log I/O, the publication queue, network transport and FPGA processing. It is **scenarios per second**, not orders per second. The CPU model was not recorded for this run.
- The host UDP RTT includes Windows scheduling, OS networking, Ethernet serialization and FPGA processing. With only 13 observations, the nearest-rank p99 and p99.9 equal the maximum. They do not establish robust tail latency or sustained board throughput.
- The RTL cycle driver measured 10 clock intervals (100 ns) for rejected operations, 19 intervals (190 ns) for ADD/CANCEL, and 24 intervals (240 ns) for MODIFY at the 100 MHz core clock. These are **simulated core processing intervals**, not measured physical wire-to-wire latency. Ethernet receive/transmit and FIFO waiting time are excluded.

## System architecture

```mermaid
---
config:
  theme: base
  themeVariables:
    background: '#FFFFFF'
    primaryColor: '#FFFFFF'
    primaryTextColor: '#000000'
    primaryBorderColor: '#000000'
    secondaryColor: '#FFFFFF'
    secondaryTextColor: '#000000'
    secondaryBorderColor: '#000000'
    tertiaryColor: '#FFFFFF'
    tertiaryTextColor: '#000000'
    tertiaryBorderColor: '#000000'
    mainBkg: '#FFFFFF'
    nodeBorder: '#000000'
    nodeTextColor: '#000000'
    lineColor: '#000000'
    textColor: '#000000'
    clusterBkg: '#FFFFFF'
    clusterBorder: '#000000'
    edgeLabelBackground: '#FFFFFF'
---
flowchart LR
    subgraph SYSTEM["Hardware-software data flow"]
        direction LR
        subgraph HOST["Host PC"]
            O["Editable order stream"] --> X["C++20 matching engine"]
            X --> Q["32-entry SPSC ring"]
            Q --> P["UDP publisher"]
            P --> L["24-byte event log"]
            L --> R["Python replay + reference book"]
        end
        subgraph FPGA["Arty A7-100T"]
            M["MII receive · 25 MHz"] --> V["Ethernet / IPv4 / UDP validation"]
            V --> F1["RX async FIFO"]
            F1 --> E["100 MHz book engine<br/>BRAM · sequences · risk"]
            E --> F2["TX async FIFO"]
            F2 --> T["MII transmit · 25 MHz"]
        end
        P -- "24-byte market update" --> M
        T -- "24-byte UDP reply" --> P
        R -. "Fresh replay" .-> M
        T -. "Exact reply comparison" .-> R
    end
    class O,X,Q,P,L,R,M,V,F1,E,F2,T mono;
    style SYSTEM fill:#FFFFFF,stroke:#000000,color:#000000;
    style HOST fill:#FFFFFF,stroke:#000000,color:#000000;
    style FPGA fill:#FFFFFF,stroke:#000000,color:#000000;
    classDef mono fill:#FFFFFF,stroke:#000000,stroke-width:1.5px,color:#000000;
    linkStyle default stroke:#000000,stroke-width:1.5px,color:#000000;
```

The two projects share a binary wire protocol. The C++ exchange publishes changes in resting order state. The FPGA uses those updates to maintain its own book and identify opportunities. Python independently models the same observable FPGA behavior and compares every returned reply field.

The network is deliberately isolated: the dedicated PC Ethernet adapter uses 192.168.50.1/24, the FPGA uses 192.168.50.2, and the host broadcasts UDP market data to 192.168.50.255:5005. The FPGA responds to the request's source MAC address and UDP port.

### On-wire data format

Both requests and replies are 24 bytes and use network byte order for multibyte fields.

| Request field | Purpose |
|---|---|
| Magic / version | Identify market-data message and supported protocol format |
| Operation / side / venue | ADD, MODIFY or CANCEL; bid or ask; venue A or B |
| Symbol / sequence | Identify instrument and expected market-data ordering |
| Order ID | Map an update to a physical order slot |
| Price / quantity | Absolute price in integer ticks and remaining size |

The reply contains its own magic/version, status, venue, flags, symbol, echoed sequence, best bid, best ask and optional paired intent size and price offsets. See [PROTOCOL.md](docs/PROTOCOL.md) for every byte offset, status code, flag and validation rule.

## 1. FPGA hardware and SystemVerilog

### Receive and transmit datapath

1. The MII receiver converts low-nibble-first PHY data into bytes, detects the Ethernet preamble and start-frame delimiter, and tracks frame completion and physical errors.
2. The packet parser validates the destination/source MAC, IPv4 header and checksum, fragmentation constraints, UDP endpoint and length, optional UDP checksum, payload envelope and final Ethernet CRC. A complete accepted command is placed into an asynchronous FIFO.
3. The 100 MHz core serializes book transactions so each update sees the previously committed state.
4. A second asynchronous FIFO delivers the completed reply to the independent transmit domain. A serializer generates the Ethernet, IPv4 and UDP headers, checksums and FCS before driving the MII transmit pins.

### BRAM-backed book and risk engine

- Four symbols (42–45), two venues and 512 direct-mapped order slots per venue/symbol partition yield **4,096 physical order slots**. Noncolliding live IDs are required within a partition.
- Record RAM holds the full order ID, valid bit, side, price offset and remaining quantity. Separate aggregate RAM holds depth across both sides and 256 price levels for each venue/symbol.
- Hierarchical occupancy bitmaps and priority encoders locate the best bid and ask without scanning every individual order.
- Independent 32-bit venue sequence numbers identify duplicate or missing feed messages. Old messages are ignored; a forward gap or invalid book operation freezes the affected venue. Ingress overflow inhibits further admissions and simulated intents.
- The spread logic compares both cross-venue directions. It requires at least three gross ticks, suppresses stale quotes and uses the smaller displayed size capped at 100 shares.
- The simulated exposure interlock limits each venue/symbol position to ±200 shares and the session's reserved paired quantity to 10,000. SW0 inhibits new intents. No external fills or live order submissions are assumed.
- Overlapping clocks are not assumed to be phase-related. Two 16-entry, 256-bit asynchronous FIFOs use Gray-coded pointers and receiving-domain synchronizers.

### RTL source file guide

Every authored SystemVerilog source file and include is listed here.

| File | Responsibilities |
|---|---|
| [rtl/top.sv](rtl/top.sv) | Physical Arty integration: board/PHY input clock buffers, MMCM 100-to-25 MHz clock generation, ODDR reference-clock output, synchronized reset release, 20 ms PHY startup delay, button/switch inputs and LEDs. Instantiates the accelerator. |
| [rtl/accelerator.sv](rtl/accelerator.sv) | Wires together RX, parser, ingress FIFO, book engine, egress FIFO and TX. Synchronizes a latched overflow fault and exposes book and activity status. |
| [rtl/mii_rx.sv](rtl/mii_rx.sv) | Registers PHY inputs, recognizes preamble/SFD, assembles 4-bit MII nibbles into 8-bit Ethernet octets, and signals valid bytes, end of frame and bad-frame conditions. |
| [rtl/packet_rx.sv](rtl/packet_rx.sv) | Streaming Ethernet/IPv4/UDP validator: header fields, protocol, length, addressing, checksums and CRC. Builds the 256-bit tagged internal command only after whole-frame validation. |
| [rtl/md_payload_decoder.sv](rtl/md_payload_decoder.sv) | Checks the fixed-width 24-byte message envelope, magic, supported version, type and reserved/venue fields. |
| [rtl/crc32.svh](rtl/crc32.svh) | Shared SystemVerilog reflected Ethernet CRC-32 byte-update function used in receive checking and transmit FCS generation. |
| [rtl/async_fifo.sv](rtl/async_fifo.sv) | Parameterized dual-clock FIFO. Maintains Gray pointers, synchronizes crossing state, calculates full/empty, and transfers data with distinct read/write clocks. |
| [rtl/book_engine.sv](rtl/book_engine.sv) | Core multi-cycle datapath and transaction controller. Implements BRAM-backed tagged order storage, aggregate price levels, priority encoders, sequence/gap rules, book freshness, cross-venue spread selection, risk limits and reply construction. |
| [rtl/packet_tx.sv](rtl/packet_tx.sv) | Builds and transmits the UDP reply, calculates IPv4/UDP checksums and Ethernet FCS, emits preamble/SFD and preserves the minimum interframe gap. |
| [rtl/pulse_led.sv](rtl/pulse_led.sv) | Converts a brief hardware event into a human-visible retriggerable LED pulse for board-level debugging. |

## 2. C++20 exchange simulator

The software exchange is a separate host-side matching and feed-generation engine. It uses two simulated venues, each containing limit orders for four symbols. It is not implemented in FPGA logic.

### Matching and publication

```mermaid
---
config:
  theme: base
  themeVariables:
    background: '#FFFFFF'
    primaryColor: '#FFFFFF'
    primaryTextColor: '#000000'
    primaryBorderColor: '#000000'
    secondaryColor: '#FFFFFF'
    secondaryTextColor: '#000000'
    secondaryBorderColor: '#000000'
    tertiaryColor: '#FFFFFF'
    tertiaryTextColor: '#000000'
    tertiaryBorderColor: '#000000'
    mainBkg: '#FFFFFF'
    nodeBorder: '#000000'
    nodeTextColor: '#000000'
    lineColor: '#000000'
    textColor: '#000000'
    clusterBkg: '#FFFFFF'
    clusterBorder: '#000000'
    edgeLabelBackground: '#FFFFFF'
---
flowchart TD
    subgraph PIPELINE["Matching and publication"]
        direction TD
        A["ADD / MODIFY / CANCEL / ROUTE"] --> B["Fixed-size order pool"]
        B --> C["Best opposing price"]
        C --> D["FIFO priority at equal price"]
        D --> E["Partial fill or resting residual"]
        E --> F["Encode 24-byte market-data record"]
        F --> G["SPSC ring · producer to publisher"]
        G --> H["Binary event log"]
        G --> I["UDP board / localhost"]
    end
    class A,B,C,D,E,F,G,H,I mono;
    style PIPELINE fill:#FFFFFF,stroke:#000000,color:#000000;
    classDef mono fill:#FFFFFF,stroke:#000000,stroke-width:1.5px,color:#000000;
    linkStyle default stroke:#000000,stroke-width:1.5px,color:#000000;
```

The exchange scans the 512 slots for a venue/symbol partition when selecting the best opposing order, preferring price and then oldest priority at equal price. Marketable limit orders consume available opposite liquidity; residual quantity rests. Cancels and amendments publish absolute remaining state. Repricing or increasing quantity resets time priority. Immediate-or-cancel routing chooses available liquidity across both venues, with one tick per share charged on venue B and a routing-size limit of 10,000 shares.

A fixed-capacity array eliminates dynamic per-order allocation. A 32-entry single-producer/single-consumer ring decouples matching from publication, with cache-line-aligned atomic indices and release/acquire synchronization. The publisher is a C++20 `std::jthread`. A full ring applies backpressure. Network modes send one update at a time and validate the correlated FPGA or localhost response. This is separate from the matching-only benchmark.

### C++ source file guide

| File | Responsibilities |
|---|---|
| [cpp/exchange.hpp](cpp/exchange.hpp) | Main exchange implementation. Defines the 24-byte network-order codec, fixed-capacity SPSC ring, preallocated order structures, per-venue sequence counters, matching, cancel/amend, fill accounting and cross-venue immediate-or-cancel routing. |
| [cpp/exchange.cpp](cpp/exchange.cpp) | Executable entry point and command-line modes. Defines the built-in scenario, deterministic self-test, 20,000-scenario latency benchmark, publisher thread, binary log writer, board/loopback integration and error handling. |
| [cpp/link.hpp](cpp/link.hpp) | Cross-platform UDP interface. Uses Winsock on Windows and POSIX sockets on Unix, manages socket lifetime with RAII, broadcasts to the lab subnet or uses localhost, and correlates returned reply identity/status to the request. |
| [cpp/orders.hpp](cpp/orders.hpp) | Strict unsigned-decimal order-file parser. Validates field counts, dispatches ADD/MODIFY/CANCEL/ROUTE commands, and reports input line and error on malformed operations. |
| [cpp/CMakeLists.txt](cpp/CMakeLists.txt) | Optional portable build definition. Enables C++20, links threading and Winsock as applicable, sets warning flags and registers the deterministic self-test with CTest. |
| [examples/orders.txt](examples/orders.txt) | Editable text workload with limit adds, amendments, cancels and routed liquidity. Its physical-board run produced a 13-message event log and four simulated fills. |

For the full input grammar and examples of build, loopback and board operation, see [EXCHANGE.md](docs/EXCHANGE.md).

### Executable modes

| Mode | Function |
|---|---|
| `--self-test` | Verifies the fixed scenario, price-time matching, routed fills and deterministic encoded output |
| `--bench` | Measures complete-scenario matching throughput and latency without UDP or file I/O |
| `--offline new_log.bin` | Runs the exchange and records its feed without using the network |
| `--loopback new_log.bin` | Sends the encoded feed through real localhost UDP to a local Python peer |
| `--board new_log.bin examples/orders.txt` | Sends the feed over Ethernet to the physical FPGA and records its updates |

## 3. Python software and verification

Python provides the independent correctness oracle, network test driver and replay tooling rather than implementing the physical datapath. The scripts use a separate dictionary/aggregate model of book state instead of calling the RTL or C++ exchange internals.

The replay checker decodes consecutive 24-byte records from a binary log, runs each command through the reference model, sends it to the physical board when requested, compares the complete returned reply with the predicted reply, and records host RTT using a monotonic performance counter. A mismatched or rejected update fails the run. Offline processing of a saved log does not require the FPGA.

### Python source file guide

| File | Responsibilities |
|---|---|
| [python/market.py](python/market.py) | Shared host protocol definitions. Defines message/reply dataclasses, byte-exact encode/decode functions, addresses, ports, flags and UDP socket helpers. Matches a received reply to the current message. |
| [python/reference.py](python/reference.py) | Independent FPGA book reference. Models order storage, depth, best quotes, sequence handling, stale books, invalid operations, overflow, paired intent sizing and simulated risk/position restrictions. |
| [python/demo.py](python/demo.py) | Repeatable physical-board or offline demonstration. Sends three deliberately invalid datagrams followed by ten valid scenario messages and validates the predicted responses and paired intents. Supports kill-switch checks. |
| [python/fault_demo.py](python/fault_demo.py) | Controlled sequence/recovery workload exercising normal update, stale duplicate, forward gap and halted-venue behavior. Requires a fresh board session for hardware testing. |
| [python/replay.py](python/replay.py) | Reads binary logs or creates an alternating two-venue generated workload. Replays each update against the model and optional board, saves per-reply CSV measurements, and reports nearest-rank latency percentiles. |
| [python/paper_peer.py](python/paper_peer.py) | Localhost UDP server backed by the Python reference book, enabling a real host-side network integration test without attaching the physical FPGA. |
| [python/send_market_data.py](python/send_market_data.py) | Small sender for original version-1 binary messages, with target-port selection for manual network debugging. It transmits messages without checking their replies. |
| [python/send_test.py](python/send_test.py) | Plain-text negative-test sender used to distinguish raw network activity from valid market-data acceptance. |

## 4. Vivado implementation and constraints

The FPGA uses the Vivado 2025.2 Artix-7 flow. Native Tcl scripts recreate the GUI project or run a non-project physical implementation, retaining reproducibility without Windows command-launcher scripts.

```mermaid
---
config:
  theme: base
  themeVariables:
    background: '#FFFFFF'
    primaryColor: '#FFFFFF'
    primaryTextColor: '#000000'
    primaryBorderColor: '#000000'
    secondaryColor: '#FFFFFF'
    secondaryTextColor: '#000000'
    secondaryBorderColor: '#000000'
    tertiaryColor: '#FFFFFF'
    tertiaryTextColor: '#000000'
    tertiaryBorderColor: '#000000'
    mainBkg: '#FFFFFF'
    nodeBorder: '#000000'
    nodeTextColor: '#000000'
    lineColor: '#000000'
    textColor: '#000000'
    clusterBkg: '#FFFFFF'
    clusterBorder: '#000000'
    edgeLabelBackground: '#FFFFFF'
---
flowchart LR
    subgraph BUILD["Vivado implementation flow"]
        direction LR
        RTL["SystemVerilog + XDC"] --> S["Synthesis"]
        S --> O["Optimization"]
        O --> P["Placement"]
        P --> R["Routing / physical optimization"]
        R --> T["Timing + skew + DRC review"]
        T --> B["Bitstream"]
        B --> H["USB JTAG / Hardware Manager"]
        H --> D["Physical-board UDP test"]
    end
    class RTL,S,O,P,R,T,B,H,D mono;
    style BUILD fill:#FFFFFF,stroke:#000000,color:#000000;
    classDef mono fill:#FFFFFF,stroke:#000000,stroke-width:1.5px,color:#000000;
    linkStyle default stroke:#000000,stroke-width:1.5px,color:#000000;
```

| File | Responsibilities |
|---|---|
| [constraints/arty_a7.xdc](constraints/arty_a7.xdc) | Arty A7-100T pin mapping and electrical standards for system clock, MII PHY data/control/clock, switches, reset and LEDs. Defines system and PHY clocks, external PHY timing budgets and bounded inter-domain crossing paths. |
| [constraints/fifo_skew.xdc](constraints/fifo_skew.xdc) | Additional implementation-only bus-skew constraints for Gray-pointer paths into the first receiving synchronizer stages. |
| [vivado/project.tcl](vivado/project.tcl) | Creates or opens the independent Vivado GUI project, adds RTL/XDC and simulation sources, sets the top modules and compile/include settings. |
| [vivado/build.tcl](vivado/build.tcl) | Runs synthesis, checks block-RAM inference and expected FIFO registers, applies skew constraints, optimizes, places, routes, performs physical timing recovery, emits reports and checkpoints, and rejects negative setup/hold or violated skew before bitstream generation. |
| [vivado/program.tcl](vivado/program.tcl) | Opens Hardware Manager via Tcl, locates one matching XC7A100T device and programs the successful bitstream through JTAG into volatile FPGA configuration memory. |

The supplied XDC targets the stated Arty revision D/E pinout and DP83848 100 Mbps MII timing assumptions. Inspect the actual board revision and review all timing/CDC/methodology reports when changing hardware or clock constraints. The independent domain clocks are constrained by bounded datapath delay and Gray-pointer skew, rather than indiscriminately excluding all crossings from timing analysis.

## 5. Simulation, tests and fixtures

The verification suite works at different abstraction levels. The MII bench compares complete transmit frames against independently constructed packets. The book regression compares all 256 response bits under backpressure. The independent software matching reference exercises the C++ feed, and the physical Python replay validates actual board responses. These tests answer different questions and should not be treated as interchangeable.

### Simulation sources and fixture files

| File | Responsibilities |
|---|---|
| [sim/tb_market.sv](sim/tb_market.sv) | Self-checking whole-pipeline testbench. Drives independent clocks and MII nibble traffic, waits for RAM initialization, verifies transmitted preamble/frame bytes/checksums/interframe gap, and fails on missing, wrong or unexpected responses. |
| [sim/case_count.svh](sim/case_count.svh) | Generated constant defining the number of cases consumed by the MII testbench. |
| [sim/frames.mem](sim/frames.mem) | Generated stimulus and expected-transmit frame data for the portable testbench, covering valid traffic, malformed packets, sequence/risk cases and backpressure-related traffic. |
| [sim/exchange_feed.hex](sim/exchange_feed.hex) | Known binary market-data feed represented in hexadecimal, allowing the RTL and software integration checks to use the same deterministic exchange scenario. |

### Test source file guide

| File | Responsibilities |
|---|---|
| [tests/test_host.py](tests/test_host.py) | Eight standard-library unit tests for legacy encoding, protocol round trips, spread/kill/stale/position/sequence logic, reply frames and fixture consistency. |
| [tests/vectors.py](tests/vectors.py) | Independent Ethernet/IPv4/UDP frame and checksum generator. Builds deterministic valid and malformed frame cases, expected replies and portable MII simulation fixtures. |
| [tests/book_vectors.py](tests/book_vectors.py) | Builds command-level golden vectors including failure recovery, risk and rearm cases, complete 4,096-slot fill and 100,000 reproducible random operations. |
| [tests/book_diff.cpp](tests/book_diff.cpp) | C++ Verilator cycle driver for `book_engine`. Applies vector requests, stalls output to check backpressure, compares all tagged response fields and records cycle counts. |
| [tests/coco_async_fifo.py](tests/coco_async_fifo.py) | cocotb asynchronous FIFO test with independently clocked writer/reader, random data, full/empty stalls and wraparound checks. |
| [tests/coco_book_engine.py](tests/coco_book_engine.py) | cocotb engine tests for stale/missing books, duplicate/gap behavior, paired buy directions and the 10,000-share session budget. |
| [tests/test_rtl.py](tests/test_rtl.py) | pytest bridge that builds and invokes the cocotb FIFO and book-engine targets using Verilator. |
| [tests/cpp_integration.py](tests/cpp_integration.py) | Exercises the compiled C++ application's deterministic feed, binary logging, real localhost UDP exchange and consistency with the simulation fixture. |
| [tests/cpp_match.py](tests/cpp_match.py) | Independent seeded Python price-time-priority reference for 10,000 C++ input actions; compares the complete ordered feed, simulated fill count and share quantity. |
| [tests/regress.py](tests/regress.py) | Reproducible portable regression driver: regenerates MII fixtures, runs Verilator frame simulation, generates golden book vectors and builds/runs the command-level C++ differential driver. |
| [tests/structure.ys](tests/structure.ys) | Optional Yosys Artix-7 structural synthesis script; checks memory inference and connectivity. Its result is structural evidence, not physical Vivado timing closure. |

[VERIFICATION.md](docs/VERIFICATION.md) provides the extended test commands, expected counts, latency accounting and design reference links.

## Run the project

### Prerequisites

- Digilent Arty A7-100T, USB data/programming cable and an ordinary Ethernet cable for physical tests.
- Windows desktop with a dedicated Ethernet adapter (Wi-Fi can be used independently for internet).
- Vivado 2025.2 with Artix-7 and cable support.
- Python 3.10 or newer for host tools, and an MSVC or other C++20 toolchain for rebuilding the simulator.
- Optional: CMake, Verilator, cocotb, pytest and Yosys for the extended developer suite.

Clone or extract the repository into a short local path, for example `C:\fpga\ArtyMarket_v3`, and open the folder containing this README.

### A. Offline Python check

```powershell
py .\tests\test_host.py
py .\python\demo.py --offline
```

The offline demo does not require the FPGA. Eight host tests and the independent reference-scenario checks are expected to pass.

### B. Open and implement the Vivado project

Open Vivado; close any existing project. In the Vivado Tcl Console, adjust this path for your machine:

```tcl
source {C:/fpga/ArtyMarket_v3/vivado/project.tcl}
```

The Tcl script creates or opens the Vivado GUI project. Choose **Run Simulation → Run Behavioral Simulation**, then enter `run -all` in the simulation console. Expect the 190-frame scoreboard shown above.

For the validated non-project implementation flow, close the simulation/project and use:

```tcl
source {C:/fpga/ArtyMarket_v3/vivado/build.tcl}
```

Check the newly generated timing, routing, skew, CDC and DRC reports. Use only the bitstream produced by the successful current build. The GUI and native Tcl flows do not require a separate batch launcher.

### C. Program the board and configure Ethernet

1. Attach the Arty USB programming port and connect the dedicated Ethernet adapter directly to the PHY with a normal Ethernet cable.
2. In Vivado Hardware Manager choose **Open Target → Auto Connect → Program Device**, and select the bitstream generated by the successful implementation.
3. Configure the dedicated adapter for IPv4 address **192.168.50.1**, subnet mask **255.255.255.0**, with no gateway/DNS on that adapter. Leave link negotiation on Auto and ensure 100 Mbps full duplex. The board address is 192.168.50.2.
4. Set SW0 low; press and release BTN0 to clear the FPGA state. Wait for LD4 and the Ethernet link to return.
5. Run the physical Python demo.

```powershell
py .\python\demo.py
```

Expected board indicators:

| Indicator | Meaning |
|---|---|
| LD4 | PHY reset released and order-book memory initialization complete |
| LD5 | Incoming wire activity, including unrelated Ethernet traffic |
| LD6 | Receive preamble/SFD detected |
| LD7 | Complete frame and market-message envelope validated; read reply for command-level status |
| RGB0 green | New risk-gated paired simulated intent |
| RGB0 red | SW0 kill interlock or feed fault |
| SW0 / BTN0 | Inhibit new intents / reset state and restart the PHY |

### D. Compile and test the C++ simulator

Open an **x64 Native Tools Command Prompt** for Visual Studio Build Tools in the repository directory. On the tested machine MSVC was initialized with its local `vcvars64.bat` script. The following commands generate the executable locally and then run it; the executable is not a checked-in file:

```cmd
cl /nologo /std:c++20 /O2 /EHsc /Fe:exchange.exe cpp\exchange.cpp ws2_32.lib
exchange.exe --self-test
py tests\cpp_integration.py "%CD%\exchange.exe"
py tests\cpp_match.py "%CD%\exchange.exe"
exchange.exe --bench
```

Set VS Code's C++ standard to C++20 and its IntelliSense mode to `windows-msvc-x64` if using the editor. Adapt the configured compiler path to your own installation. CMake is optional; see the portable instructions in [EXCHANGE.md](docs/EXCHANGE.md).

### E. Run the integrated demonstration

For each hardware feed, stop all other senders, set SW0 low, press/release BTN0, and wait for the Ethernet link to return. Each new demonstration begins with sequence 1. Resetting clears book state, sequence trackers, queues and simulated reservations.

Run the C++ feed on the physical board from the repository directory:

```cmd
exchange.exe --board board_new.bin examples\orders.txt
```

Use a fresh log filename; the executable intentionally refuses to overwrite a previous log. Reset the FPGA once more before replaying the same recorded feed with Python:

```cmd
py python\replay.py --log board_new.bin --board --csv replay_new.csv
```

The expected scenario produces 13 matching FPGA responses and one paired 90-share intent. The new CSV records host RTT per reply. The original measured run is summarized in the results section; new runs regenerate the binary feed and CSV.

### F. Additional tests

These are reproducible tests available for further physical characterization. Use a fresh board session for each independent hardware workload.

| Command | Expected behavior |
|---|---|
| `py python\demo.py --kill` with SW0 high | Ten matching replies, zero paired intents |
| `py python\fault_demo.py` with SW0 low | OK, STALE_SEQ, GAP and HALTED |
| `py python\send_test.py` | Plain-text datagrams rejected by the message validator |
| `py python\send_market_data.py --port 5006` | Wrong destination UDP port rejected |
| `py python\replay.py --generated 1000 --board --csv rtt1000.csv` | 1,000 reference-checked board updates and a larger RTT sample |

## Repository artifacts and configuration

This repository contains reproducible source code, constraints, simulation fixtures, testing tools and documentation. Compiled executables, IDE settings, caches, bitstreams, checkpoints and machine-specific generated reports are excluded. Vivado and MSVC regenerate them when the project is built.

| Path | Content |
|---|---|
| [requirements-dev.txt](requirements-dev.txt) | pytest and cocotb dependency ranges for optional verification tooling |
| [.gitignore](.gitignore) | Excludes local build output, compiled objects, logs, caches and generated editor settings |
| [docs/PROTOCOL.md](docs/PROTOCOL.md) | Wire-format specification, hardware limits, state/recovery behavior and risk policy |
| [docs/EXCHANGE.md](docs/EXCHANGE.md) | C++ simulator interface, order grammar, build and replay instructions |
| [docs/VERIFICATION.md](docs/VERIFICATION.md) | Verification methodology, test results, timing and measurement definitions |

The checked-in simulation fixtures are inputs and expected outputs needed to reproduce the deterministic tests. They are retained independently of local Vivado simulation output.

## Engineering tradeoffs and limitations

- The board supports fixed-size untagged Ethernet/IPv4/UDP frames on 100 Mbps full-duplex MII. It is not a general-purpose network stack: ARP, ICMP, IPv6, VLANs, IP options, fragmentation/reassembly and automatic retransmission are outside scope.
- IDs are direct-mapped into 512 slots per venue/symbol. Colliding live IDs are rejected rather than dynamically allocated. The core serializes order updates to preserve consistency.
- The FPGA produces and reserves simulated paired intent exposure; it does not implement live order routing, exchange connectivity or real fill acknowledgements.
- The C++ best-order lookup is a bounded scan, not a constant-time or unbounded production exchange data structure. The measured full-scenario workload is specific to this implementation and example.
- Board tests use stop-and-wait UDP. The 13 measured RTT samples establish a working physical integration, not sustained Ethernet line-rate processing or hardware-tail guarantees. Further board stress, ILA core timestamp measurement and repeated benchmark runs on a documented CPU would strengthen performance characterization.
- A missing or rejected response should not be assumed safe to retry after a lost packet. Stop the feed, reset the book and replay from the start of both venue sequences when the session state cannot be established.

### Troubleshooting

| Symptom | Check |
|---|---|
| LD4 stays off | Confirm power, successful bitstream, BTN0 released, and the correct Arty device. |
| No Ethernet link | Check PHY and PC link LEDs, Auto negotiation and 100 Mbps full duplex. Ping is not a supported connectivity test. |
| Bind failure / WinError 10049 | Check that the dedicated PC adapter actually owns 192.168.50.1/24. Avoid another adapter or VPN using the same subnet. |
| LD5/LD6 but not LD7 | Check packet format, source address, UDP port 5005 and complete checksums. |
| LD7 but no valid reply | Review TX clock and timing constraints, host adapter, and narrowly scoped local firewall settings; keep the firewall enabled. Filter Wireshark on UDP port 5005 if diagnosing packets. |
| Unexpected sequence or halt | Stop other senders, lower SW0, reset with BTN0, wait for link and restart a fresh single-sender session. |
| IntelliSense reports missing std::jthread | Select C++20 and the MSVC x64 compiler; the tested command-line build uses /std:c++20. |
| Vivado GUI paths no longer resolve | Use a short local repository path, and regenerate the GUI project from the native Tcl and source files if required. |

See the linked protocol, exchange and verification documents for detailed implementation and test references.
