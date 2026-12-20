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
    if p.returncode and "INSTALL_FAILED_UPDATE_INCOMPATIBLE" in p.stdout + p.stderr:
        raise BuildError("This phone has a copy of the game that was made on another computer, and Android only lets that computer update it. "
                         "Use that computer, or remove BFME II from the phone first: that also deletes its saved games")
    if p.returncode and "INSTALL_FAILED_USER_RESTRICTED" in p.stdout + p.stderr:
        raise BuildError("The phone refused the app. Accept the question on its screen; some phones also need 'Install via USB' turned on in Developer options")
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


def phones() -> list[dict]:
    """Every phone by cable, and what would stop the game on it."""
    out = []
    for line in subprocess.run([adb(), "devices"], capture_output=True, text=True).stdout.splitlines()[1:]:
        serial, _, state = line.partition("\t")
        if not state:
            continue
        phone = {"id": serial, "state": state.strip(), "name": "Android phone", "system": "", "api": 0, "arm64": False, "free": 0, "installed": False}
        if phone["state"] == "device":
            asked = ("ro.product.manufacturer", "ro.product.model", "ro.build.version.release", "ro.build.version.sdk", "ro.product.cpu.abilist64")
            script = "; ".join(f"getprop {x}" for x in asked) + f"; df -k /data | tail -n 1; pm path {PACKAGE}"
            lines = [x.strip() for x in subprocess.run([adb(), "-s", serial, "shell", script], capture_output=True, text=True, errors="replace").stdout.splitlines()]
            if len(lines) >= 6:
                maker, model, system, api, abis, space = lines[:6]
                space = space.split()
                phone.update(name=model if model.lower().startswith(maker.lower()) else f"{maker.capitalize()} {model}", system=system,
                             api=int(api) if api.isdigit() else 0, arm64="arm64-v8a" in abis,
                             free=int(space[3]) * 1024 if len(space) > 3 and space[3].isdigit() else 0, installed=any(x.startswith("package:") for x in lines[6:]))
        out.append(phone)
    return out


def room(serial: str, need: int) -> None:
    space = run(serial, "shell", "df -k /data | tail -n 1").split()
    if len(space) > 3 and space[3].isdigit() and int(space[3]) * 1024 < need:
        raise BuildError(f"The phone needs {need / 1e9:.1f} GB free, and has {int(space[3]) * 1024 / 1e9:.1f} GB")


def put(serial: str, local: Path, name: str) -> None:
    run(serial, "push", str(local), DROP)
    run(serial, "shell", f"chmod 644 {DROP} && run-as {PACKAGE} cp {DROP} '{INSIDE}/{name}'; r=$?; rm -f {DROP}; exit $r")


def make_folders(serial: str, names) -> None:
    folders = " ".join(sorted({f"'{INSIDE}/{k.rpartition('/')[0]}'" for k in names}))
    run(serial, "shell", f"run-as {PACKAGE} mkdir -p {folders}")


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
        make_folders(serial, todo)
        done = 0
        for k in todo:
            put(serial, files / k, k)
            done += want[k]
            print(f"  {done * 100 // size}%  {k}", flush=True)
    have = on_phone(serial)
    wrong = [k for k, v in want.items() if have.get(k) != v]
    if wrong:
        raise BuildError(f"{len(wrong)} files did not arrive whole, such as {wrong[0]}; run this again to copy them")
    return {"phone": serial, "copied": len(todo), "files": len(want)}

