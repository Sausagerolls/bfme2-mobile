"""Put the app and the player's game files on their own Android phone over USB."""
from __future__ import annotations

import re
import subprocess
import time
from pathlib import Path

from .app import PACKAGE
from .errors import BuildError
from .tools import TOOLS

DROP = "/data/local/tmp/bfme-copy"
INSIDE = "files/game"  # the app's private storage: the PC may not create folders in its shared storage on newer phones


def adb() -> Path:
    for name in ("adb.exe", "adb"):
        if (TOOLS / "sdk/platform-tools" / name).exists():
            return TOOLS / "sdk/platform-tools" / name
    raise BuildError("adb is missing; unpack Android's platform-tools into toolchain/sdk")


def run(serial: str, *args: str) -> str:
    for wait in (2, 5, 10, 0):                # the connection to a phone can drop for a moment
        p = subprocess.run([adb(), "-s", serial, *args], capture_output=True, text=True, encoding="utf-8", errors="replace")
        if not p.returncode or not wait or not re.search("daemon|not found|offline|closed", p.stderr):
            break
        time.sleep(wait)
    if p.returncode:
        raise BuildError(f"the phone refused '{args[0]} {args[1] if len(args) > 1 else ''}': {(p.stderr or p.stdout).strip()[-300:]}")
    return p.stdout


def find_phone(wanted: str | None) -> str:
    for _ in range(10):                       # a phone takes a few seconds to appear
        lines = subprocess.run([adb(), "devices"], capture_output=True, text=True).stdout.splitlines()[1:]
        found = {k: v for k, v in (x.split("\t")[:2] for x in lines if "\t" in x) if wanted in (None, k)}
        if found and "offline" not in found.values():
            break
        time.sleep(1)
    if "unauthorized" in found.values():
        raise BuildError("unlock the phone and accept the 'Allow USB debugging?' question, then try again")
    ready = [k for k, v in found.items() if v == "device"]
    if not ready:
        raise BuildError("no phone found. Turn on USB debugging (README: Android) and connect it by USB")
    if len(ready) > 1:
        raise BuildError(f"more than one phone is connected; choose one with --device: {', '.join(ready)}")
    return ready[0]


def on_phone(serial: str) -> dict[str, int]:
    out = run(serial, "shell", f"run-as {PACKAGE} sh -c 'mkdir -p {INSIDE} && cd {INSIDE} && find . -type f -exec stat -c \"%s %n\" {{}} +; true'")
    return {p[1].removeprefix("./"): int(p[0]) for p in (x.strip().split(" ", 1) for x in out.splitlines()) if len(p) == 2 and p[0].isdigit()}


def install(out: Path, device: str | None, apk: Path | None = None) -> dict:
    apk, files = apk or out / "bfme-phone-test.apk", out / "phone"
    if not apk.exists():
        raise BuildError("build the app first: python -m bfmeport app android")
    if not (files / "prepared.json").exists():
        raise BuildError("prepare your game files first: python -m bfmeport phone")
    serial = find_phone(device)
    print("installing the app", flush=True)
    run(serial, "install", "-r", str(apk))
    want = {p.relative_to(files).as_posix(): p.stat().st_size for g in ("bfme2", "rotwk") for p in (files / g).rglob("*") if p.is_file()}
    have = on_phone(serial)
    todo = sorted(k for k, v in want.items() if have.get(k) != v)
    size = sum(want[k] for k in todo)
    if todo:
        print(f"copying {len(todo)} game files, {size / 1e9:.1f} GB", flush=True)
        folders = " ".join(sorted({f"'{INSIDE}/{k.rpartition('/')[0]}'" for k in todo}))
        run(serial, "shell", f"run-as {PACKAGE} mkdir -p {folders}")
        done = 0
        for k in todo:
            run(serial, "push", str(files / k), DROP)
            run(serial, "shell", f"chmod 644 {DROP} && run-as {PACKAGE} cp {DROP} '{INSIDE}/{k}'; r=$?; rm -f {DROP}; exit $r")
            done += want[k]
            print(f"  {done * 100 // size}%  {k}", flush=True)
    have = on_phone(serial)
    wrong = [k for k, v in want.items() if have.get(k) != v]
    if wrong:
        raise BuildError(f"{len(wrong)} files did not arrive whole, such as {wrong[0]}; run this again to copy them")
    return {"phone": serial, "copied": len(todo), "files": len(want)}

