"""Prepare the player's own two installs as one folder to copy to a phone. Read-only on the installs."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
from pathlib import Path

from .big import BigError, read_index
from .errors import InstallError

POLICIES = Path(__file__).resolve().parent.parent / "openbfme/engine/data/retail-archives"
EXTRA = {".vp6", ".ani", ".cur"}  # movies and cursors: not pinned by the engine
NAMED = {"gi.dat"}                 # names the save folder; without it the game cannot save
GAMES = {
    "bfme2": ("The Battle for Middle-earth II 1.06", "bfme2-106",
              r"SOFTWARE\WOW6432Node\Electronic Arts\Electronic Arts\The Battle for Middle-earth II"),
    "rotwk": ("The Rise of the Witch-king 2.01", "rotwk-201",
              r"SOFTWARE\WOW6432Node\Electronic Arts\Electronic Arts\The Lord of the Rings, The Rise of the Witch-king"),
}


def find(game: str) -> Path | None:
    try:
        import winreg
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, GAMES[game][2]) as k:
            return Path(winreg.QueryValueEx(k, "InstallPath")[0])
    except (ImportError, OSError):
        return None


def load_policy(game: str) -> dict:
    stem = POLICIES / GAMES[game][1]
    try:
        policy = json.loads(Path(f"{stem}-english-archives.json").read_text(encoding="utf-8"))
        policy["excluded"] = json.loads(Path(f"{stem}-excluded-archives.json").read_text(encoding="utf-8"))
    except OSError as e:
        raise InstallError(f"the OpenBFME checkout is missing ({e.filename})") from e
    return policy


def excluded_paths(policy: dict) -> set[str]:
    found = set()

    def walk(v):
        if isinstance(v, dict):
            for x in v.values():
                walk(x)
        elif isinstance(v, list):
            for x in v:
                walk(x)
        elif isinstance(v, str) and v.lower().endswith(".big"):
            found.add(v.replace("\\", "/").lower())
    walk(policy["excluded"])
    return found


def on_disk(root: Path) -> dict[str, tuple[str, Path]]:
    """Every file by its lower-case path: (its real path, the file). Skips the notes macOS leaves on foreign drives."""
    names = ((p.relative_to(root).as_posix(), p) for p in root.rglob("*") if p.is_file() and not p.name.startswith("._"))
    return {n.lower(): (n, p) for n, p in names}


def plan(game: str, root: Path, policy: dict) -> tuple[list[dict], list[str]]:
    """Files to copy and reasons this install will not work. Sizes only; contents are checked while copying."""
    title = GAMES[game][0]
    if not root.is_dir():
        return [], [f"{title}: {root} is not a folder"]
    return plan_files(game, on_disk(root), policy)


def plan_files(game: str, disk: dict, policy: dict) -> tuple[list[dict], list[str]]:
    title = GAMES[game][0]
    loose = {a["path"].lower() for a in policy.get("entryChecked", [])}
    files, problems, known = [], [], excluded_paths(policy)
    for a in policy["archives"]:
        key = a["path"].lower()
        known.add(key)
        src = disk.get(key, (None, None))[1]
        if src is None:
            problems.append(f"{title}: {a['path']} is missing")
        elif src.stat().st_size != a["size"] and key not in loose:
            problems.append(f"{title}: {a['path']} is a different version ({src.stat().st_size:,} bytes, expected {a['size']:,})")
        else:
            # the engine's own spelling: phone file systems care about case
            files.append({"src": src, "dst": f"{game}/{a['path']}", "md5": a["md5"], "loose": key in loose})
    problems += [f"{title}: {r} is not part of the original game (a mod?)"
                 for r in sorted(disk) if r.endswith(".big") and r not in known]
    files += [{"src": p, "dst": f"{game}/{name}", "md5": None, "loose": False}
              for r, (name, p) in sorted(disk.items()) if p.suffix.lower() in EXTRA or r in NAMED]
    if game == "rotwk" and "gi.dat" not in disk:
        problems.append(f"{title}: gi.dat is missing")
    return files, problems


def copy_checked(src: Path, dst: Path) -> str:
    """Copy through a temporary name, so an interrupted copy never looks finished. Returns the MD5."""
    dst.parent.mkdir(parents=True, exist_ok=True)
    part, h = dst.with_name(dst.name + ".part"), hashlib.md5()
    with open(src, "rb") as i, open(part, "wb") as o:
        while chunk := i.read(1 << 20):
            h.update(chunk)
            o.write(chunk)
    return h.hexdigest()


def prepare(roots: dict[str, Path], out: Path, dry_run: bool = False, policies: dict | None = None, log=lambda s: None) -> dict:
    out = out.resolve()
    files, problems = [], []
    for game, root in roots.items():
        real = root.resolve()
        if out == real or real in out.parents or out in real.parents:
            raise InstallError("the output folder must be separate from the game folders")
        f, p = plan(game, real, policies[game] if policies else load_policy(game))
        files += f
        problems += p
    if problems:
        raise InstallError("these game files will not work:\n  " + "\n  ".join(problems))
    total = sum(f["src"].stat().st_size for f in files)
    result = {"files": len(files), "bytes": total}
    if dry_run:
        return {**result, "copied": 0, "checked": "names and sizes only"}
    out.mkdir(parents=True, exist_ok=True)
    record = out / "prepared.json"
    try:
        done = json.loads(record.read_text(encoding="utf-8"))["files"]
    except (OSError, ValueError, KeyError):
        done = {}

    def stamp(f):
        s = f["src"].stat()
        return [s.st_size, s.st_mtime_ns]

    def current(f):
        d, e = out / f["dst"], done.get(f["dst"])
        return bool(e) and e["source"] == stamp(f) and d.is_file() and d.stat().st_size == e["source"][0] \
            and (f["md5"] is None or f["loose"] or e["md5"] == f["md5"])

    todo = [f for f in files if not current(f)]
    need = sum(f["src"].stat().st_size for f in todo)
    if need > shutil.disk_usage(out).free:
        raise InstallError(f"not enough disk space: {need / 1e9:.1f} GB needed")
    warnings = []
    for n, f in enumerate(todo, 1):
        dst = out / f["dst"]
        log(f"[{n}/{len(todo)}] {f['dst']}")
        md5, part = copy_checked(f["src"], dst), dst.with_name(dst.name + ".part")
        try:
            if f["dst"].lower().endswith(".big"):
                read_index(part)
            if f["md5"] and md5 != f["md5"]:
                if not f["loose"]:
                    raise InstallError(f"{f['src'].name} has been modified or is damaged; restore the original file")
                warnings.append(f"{f['dst']}: a different edition; the engine will check its contents")
        except (InstallError, BigError):
            part.unlink()
            raise
        os.replace(part, dst)
        done[f["dst"]] = {"md5": md5, "source": stamp(f)}
        tmp = record.with_suffix(".tmp")
        tmp.write_text(json.dumps({"version": 1, "files": done}, indent=1), encoding="utf-8")
        os.replace(tmp, record)
    return {**result, "copied": len(todo), "warnings": warnings, "folder": str(out)}
