import struct
import tempfile
import unittest
from pathlib import Path

from bfmeport.big import BigError, read_entry, read_index


def make_big(files):
    index_end = 16 + sum(9 + len(n) for n in files)
    table, body = b"", b""
    for name, data in files.items():
        table += struct.pack(">II", index_end + len(body), len(data)) + name.encode() + b"\0"
        body += data
    return b"BIGF" + struct.pack("<I", index_end + len(body)) + struct.pack(">II", len(files), index_end) + table + body


class Tests(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dir = Path(t.name)

    def test_roundtrip(self):
        p = self.dir / "a.big"
        p.write_bytes(make_big({"Data\\A.ini": b"hello", "b.txt": b"xy"}))
        e = read_index(p)
        self.assertEqual([x.name for x in e], ["data/a.ini", "b.txt"])
        self.assertEqual([read_entry(p, x) for x in e], [b"hello", b"xy"])

    def test_corrupt(self):
        p = self.dir / "a.big"
        good = make_big({"a": b"hello"})
        for bad in (b"", b"nope" + good[4:], good[:-1]):
            p.write_bytes(bad)
            with self.assertRaises(BigError):
                read_index(p)


if __name__ == "__main__":
    unittest.main()
