import binascii
import struct
import sys
from pathlib import Path
from dataclasses import replace
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT / "python"), str(ROOT / "tests")]
from market import Message, Reply
from demo import scenario
from reference import Book
from vectors import cases, checksum


# Offline host and protocol checks
class TestHost(unittest.TestCase):
    def test_v1(self):
        raw = scenario()[0].encode(1)
        self.assertEqual(raw.hex(), "4d4401010000002a000000010000303900018b8200000064")
        self.assertEqual(Message.decode(raw), scenario()[0])

    def test_roundtrip_and_signals(self):
        model = Book()
        replies = [model.process(Message.decode(m.encode())) for m in scenario()]
        self.assertEqual([r.clip for r in replies if r.flags & 1], [80, 45])
        self.assertEqual(model.positions[42], 35)
        for r in replies:
            self.assertEqual(r, Reply.decode(r.encode()))
        self.assertFalse(model.slots)

    def test_kill(self):
        self.assertTrue(all(not r.clip for r in exercise(kill=True)))

    def test_stale(self):
        model = Book(stale=9)
        model.process(Message(1, 1, 0, 42, 1, 1, 101200, 100))
        reply = model.process(Message(1, 0, 1, 42, 1, 2, 101220, 50), tick=9)
        self.assertEqual(reply.flags, 0x4C)
        self.assertEqual(reply.clip, 0)

    def test_position_limit(self):
        model = Book()
        model.process(Message(1, 1, 0, 42, 1, 1, 101200, 400))
        clips = []
        for j in range(3):
            r = model.process(Message(1, 0, 1, 42, 2 * j + 1, 2, 101220, 200))
            clips.append(r.clip)
            model.process(Message(3, 0, 1, 42, 2 * j + 2, 2, 0, 0))
        self.assertEqual(clips, [100, 100, 0])

    def test_sequence(self):
        model = Book()
        msg = scenario()[0]
        self.assertEqual(model.process(msg).status, 0)
        self.assertEqual(model.process(msg).status, 1)
        self.assertEqual(model.process(replace(msg, seq=3)).status, 2)
        self.assertEqual(model.process(replace(msg, seq=2)).status, 3)
        self.assertEqual(model.expected[0], 2)

    def test_reply_frames(self):
        for _, _, raw in cases():
            if not raw:
                continue
            self.assertEqual(len(raw), 78)
            self.assertEqual(raw[8:14], bytes.fromhex("0223456789ab"))
            self.assertEqual(raw[20:22], bytes.fromhex("0800"))
            self.assertEqual(checksum(raw[22:42]), 0)
            self.assertEqual(checksum(raw[34:42] + bytes.fromhex("00110020") + raw[42:74]), 0)
            self.assertEqual(struct.pack("<I", binascii.crc32(raw[8:74])), raw[74:])
            Reply.decode(raw[50:74])

    def test_vectors_current(self):
        lines = (ROOT / "sim/frames.mem").read_text().splitlines()
        self.assertEqual(len(lines), len(cases()))
        for s, (control, raw, reply) in zip(lines, cases()):
            self.assertEqual(
                bytes.fromhex(s),
                bytes((control, len(raw))) + raw.ljust(80, b"\0") + reply.ljust(78, b"\0"),
            )


def exercise(kill):
    book = Book()
    return [book.process(m, kill=kill) for m in scenario()]


if __name__ == "__main__":
    unittest.main()
