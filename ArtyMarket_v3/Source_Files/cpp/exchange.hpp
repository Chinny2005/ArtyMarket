#pragma once
#include <array>
#include <algorithm>
#include <atomic>
#include <cstdint>
#include <stdexcept>
#include <thread>
#include <tuple>

namespace market {
using U = std::uint32_t;
using Packet = std::array<unsigned char, 24>;

// Network order codec
inline void put(Packet &p, int offset, U n, int width = 4) {
    for (int i = 0; i < width; ++i)
        p[offset + i] = static_cast<unsigned char>(n >> (8 * (width - i - 1)));
}
inline U get(const Packet &p, int offset, int width = 4) {
    U n = 0;
    for (int i = 0; i < width; ++i)
        n = (n << 8) | p[offset + i];
    return n;
}
inline Packet encode(U venue, U symbol, U action, U side, U sequence, U id, U price, U quantity) {
    Packet p{'M', 'D', 2};
    put(p, 3, action, 1);
    put(p, 4, side, 1);
    put(p, 5, venue, 1);
    put(p, 6, symbol, 2);
    put(p, 8, sequence);
    put(p, 12, id);
    put(p, 16, price);
    put(p, 20, quantity);
    return p;
}

// Single-producer single-consumer publication ring
template <std::size_t N> class Ring {
    static_assert(N >= 2 && (N & (N - 1)) == 0);
    std::array<Packet, N> entries{};
    alignas(64) std::atomic<std::size_t> head{0};
    alignas(64) std::atomic<std::size_t> tail{0};

  public:
    bool push(const Packet &packet) {
        auto n = head.load(std::memory_order_relaxed);
        if (n - tail.load(std::memory_order_acquire) == N)
            return false;
        entries[n & (N - 1)] = packet;
        head.store(n + 1, std::memory_order_release);
        return true;
    }
    bool pop(Packet &packet) {
        auto n = tail.load(std::memory_order_relaxed);
        if (n == head.load(std::memory_order_acquire))
            return false;
        packet = entries[n & (N - 1)];
        tail.store(n + 1, std::memory_order_release);
        return true;
    }
};

// Preallocated order storage
struct Order {
    U id{}, side{}, price{}, qty{};
    std::uint64_t age{};
};
struct Tape {
    std::uint64_t shares = 0, value = 0, trades = 0;
};
template <class Sink> class Exchange {
    std::array<std::array<std::array<Order, 512>, 4>, 2> pool{};
    std::array<U, 2> next{1, 1};
    std::uint64_t clock = 0;
    Sink publish;

    // Input limits and slot lookup
    static void check(U v, U s, U id, U side, U px, U qty) {
        if (v > 1 || s < 42 || s > 45 || !id || side > 1 || px < 101120 || px > 101375 || !qty ||
            qty > 1000000)
            throw std::invalid_argument("Order outside exchange limits");
    }
    Order &slot(U v, U s, U id) {
        if (v > 1 || s < 42 || s > 45 || !id)
            throw std::invalid_argument("Invalid instrument or order");
        return pool[v][s - 42][id % 512];
    }
    void send(U v, U s, U kind, const Order &o) {
        publish(encode(v, s, kind, o.side, next[v]++, o.id, kind == 3 ? 0 : o.price, o.qty));
    }

    // Best opposing price with FIFO time priority
    Order *best(U v, U s, U taker_side, U limit) {
        Order *result = nullptr;
        for (auto &o : pool[v][s - 42]) {
            if (!o.qty || o.side == taker_side)
                continue;
            if (taker_side ? o.price < limit : o.price > limit)
                continue;
            if (!result || (o.price == result->price
                                ? o.age < result->age
                                : (taker_side ? o.price > result->price : o.price < result->price)))
                result = &o;
        }
        return result;
    }
    U fill(U v, U s, Order &passive, U requested) {
        U n = std::min(requested, passive.qty);
        passive.qty -= n;
        tape.shares += n;
        tape.value += std::uint64_t(n) * passive.price;
        ++tape.trades;
        send(v, s, passive.qty ? 2 : 3, passive);
        return n;
    }

  public:
    Tape tape{};
    explicit Exchange(Sink sink) : publish(sink) {}

    // Marketable limit orders with resting residuals
    void add(U v, U s, U id, U side, U px, U qty) {
        check(v, s, id, side, px, qty);
        auto &target = slot(v, s, id);
        if (target.qty)
            throw std::invalid_argument("Duplicate ID or slot collision");
        while (qty) {
            auto *opp = best(v, s, side, px);
            if (!opp)
                break;
            qty -= fill(v, s, *opp, qty);
        }
        if (qty) {
            target = {id, side, px, qty, ++clock};
            send(v, s, 1, target);
        }
    }

    // Cancel or amend a live order
    void cancel(U v, U s, U id) {
        auto &o = slot(v, s, id);
        if (!o.qty || o.id != id)
            throw std::invalid_argument("Missing cancel ID");
        o.qty = 0;
        send(v, s, 3, o);
    }
    void modify(U v, U s, U id, U px, U qty) {
        auto &o = slot(v, s, id);
        if (!o.qty || o.id != id)
            throw std::invalid_argument("Missing modify ID");
        check(v, s, id, o.side, px, qty);
        if (best(v, s, o.side, px)) {
            U side = o.side;
            cancel(v, s, id);
            add(v, s, id, side, px, qty);
            return;
        }
        if (px != o.price || qty > o.qty)
            o.age = ++clock;
        o.price = px;
        o.qty = qty;
        send(v, s, 2, o);
    }

    // Immediate-or-cancel sweep with venue B fee of one tick per share
    U route(U s, U side, U px, U qty) {
        check(0, s, 1, side, px, qty);
        if (qty > 10000)
            throw std::invalid_argument("Router size limit");
        while (qty) {
            auto *a = best(0, s, side, px);
            auto *b = best(1, s, side, side ? px + 1 : px - 1);
            if (!a && !b)
                break;
            bool use_b = !a || (b && (side ? b->price - 1 > a->price : b->price + 1 < a->price));
            qty -= fill(use_b ? 1 : 0, s, use_b ? *b : *a, qty);
        }
        return qty;
    }
};
}
