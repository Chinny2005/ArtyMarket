#pragma once
#include "exchange.hpp"
#include <charconv>
#include <fstream>
#include <sstream>
#include <string>

namespace market {
// Strict unsigned decimal fields
inline U field(std::istringstream &in) {
    std::string s;
    if (!(in >> s))
        throw std::invalid_argument("Missing number");
    U result{};
    auto end = s.data() + s.size();
    auto parsed = std::from_chars(s.data(), end, result);
    if (parsed.ec != std::errc{} || parsed.ptr != end)
        throw std::invalid_argument("Bad unsigned number");
    return result;
}

// Editable limit orders and immediate-or-cancel sweeps
template <class E> std::uint64_t load_orders(E &exchange, const std::string &path) {
    std::ifstream input(path);
    if (!input)
        throw std::runtime_error("Cannot open " + path);
    std::string line;
    std::size_t number = 0, actions = 0;
    std::uint64_t unfilled = 0;
    while (std::getline(input, line)) {
        ++number;
        std::istringstream row(line);
        std::string op;
        if (!(row >> op))
            continue;
        try {
            auto count = op == "ADD"      ? 6
                         : op == "MODIFY" ? 5
                         : op == "CANCEL" ? 3
                         : op == "ROUTE"  ? 4
                                          : 0;
            if (!count)
                throw std::invalid_argument("Unknown action");
            std::array<U, 6> x{};
            for (int i = 0; i < count; ++i)
                x[i] = field(row);
            std::string tail;
            if (row >> tail)
                throw std::invalid_argument("Extra field");
            if (op == "ADD")
                exchange.add(x[0], x[1], x[2], x[3], x[4], x[5]);
            else if (op == "MODIFY")
                exchange.modify(x[0], x[1], x[2], x[3], x[4]);
            else if (op == "CANCEL")
                exchange.cancel(x[0], x[1], x[2]);
            else
                unfilled += exchange.route(x[0], x[1], x[2], x[3]);
            ++actions;
        } catch (const std::exception &e) {
            throw std::runtime_error(path + " line " + std::to_string(number) + ". " + e.what());
        }
    }
    if (!input.eof() || !actions)
        throw std::runtime_error("Unreadable or empty order stream");
    return unfilled;
}
}
