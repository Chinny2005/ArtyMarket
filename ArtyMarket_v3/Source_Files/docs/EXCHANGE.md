# C++20 exchange simulator

The exchange runs in a separate process from Vivado. It can run entirely on a PC, test a Python UDP peer over localhost or publish directly to the Arty.

## Windows setup

### Direct MSVC build (tested on Windows)

Install Visual Studio Build Tools with Desktop development with C++ and the Windows SDK if a C++ compiler is not already installed. Open the repository's root in VS Code. In its terminal enter `cmd` to switch from PowerShell to Command Prompt. Initialize the x64 MSVC environment using the installed Build Tools' `vcvars64.bat`. On the tested machine the exact path was:

```cmd
call "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools\VC\Auxiliary\Build\vcvars64.bat"
cl /nologo /std:c++20 /O2 /EHsc /Fe:exchange.exe cpp\exchange.cpp ws2_32.lib
exchange.exe --self-test
py tests\cpp_integration.py "%CD%\exchange.exe"
py tests\cpp_match.py "%CD%\exchange.exe"
exchange.exe --bench
```

Adjust the Visual Studio installation path if necessary. The equivalent environment is also available from the x64 Native Tools Command Prompt installed with Build Tools. The C++ extension in VS Code should use C++20 and the x64 MSVC compiler for IntelliSense; editor settings are independent of the compiler command.

The user-confirmed Windows self-test produced 13 market updates, 4 fills and 135 shares. Both the UDP integration and independent randomized matching tests passed. The matching-only benchmark reported 161,561 full scenarios per second, p50 4.5 µs, p99 18.1 µs and p99.9 57.8 µs for 20,000 scenario iterations with `/std:c++20 /O2 /EHsc`. CPU model was not recorded. This is not FPGA throughput or an orders-per-second measurement.

### Optional CMake build

If CMake and a compatible C++20 toolchain are installed, configure and build the supplied `cpp/CMakeLists.txt`:

```cmd
cmake -S cpp -B build/cpp -DCMAKE_BUILD_TYPE=Release
cmake --build build/cpp --config Release
ctest --test-dir build/cpp -C Release --output-on-failure
```

Then pass the resulting executable path to the two Python test scripts listed above. Port 5005 on 127.0.0.1 must be free for the loopback check. The executable may be located under `build/cpp/Release` or `build/cpp` depending on your generator.

With the direct MSVC build, the equivalent offline demonstration is:

```cmd
exchange.exe --offline sample.bin examples\orders.txt
py python\replay.py --log sample.bin
```

Use a new log name for every run. The log contains consecutive 24-byte market updates without a header and records changes to resting orders. Incoming actions that leave no resting quantity need no ADD message.

## Use the hardware

Stop other senders. Set SW0 low, press and release BTN0 and wait for the link. Run one of these commands per fresh session.

```cmd
exchange.exe --board board1.bin examples\orders.txt
```

```cmd
py python\replay.py --log board1.bin --board --csv replay1.csv
```

The C++ publisher checks the reply source, sequence, venue, symbol and status. Python replay checks every reply field against the reference model and measures host round-trip times. Both send one UDP request at a time. The log is written before the reply is received, so a run that exits with an error may contain a partial log. Reset before replay. The model replays consecutive records as one session with no original timing gaps.

## Edit the input

Copy `examples/orders.txt` to a new text file. Each line has an uppercase action followed by whitespace-separated unsigned decimal numbers. Blank lines are allowed.

| Action | Fields in order |
|---|---|
| ADD | venue symbol ID side price quantity |
| MODIFY | venue symbol ID new_price new_quantity |
| CANCEL | venue symbol ID |
| ROUTE | symbol side limit_price quantity |

Venue 0 means A and 1 means B. Side 0 is buy and 1 is sell. Use symbols 42 to 45 and nonzero IDs unique modulo 512 within each venue and symbol. The accepted price range is 101120 to 101375 ticks. Ordinary quantities range from 1 to 1,000,000. A routed order is limited to 10,000 shares. Invalid input stops the run and identifies the line.

A marketable limit order consumes the best opposing price first and uses FIFO priority within a price. Unfilled limit quantity rests. Increasing quantity or changing price resets priority. A marketable amendment first cancels the old record. ROUTE is immediate-or-cancel. It compares prices across venues after charging one tick per share on venue B. Ties favor A. The simulator reports any unfilled routed quantity.

The matching engine uses a preallocated 4,096-slot pool and scans up to 512 orders per venue and symbol for each best-price selection. A 32-entry single-producer/single-consumer ring connects matching to the publisher. The publisher writes the feed and optionally waits for one UDP reply before sending another record. A full ring puts backpressure on the producer.

## Manual loopback

Run `py python\paper_peer.py` in one PowerShell window. In another window run `.\exchange.exe --loopback local1.bin` (or use the path printed by the CMake build). The local Python server exits after the standard 13 updates. For a different order file, specify the number of published updates with `--count`. The scripted integration check starts its own receiver, so close the manual peer before using the automated integration test.

## Portable build

For a Unix shell with a C++20 compiler supporting `std::jthread`, CMake and Python 3.10 or newer

```sh
cmake -S cpp -B build/cpp -DCMAKE_BUILD_TYPE=Release
cmake --build build/cpp
ctest --test-dir build/cpp --output-on-failure
python3 tests/cpp_integration.py build/cpp/exchange
python3 tests/cpp_match.py build/cpp/exchange
build/cpp/exchange --offline sample.bin examples/orders.txt
python3 python/replay.py --log sample.bin
```

The benchmark runs 20,000 instances of the built-in matching scenario. It reports scenarios per second and p50, p99 and p99.9 in nanoseconds per complete scenario. It excludes log I/O, the publication queue, UDP and the FPGA. Include CPU, compiler flags and workload when sharing results.
