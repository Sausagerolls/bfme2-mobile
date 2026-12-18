"""Reader for SAGE .big archives (BIGF / BIG4). Read-only."""
import struct
from dataclasses import dataclass
from pathlib import Path


class BigError(ValueError):
    pass


@dataclass(frozen=True)
class Entry:
    name: str  # normalised: lower case, forward slashes
    offset: int
    size: int


def read_index(path: Path) -> list[Entry]:
    total = path.stat().st_size
    with open(path, "rb") as f:
        head = f.read(16)
        if len(head) < 16 or head[:4] not in (b"BIGF", b"BIG4"):
            raise BigError(f"{path.name}: not a BIG archive")
        count, index_end = struct.unpack(">II", head[8:])
        if not 16 <= index_end <= total:
            raise BigError(f"{path.name}: corrupt header")
        table = f.read(index_end - 16)
    entries, pos = [], 0
    for _ in range(count):
        end = table.find(b"\0", pos + 8)
        if end < 0:
            raise BigError(f"{path.name}: truncated index")
        offset, size = struct.unpack_from(">II", table, pos)
        if offset + size > total:
            raise BigError(f"{path.name}: entry runs past end of file")
        name = table[pos + 8:end].decode("latin-1").replace("\\", "/").lower()
        entries.append(Entry(name, offset, size))
        pos = end + 1
    return entries


def read_entry(path: Path, entry: Entry) -> bytes:
    with open(path, "rb") as f:
        f.seek(entry.offset)
        return f.read(entry.size)
