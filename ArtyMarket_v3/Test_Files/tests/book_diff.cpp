#include "Vbook_engine.h"
#include <verilated.h>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <string>
#include <array>
#include <stdexcept>

// Direct cycle driver
static Vbook_engine dut;
static void edge() {
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
}
static void reset() {
    dut.rst_n = 0;
    dut.request_valid = 0;
    dut.reply_ready = 1;
    edge();
    edge();
    dut.rst_n = 1;
    for (int n = 0; n < 4100 && !dut.initialized; ++n)
        edge();
    if (!dut.initialized)
        throw std::runtime_error("startup scrub failed");
}

// Hexadecimal vector access
static unsigned part(const std::string &s, int i) {
    return static_cast<unsigned>(std::stoul(s.substr(56 - 8 * i, 8), nullptr, 16));
}

// Compare all tag and payload fields under output backpressure
int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc != 2)
        return 2;
    std::ifstream file(argv[1]);
    int ctrl = 0;
    std::string input, expected;
    std::array<int, 64> histogram{};
    int count = 0;
    while (file >> ctrl >> input >> expected) {
        if (ctrl & 4)
            reset();
        dut.kill = ctrl & 1;
        dut.overflow = (ctrl >> 1) & 1;
        for (int i = 0; i < 8; ++i)
            dut.request[i] = part(input, i);
        dut.request_valid = 1;
        dut.reply_ready = 1;
        dut.eval();
        if (!dut.take)
            throw std::runtime_error("unavailable order engine");
        edge();
        dut.request_valid = 0;
        dut.reply_ready = 0;
        int elapsed = 1;
        while (!dut.reply_valid && elapsed < 64) {
            edge();
            ++elapsed;
        }
        if (elapsed >= 64)
            throw std::runtime_error("missing reply");
        ++histogram[elapsed];
        for (int wait = 0; wait <= count % 5; ++wait) {
            for (int i = 7; i >= 0; --i) {
                if (!dut.reply_valid || dut.response[i] != part(expected, i)) {
                    std::cerr << "Mismatch in case " << count << " request " << input
                              << " expected " << expected << " observed ";
                    for (int k = 7; k >= 0; --k)
                        std::fprintf(stderr, "%08x", dut.response[k]);
                    std::fprintf(stderr, "\n");
                    return 1;
                }
            }
            edge();
        }
        dut.reply_ready = 1;
        edge();
        ++count;
    }
    if (!count || !file.eof())
        return 2;
    std::cout << "PASS  " << count << " book transactions matched all 256 bits\n";
    for (int n = 0; n < 64; ++n)
        if (histogram[n])
            std::cout << n << " inclusive core cycles  " << histogram[n] << " cases\n";
    dut.final();
    return 0;
}
