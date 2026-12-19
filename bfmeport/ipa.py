"""Write an .ipa that AltStore can open.

AltStore and AltServer read archives with a library from 2005 that knows nothing of ZIP64, so nothing in the file may lie beyond
4 GB. Python's zipfile compresses on one processor; this writer uses them all, as pigz does."""
from __future__ import annotations

import os
import struct
import zlib
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from .errors import BuildError

LIMIT = 0xFFFFFFFF
BLOCK = 4 << 20
DATE = (0, 0x21)          # 1 January 1980: the same files give the same archive
STORED, DEFLATED = 0, 8


class TooLarge(BuildError):
    pass


def squeeze(block: bytes) -> bytes:
    c = zlib.compressobj(6, zlib.DEFLATED, -15)
    return c.compress(block) + c.flush(zlib.Z_FULL_FLUSH)   # ends on a whole byte, so pieces can be joined


class Ipa:
    def __init__(self, path: Path, limit: int = LIMIT):
        self.file, self.limit, self.entries = open(path, "wb"), limit, []
        self.workers = os.cpu_count() or 4
        self.pool = ThreadPoolExecutor(self.workers)

    def __enter__(self):
        return self

    def __exit__(self, kind, *_):
        self.pool.shutdown()
        if kind is None:
            self.finish()
        self.file.close()

    def _check(self) -> None:
        if self.file.tell() > self.limit:
            raise TooLarge("the app is larger than the 4 GB that AltStore can open")

    def add(self, name: str, source, mode: int = 0o644, progress=lambda n: None) -> None:
        """source: an open binary file. progress is told the size of every block read."""
        start, raw = self.file.tell(), name.encode("utf-8")
        self._check()
        self.file.write(b"\0" * 30 + raw)
        crc = size = packed = 0
        waiting: deque = deque()

        def write(piece: bytes) -> None:
            nonlocal packed
            self.file.write(piece)
            packed += len(piece)
            self._check()

        while block := source.read(BLOCK):
            crc, size = zlib.crc32(block, crc), size + len(block)
            waiting.append(self.pool.submit(squeeze, block))
            progress(len(block))
            if len(waiting) > self.workers * 2:
                write(waiting.popleft().result())
        while waiting:
            write(waiting.popleft().result())
        write(b"\x03\x00")                            # the end of the compressed data
        head = struct.pack("<HHHHHIII", 20, 0x800, DEFLATED, *DATE, crc, packed, size)
        end = self.file.tell()
        self.file.seek(start)
        self.file.write(b"PK\x03\x04" + head + struct.pack("<HH", len(raw), 0))
        self.file.seek(end)
        self.entries.append((raw, head, start, (0o100000 | mode) << 16))   # AltStore gives every file the mode found here

    def finish(self) -> None:
        start = self.file.tell()
        for raw, head, offset, attributes in self.entries:
            self.file.write(b"PK\x01\x02" + struct.pack("<H", 0x0314) + head
                            + struct.pack("<HHHHHII", len(raw), 0, 0, 0, 0, attributes, offset) + raw)
        size = self.file.tell() - start
        self._check()
        self.file.write(b"PK\x05\x06" + struct.pack("<HHHHIIH", 0, 0, len(self.entries), len(self.entries), size, start, 0))
