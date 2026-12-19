"""Pack the prepared game files into one file for moving to another computer. For the player's own use only."""
import json
import shutil
import tarfile
from pathlib import Path

from .errors import InstallError
from .tools import digest_of


def bundle(out: Path) -> dict:
    source, target = out / "phone", out / "bfme-game-files.tar"
    try:
        record = json.loads((source / "prepared.json").read_text(encoding="utf-8"))["files"]
    except (OSError, ValueError, KeyError):
        raise InstallError("prepare the game files first: python -m bfmeport phone") from None
    total = sum((source / n).stat().st_size for n in record)
    if shutil.disk_usage(out).free < total * 1.02:
        raise InstallError(f"not enough disk space: {total / 1e9:.1f} GB needed")

    def plain(t: tarfile.TarInfo) -> tarfile.TarInfo:
        t.uid = t.gid = 0
        t.uname = t.gname = ""      # no Windows account details in the file
        t.mode = 0o644
        return t

    part = target.with_name(target.name + ".part")
    with tarfile.open(part, "w", format=tarfile.PAX_FORMAT) as tar:
        for name in sorted(record):
            tar.add(source / name, f"game/{name}", filter=plain)
    with tarfile.open(part) as tar:     # read it all back against the checksums taken from the games
        seen = 0
        for t in tar:
            md5 = digest_of(tar.extractfile(t), "md5")
            if md5 != record[t.name.removeprefix("game/")]["md5"]:
                raise InstallError(f"{t.name} changed since it was prepared; run the phone command again")
            seen += 1
    if seen != len(record):
        raise InstallError("the bundle is incomplete")
    with open(part, "rb") as f:
        sha = digest_of(f, "sha256")
    part.replace(target)
    target.with_name(target.name + ".sha256").write_bytes(f"{sha}  {target.name}\n".encode())
    return {"file": str(target.resolve()), "bytes": target.stat().st_size, "files": seen, "sha256": sha}
