#pragma once
#include "exchange.hpp"
#include <iostream>
#include <string>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <winsock2.h>
#include <ws2tcpip.h>
#else
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>
#endif

namespace market {
// Portable UDP endpoint with a fixed lab subnet
class Link {
#ifdef _WIN32
    using Handle = SOCKET;
    static constexpr Handle invalid = INVALID_SOCKET;
#else
    using Handle = int;
    static constexpr Handle invalid = -1;
#endif
    Handle fd = invalid;
    sockaddr_in dest{}, peer{};
    static sockaddr_in address(const char *ip, unsigned short port) {
        sockaddr_in a{};
        a.sin_family = AF_INET;
        a.sin_port = htons(port);
        if (inet_pton(AF_INET, ip, &a.sin_addr) != 1)
            throw std::runtime_error("Bad IP");
        return a;
    }
    void close_link() {
#ifdef _WIN32
        if (fd != invalid)
            closesocket(fd);
        WSACleanup();
#else
        if (fd != invalid)
            close(fd);
#endif
        fd = invalid;
    }

  public:
    Link(const Link &) = delete;
    Link &operator=(const Link &) = delete;
    explicit Link(bool loopback) {
#ifdef _WIN32
        WSADATA ws{};
        if (WSAStartup(MAKEWORD(2, 2), &ws) != 0)
            throw std::runtime_error("Winsock startup");
        DWORD timeout = 1500;
#else
        timeval timeout{1, 500000};
#endif
        fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        int yes = 1;
        auto local = address(loopback ? "127.0.0.1" : "192.168.50.1", 0);
        dest = address(loopback ? "127.0.0.1" : "192.168.50.255", 5005);
        peer = address(loopback ? "127.0.0.1" : "192.168.50.2", 5005);
        if (fd == invalid ||
            setsockopt(fd, SOL_SOCKET, SO_BROADCAST, reinterpret_cast<const char *>(&yes),
                       sizeof(yes)) ||
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char *>(&timeout),
                       sizeof(timeout)) ||
            bind(fd, reinterpret_cast<const sockaddr *>(&local), sizeof(local))) {
            close_link();
            throw std::runtime_error("Cannot bind UDP socket. Check the dedicated adapter.");
        }
    }
    ~Link() { close_link(); }

    // One request and correlated simulated response
    Packet submit(const Packet &p) const {
        if (sendto(fd, reinterpret_cast<const char *>(p.data()), 24, 0,
                   reinterpret_cast<const sockaddr *>(&dest), sizeof(dest)) != 24)
            throw std::runtime_error("UDP send failed");
        sockaddr_in from{};
#ifdef _WIN32
        int len = sizeof(from);
#else
        socklen_t len = sizeof(from);
#endif
        std::array<unsigned char, 64> buf{};
        auto n = recvfrom(fd, reinterpret_cast<char *>(buf.data()), 64, 0,
                          reinterpret_cast<sockaddr *>(&from), &len);
        if (n != 24 || from.sin_addr.s_addr != peer.sin_addr.s_addr ||
            from.sin_port != peer.sin_port)
            throw std::runtime_error("Missing or unexpected UDP response");
        Packet r{};
        std::copy_n(buf.begin(), 24, r.begin());
        if (r[0] != 'M' || r[1] != 'R' || r[2] != 1 || r[4] != p[5] ||
            get(r, 6, 2) != get(p, 6, 2) || get(r, 8) != get(p, 8))
            throw std::runtime_error("Response identity mismatch");
        if (r[3])
            throw std::runtime_error("Board status " + std::to_string(r[3]) +
                                     ". Reset both sessions.");
        return r;
    }
};
}
