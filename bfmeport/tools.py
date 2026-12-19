"""Fetch the pinned tools into toolchain/ and OpenBFME into openbfme/. Every download is checked."""
from __future__ import annotations

import hashlib
import platform
import shutil
import subprocess
import urllib.request
import zipfile
from pathlib import Path

from .errors import BuildError

ROOT = Path(__file__).resolve().parent.parent
TOOLS = ROOT / "toolchain"
OPENBFME = ROOT / "openbfme"
OPENBFME_URL = "https://github.com/Open-BFME/openbfme-godot.git"
OPENBFME_COMMIT = "5b1819bc8e110e861c5821d9b4df9d711fc20744"
VERSION = "4.7.2"
RELEASE = f"https://github.com/godotengine/godot/releases/download/{VERSION}-stable/"
TEMPLATES = (f"Godot_v{VERSION}-stable_export_templates.tpz", "f298490b8d44d934be425a5a65a51bf15f422428b229a06a6e11d9ffea248011")
EDITORS = {
    "Darwin": (f"Godot_v{VERSION}-stable_macos.universal.zip", "c58a24e31d720be9d62f60cb5627c4e695fb72f21b0cfe1bc9ccaa9a3b3ba63e"),
    "Windows": (f"Godot_v{VERSION}-stable_win64.exe.zip", "731980f9608d61333e5baf54a2ef17210acc7a538446c0cb9969f002aca1e953"),
}
MAC, WINDOWS = platform.system() == "Darwin", platform.system() == "Windows"


def digest(path: Path) -> str:
    with open(path, "rb") as f:
        return digest_of(f, "sha256")


def digest_of(f, kind: str) -> str:
    h = hashlib.new(kind)
    while chunk := f.read(1 << 20):
        h.update(chunk)
    return h.hexdigest()


def write_lf(path: Path, text: str) -> None:
    path.write_bytes(text.encode("utf-8"))   # the same line ends on every computer


def download(name: str, sha256: str) -> Path:
    path = TOOLS / "dl" / name
    if path.exists() and digest(path) == sha256:
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    print(f"downloading {name}", flush=True)
    part = path.with_name(name + ".part")
    with urllib.request.urlopen(RELEASE + name) as src, open(part, "wb") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)
    if digest(part) != sha256:
        part.unlink()
        raise BuildError(f"{name} does not match its published checksum")
    part.replace(path)
    return path


def godot() -> Path:
    path = TOOLS / "godot" / ("Godot.app/Contents/MacOS/Godot" if MAC else f"Godot_v{VERSION}-stable_win64_console.exe")
    if not path.exists():
        raise BuildError("Godot is missing; run: python -m bfmeport setup")
    return path


def git(*args, cwd: Path) -> str:
    p = subprocess.run(["git", "-c", "core.longpaths=true", *args], cwd=cwd, capture_output=True, text=True)
    if p.returncode:
        raise BuildError(f"git {args[0]} failed: {p.stderr.strip()}")
    return p.stdout.strip()


def fetch_engine() -> None:
    if not (OPENBFME / ".git").exists():
        print("fetching OpenBFME", flush=True)
        OPENBFME.mkdir(exist_ok=True)
        git("init", "-q", cwd=OPENBFME)
        git("remote", "add", "origin", OPENBFME_URL, cwd=OPENBFME)
    have = subprocess.run(["git", "rev-parse", "-q", "--verify", "HEAD"], cwd=OPENBFME, capture_output=True, text=True).stdout.strip()
    if have != OPENBFME_COMMIT:
        git("fetch", "-q", "--depth", "1", "origin", OPENBFME_COMMIT, cwd=OPENBFME)
        git("checkout", "-q", OPENBFME_COMMIT, cwd=OPENBFME)
    git("submodule", "update", "-q", "--init", "--recursive", "--depth", "1", cwd=OPENBFME)


def setup() -> dict:
    if platform.system() not in EDITORS:
        raise BuildError("setup supports macOS and Windows")
    fetch_engine()
    home = TOOLS / "godot"
    home.mkdir(parents=True, exist_ok=True)
    (home / "_sc_").touch()  # keeps Godot's settings inside this folder
    editor = download(*EDITORS[platform.system()])
    if MAC:
        if not (home / "Godot.app").exists():
            subprocess.run(["ditto", "-x", "-k", editor, home], check=True)  # keeps permissions and the signature
    else:
        zipfile.ZipFile(editor).extractall(home)
    folder = home / "editor_data/export_templates" / f"{VERSION}.stable"
    wanted = ("version.txt", "ios.zip", "macos.zip", "android_debug.apk", "android_release.apk")
    if not all((folder / n).exists() for n in wanted):
        folder.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(download(*TEMPLATES)) as z:
            for n in wanted:
                (folder / n).write_bytes(z.read("templates/" + n))
    return {"openbfme": OPENBFME_COMMIT, "godot": str(godot())}
