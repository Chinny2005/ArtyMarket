#include "exchange.hpp"
#include "link.hpp"
#include "orders.hpp"
#include <chrono>
#include <fstream>
#include <iostream>
#include <optional>
#include <string>
#include <vector>

using namespace market;
using Clock = std::chrono::steady_clock;

// Sample scenario with partial fills, crossed venues and routed liquidity
template <class E> void scenario(E &e) {
    e.add(0, 42, 100, 0, 101240, 120);
    e.add(0, 42, 101, 1, 101260, 70);
    e.add(0, 42, 102, 1, 101260, 40);
    e.add(1, 42, 200, 0, 101258, 90);
    e.modify(1, 42, 200, 101266, 90);
    e.add(0, 42, 103, 0, 101260, 80);
    e.cancel(1, 42, 200);
    e.add(1, 42, 201, 1, 101250, 40);
    if (e.route(42, 0, 101270, 55) != 0)
        throw std::runtime_error("Routing residual");
    e.cancel(0, 42, 102);
    e.cancel(0, 42, 100);
}

// Regression for price-time order, routing and binary determinism
void self_test() {
    std::vector<Packet> rows;
    Exchange e([&](const Packet &p) { rows.push_back(p); });
    scenario(e);
    if (rows.size() != 13 || get(rows[5], 12) != 101 || rows[5][3] != 3 ||
        get(rows[6], 12) != 102 || get(rows[6], 20) != 30 || get(rows[9], 12) != 201 ||
        get(rows[10], 20) != 15 || e.tape.trades != 4 || e.tape.shares != 135)
        throw std::runtime_error("Matching regression");
    std::size_t i = 0;
    Exchange replay([&](const Packet &p) {
        if (rows.at(i++) != p)
            throw std::runtime_error("Replay");
    });
    scenario(replay);
    if (i != rows.size())
        throw std::runtime_error("Truncated replay");
    std::cout << "PASS  13 market updates, 4 fills, 135 shares, deterministic replay\n";
}

// Throughput and latency sampling for the matching engine only
void bench() {
    std::uint64_t checksum = 0;
    Exchange e([&](const Packet &p) { checksum += get(p, 8) + get(p, 16) + get(p, 20); });
    constexpr std::size_t n = 20000;
    std::vector<long long> ns(n);
    auto begin = Clock::now();
    for (std::size_t i = 0; i < n; ++i) {
        auto t = Clock::now();
        scenario(e);
        ns[i] = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - t).count();
    }
    double seconds = std::chrono::duration<double>(Clock::now() - begin).count();
    std::sort(ns.begin(), ns.end());
    std::cout << "Scenarios/s " << n / seconds << "  scenario ns p50 " << ns[n / 2] << " p99 "
              << ns[n * 99 / 100] << " p99.9 " << ns[n * 999 / 1000] << "  digest " << checksum
              << "\n";
}

// Threaded publisher with persistent wire-format replay log
int main(int argc, char **argv) try {
    std::string mode = argc > 1 ? argv[1] : "--offline";
    if (mode == "--self-test") {
        self_test();
        return 0;
    }
    if (mode == "--bench") {
        bench();
        return 0;
    }
    if (argc > 4 || (mode != "--offline" && mode != "--board" && mode != "--loopback"))
        throw std::invalid_argument(
            "Usage: exchange [--offline|--board|--loopback|--bench|--self-test] [new_log.bin "
            "[orders.txt]]");
    std::string path =
        argc >= 3 ? argv[2]
                  : "exchange_" + std::to_string(Clock::now().time_since_epoch().count()) + ".bin";
    if (std::ifstream(path, std::ios::binary))
        throw std::runtime_error("Choose a new log filename");
    std::ofstream log(path, std::ios::binary);
    if (!log)
        throw std::runtime_error("Cannot create event log");
    std::optional<Link> link;
    if (mode != "--offline")
        link.emplace(mode == "--loopback");
    Ring<32> ring;
    std::atomic<bool> done{false}, stop{false};
    std::exception_ptr failure;
    std::jthread publisher([&] {
        try {
            Packet p;
            for (;;) {
                bool last = done.load(std::memory_order_acquire);
                if (!ring.pop(p)) {
                    if (last)
                        break;
                    std::this_thread::yield();
                    continue;
                }
                log.write(reinterpret_cast<const char *>(p.data()), 24);
                if (!log)
                    throw std::runtime_error("Log write failed");
                std::cout << char('A' + p[5]) << " #" << get(p, 8) << " kind " << int(p[3])
                          << " id " << get(p, 12);
                if (link) {
                    auto r = link->submit(p);
                    std::cout << " bid " << get(r, 12) << " ask " << get(r, 16);
                    if (r[5] & 1)
                        std::cout << " paired intent " << get(r, 20, 2) << " shares";
                }
                std::cout << '\n';
            }
        } catch (...) {
            failure = std::current_exception();
            stop.store(true);
        }
    });
    Exchange engine([&](const Packet &p) {
        while (!stop.load() && !ring.push(p))
            std::this_thread::yield();
        if (stop.load())
            throw std::runtime_error("Publisher stopped");
    });
    std::uint64_t unfilled = 0;
    try {
        if (argc == 4)
            unfilled = load_orders(engine, argv[3]);
        else
            scenario(engine);
    } catch (...) {
        done.store(true);
        publisher.join();
        if (failure)
            std::rethrow_exception(failure);
        throw;
    }
    done.store(true, std::memory_order_release);
    publisher.join();
    if (failure)
        std::rethrow_exception(failure);
    log.close();
    if (!log)
        throw std::runtime_error("Log flush failed");
    if (unfilled)
        std::cout << "Unfilled routed quantity " << unfilled << "\n";
    std::cout << engine.tape.trades << " fills, " << engine.tape.shares << " shares. Feed saved in "
              << path << "\n";
    return 0;
} catch (const std::exception &e) {
    std::cerr << e.what() << "\n";
    return 1;
}
