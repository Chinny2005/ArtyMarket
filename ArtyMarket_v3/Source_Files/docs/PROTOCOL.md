# Hardware and wire protocol

## Receive contract

The link is direct, untagged 100 Mbps full-duplex MII. RX and TX use separate 25 MHz PHY clocks. The host sends one binary update per datagram. All multibyte market data fields use network byte order. Only the Ethernet FCS uses the reflected Ethernet CRC byte order.

| Field | Value or check |
|---|---|
| Destination MAC | Broadcast or 02:00:00:00:00:02 |
| Source MAC | A nonzero individual MAC |
| EtherType | IPv4, 0x0800 |
| IPv4 | Source 192.168.50.1, destination 192.168.50.255 or 192.168.50.2, IHL 5, 52 bytes, TTL nonzero, protocol 17, no fragmentation |
| UDP | Nonzero source port, destination 5005, length 32 including 24 bytes of payload |
| Integrity | IPv4 header checksum, UDP checksum when supplied, Ethernet CRC, exact length, complete nibbles, no PHY error |

The MII receiver takes the low nibble of each byte first and accepts a shortened preamble with at least five successive 0x5 nibbles before the delimiter's 0xD. From destination MAC to the end of the FCS there must be exactly 70 bytes. A zero UDP checksum is permitted for IPv4. The receiver validates the final FCS before writing a command into the FIFO. Invalid headers, checksums or message envelopes drop silently and do not consume a sequence number.

There is no ARP, IPv6, IP options, VLAN handling, fragment reassembly, half-duplex collision handling or automatic retransmission. The FPGA uses the source MAC and UDP port of the incoming frame to send its unicast reply from 192.168.50.2 port 5005 to 192.168.50.1. It computes a nonzero UDP checksum and emits an FCS. The TX block leaves at least 24 idle MII clocks between frames.

## Request

Python uses `struct.Struct("!2sBBBBHIIII")`. Each integer is unsigned.

| Byte offset | Length | Meaning |
|---|---:|---|
| 0 | 2 | ASCII MD |
| 2 | 1 | Version 1 or 2 |
| 3 | 1 | 1 ADD, 2 MODIFY, 3 CANCEL |
| 4 | 1 | 0 bid, 1 ask |
| 5 | 1 | Version 1 requires zero. Version 2 selects 0 for venue A or 1 for B. |
| 6 | 2 | Symbol 42, 43, 44 or 45 |
| 8 | 4 | Sequence number, independent for each venue across all symbols |
| 12 | 4 | Nonzero order ID |
| 16 | 4 | Absolute price in ticks, 101120 through 101375 |
| 20 | 4 | Absolute remaining quantity, 1 through 1,000,000 |

Example first version 1 request for a bid of 100 shares at 101250 on symbol 42, ID 12345, sequence 1

```text
4d4401010000002a000000010000303900018b8200000064
```

MODIFY replaces the remaining quantity and price. It preserves side. CANCEL looks up the stored order using venue, symbol and ID. A cancel can supply zero for price and quantity. Its side must still be encoded as 0 or 1.

## Reply

Python uses `struct.Struct("!2sBBBBHIIIHBB")`. A normal response contains the local top of book after processing the request. The peer metadata occupies the other eight bytes of the internal 256-bit entry and is absent from the UDP payload.

| Byte offset | Length | Meaning |
|---|---:|---|
| 0 | 2 | ASCII MR |
| 2 | 1 | Reply version 1 |
| 3 | 1 | Status code |
| 4 | 1 | Venue |
| 5 | 1 | Flag bits |
| 6 | 2 | Symbol |
| 8 | 4 | Echoed request sequence |
| 12 | 4 | Updated venue best bid in ticks, zero for empty |
| 16 | 4 | Updated venue best ask in ticks, zero for empty |
| 20 | 2 | Paired quantity per leg, zero if no intent |
| 22 | 1 | Buy price minus 101120, valid when bit 0 is set |
| 23 | 1 | Sell price minus 101120, valid when bit 0 is set |

| Code | Name | Meaning |
|---:|---|---|
| 0 | OK | Update committed |
| 1 | STALE_SEQ | Duplicate or older sequence, ignored |
| 2 | GAP | A future sequence arrived ahead of the next expected one |
| 3 | HALTED | This venue is frozen |
| 4 | COLLISION | A different live ID occupies this slot |
| 5 | DUPLICATE | ADD targeted a live ID |
| 6 | MISSING | MODIFY or CANCEL targeted an empty slot |
| 7 | INVALID | Invalid symbol, order ID, price, quantity or side change |
| 8 | OVERRUN | A full ingress FIFO caused data loss |

| Flag | Meaning when set |
|---:|---|
| 0x01 | Paired simulated intent issued |
| 0x02 | Buy B and sell A. If bit 0 is set and this bit is clear, buy A and sell B. |
| 0x04 | A qualifying spread exists but issuance was blocked |
| 0x08 | A venue book for this symbol is stale or missing |
| 0x10 | SW0 inhibits new intents |
| 0x20 | A venue is frozen or ingress overflow occurred |
| 0x40 | A spread of at least three gross ticks exists |
| 0x80 | Ingress overflow latched |

For example, flags 0x41 mean a qualifying spread and a new buy-A/sell-B intent. Flags 0x44 mean that a qualifying spread exists but no new intent was issued.

## Order book and failure recovery

The core clears RAM over 4,096 system clocks after reset. Each symbol and venue pair has 512 direct-mapped slots. The lowest nine order ID bits select the slot. Each 74-bit record stores a valid bit, the full ID, side, eight-bit price offset and remaining quantity. ID 1 and ID 513 collide within the same venue and symbol. Across eight partitions there are 4,096 physical slots. This capacity requires noncolliding live IDs.

The second RAM has 4,096 aggregate quantity entries covering four symbols, two venues, two sides and 256 prices. A two-level occupancy bitmap picks the highest bid and lowest ask. MODIFY removes the old quantity before inserting the new quantity. The engine serializes transactions so one command sees the result of the preceding command.

Sequence numbers start at 1 per venue. The receiver computes the unsigned 32-bit difference from the expected value. Zero matches, differences 1 through 2³¹−1 indicate gaps and the upper half of the range counts as old. Successful updates advance modulo 2³². A stale sequence has no effect. A gap or invalid book operation freezes its venue. The other venue can still update, but either freeze blocks all new intents.

Both queues are 16 entries of 256 bits with Gray pointers and two receiving synchronizer stages. A blocked transmitter eventually stalls the book. If the input queue fills, a lost command cannot be acknowledged. Overflow latches, stops subsequent admissions to the book once synchronized, and inhibits new intents. A command already in flight may finish. A missing UDP response alone cannot tell the sender whether an update committed. Stop sending, reset with BTN0, wait for link and replay both feeds from sequence 1 to rebuild state.

## Spread and risk policy

- Compare the other venue's best bid against the buy venue's best ask in both directions. Choose the larger edge. Equal edges favor buying A.
- Require at least three gross ticks. A symbol and venue expire after 500,000,000 system cycles, nominally five seconds. Any successful update for that book refreshes its timer.
- The proposed quantity is the smaller displayed size capped at 100 shares. Block a pair if it would push either venue's simulated net position on that symbol outside ±200 or push the total reserved pair quantity above 10,000 for the session.
- Reserve simulated exposure on issuance. Each pair counts once toward the session budget. The opposite venue has the opposite net position. The hardware never submits an order or assumes an external fill callback.
- Emit once per continuous opportunity on each symbol. Re-arm after a successful update on that symbol removes the qualifying spread. A kill, stale book, halted feed, failed limit or rejected operation suppresses new intents. SW0 does not cancel earlier reservations.

The FPGA observes the published resting book. Local order matching and routing occur in the PC simulator. Its one-tick fee model applies only to routed sweeps. The FPGA compares raw quotes.

## Changing the configuration

Use the shipped addresses and price grid for the first build. The RX filter, TX header and checksum seed, Python settings and C++ link must agree. If you change IPv4 addresses or port numbers, regenerate the TX IPv4 checksum and UDP pseudo-header seed and update the independent frame generator and tests. The price base must remain a multiple of 256 for the current low-byte indexing scheme.
