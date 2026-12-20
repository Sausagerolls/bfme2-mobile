"""Fetch the pinned tools into toolchain/ and OpenBFME into openbfme/. Every download is checked."""
from __future__ import annotations

import hashlib
import os
import platform
import shutil
import subprocess
import time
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
# what Google and Adoptium publish for a Mac: (folder in toolchain/, the folder inside the archive, address, checksum)
ANDROID = "https://dl.google.com/android/repository/"
ANDROID_ADB = ("sdk/platform-tools", "platform-tools", ANDROID + "platform-tools_r37.0.3-darwin.zip", "df21339b9371fef9b19264404338dc686f59a88a1dce634b963da344909001d6")
ANDROID_TOOLS = (
    ANDROID_ADB,
    ("sdk/build-tools/36.0.0", "android-16", ANDROID + "build-tools_r36_macosx.zip", "04e7f3a72044de4926fa038fa0e251a37bba1e1c3fb8beab6f8401bfd9eb4bf3"),
    ("sdk/platforms/android-36", "android-36", ANDROID + "platform-36_r02.zip", "37607369a28c5b640b3a7998868d45898ebcb777565a0e85f9acf36f29631d2e"),
    ("jdk/jdk-17", "jdk-17.0.21.1+2", "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/OpenJDK17U-jdk_aarch64_mac_hotspot_17.0.21.1_2.tar.gz",
     "2a88ccb044a8fb00957be93245da6357c11b55717511509d147cbcc5d93b2109"),
    ("ndk/android-ndk-r28c", "android-ndk-r28c", ANDROID + "android-ndk-r28c-darwin.zip", "0d4599e8bbf1a1668a0d51a541729b2246360f350018a2081d0b302dbb594f2a"),
)
JDK = "https://github.com/adoptium/temurin17-binaries/releases/download/jdk-17.0.21.1%2B2/"
WINDOWS_ADB = ("sdk/platform-tools", "platform-tools", ANDROID + "platform-tools_r37.0.3-win.zip", "89d108360a3bf2924d3bea837239edaccc22fd6ff5befd3787c4348a9fe4f09d")
WINDOWS_ANDROID_TOOLS = (
    WINDOWS_ADB,
    ("sdk/build-tools/36.0.0", "android-16", ANDROID + "build-tools_r36_windows.zip", "aa1095cb14d83e483818a748a2c06faaeb8e601561b06a356a119a1b2ca280d3"),
    ANDROID_TOOLS[2],
    ("jdk/jdk-17", "jdk-17.0.21.1+2", JDK + "OpenJDK17U-jdk_x64_windows_hotspot_17.0.21.1_2.zip", "eafba0944f777abdc74d5aad16049c9b5a1275b6ce99e2939ba9f7f3e6f08c87"),
    ("ndk/android-ndk-r28c", "android-ndk-r28c", ANDROID + "android-ndk-r28c-windows.zip", "6bec98ac2354d8a919760889a1a41d020132e5e8cfa1b1fe51610a72c36a466b"),
)
# builds the copy of the engine that Godot itself loads on a PC; the version OpenBFME is tested with
WINDOWS_LLVM = ("llvm", "llvm-mingw-20261006-ucrt-x86_64", "https://github.com/mstorsjo/llvm-mingw/releases/download/20261006/llvm-mingw-20261006-ucrt-x86_64.zip",
                "317492c456aa27ee607a5919f1d2d38dcdc1112516a24d0bf4b00d078f52d17a")
# Git for a Windows PC that has none: it fetches OpenBFME
WINDOWS_GIT = ("git", "", "https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/MinGit-2.56.1.2-64-bit.zip",
               "e9a9cad9be796c049d2bf709aadb728d85615011675b8e0c67548bda66f30d28")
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


def download(name: str, sha256: str, address: str = "") -> Path:
    path = TOOLS / "dl" / name
    if path.exists() and digest(path) == sha256:
        return path
    path.parent.mkdir(parents=True, exist_ok=True)
    print(f"downloading {name}", flush=True)
    part = path.with_name(name + ".part")
    with urllib.request.urlopen(address or RELEASE + name) as src, open(part, "wb") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)
    if digest(part) != sha256:
        part.unlink()
        raise BuildError(f"{name} does not match its published checksum")
    settled(lambda: part.replace(path))
    return path


def godot() -> Path:
    path = TOOLS / "godot" / ("Godot.app/Contents/MacOS/Godot" if MAC else f"Godot_v{VERSION}-stable_win64_console.exe")
    if not path.exists():
        raise BuildError("Godot is missing; run: python -m bfmeport setup")
    return path


# OpenBFME marks its pictures for Git LFS but stores them whole, and a small Git has no LFS
NO_LFS = ("-c", "filter.lfs.process=", "-c", "filter.lfs.smudge=", "-c", "filter.lfs.required=false")


def git(*args, cwd: Path) -> str:
    p = subprocess.run(["git", "-c", "core.longpaths=true", *NO_LFS, *args], cwd=cwd, capture_output=True, text=True)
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


def unpack(archive: Path, to: Path) -> None:
    if MAC:                                            # the Mac's own tools keep permissions and links
        subprocess.run(["tar", "-xf", archive, "-C", to] if archive.name.endswith(".gz") else ["ditto", "-x", "-k", archive, to], check=True)
        return
    with zipfile.ZipFile(archive) as z:
        z.extractall("\\\\?\\" + str(to.resolve()) if WINDOWS else to)   # Windows otherwise stops at paths of 260 characters


def adb_only() -> tuple:
    return (WINDOWS_ADB if WINDOWS else ANDROID_ADB,)


def setup_git() -> None:
    """On Windows: the player's own Git, or a small copy in our folder."""
    if not shutil.which("git"):
        fetch_tools((WINDOWS_GIT,))
        os.environ["PATH"] = f"{TOOLS / 'git/cmd'}{os.pathsep}{os.environ['PATH']}"


def setup_llvm() -> None:
    if WINDOWS:
        fetch_tools((WINDOWS_LLVM,))


def setup_android() -> None:
    """Android's own tools, in our folder. Using them means accepting Google's licence: the converter asks first."""
    fetch_tools(WINDOWS_ANDROID_TOOLS if WINDOWS else ANDROID_TOOLS)


def fetch_tools(wanted) -> None:
    for folder, inside, address, sha256 in wanted:
        home = TOOLS / folder
        if home.exists():
            continue
        archive = download(address.rpartition("/")[2], sha256, address)
        print(f"unpacking {archive.name}", flush=True)
        home.parent.mkdir(parents=True, exist_ok=True)
        part = home.with_name(home.name + ".part")     # a stopped run leaves no half-filled tool behind
        shutil.rmtree(part, ignore_errors=True)
        part.mkdir()
        unpack(archive, part)
        settled(lambda: (part / inside).rename(home))
        shutil.rmtree(part, ignore_errors=True)
        archive.unlink()


def settled(move, tries: int = 30) -> None:
    """Windows refuses to rename a folder while a virus scanner still reads the files just unpacked: wait for it."""
    for i in range(tries):
        try:
            return move()
        except PermissionError:
            if not WINDOWS or i == tries - 1:
                raise
            print("waiting for Windows to finish scanning the new files", flush=True)
            time.sleep(min(2 + i, 10))


def setup() -> dict:
    if platform.system() not in EDITORS:
        raise BuildError("setup supports macOS and Windows")
    fetch_engine()
    home = TOOLS / "godot"
    home.mkdir(parents=True, exist_ok=True)
    (home / "_sc_").touch()  # keeps Godot's settings inside this folder
    program = home / ("Godot.app/Contents/MacOS/Godot" if MAC else f"Godot_v{VERSION}-stable_win64_console.exe")
    if not program.exists():
        editor = download(*EDITORS[platform.system()])
        if MAC:
            shutil.rmtree(home / "Godot.app", ignore_errors=True)
            subprocess.run(["ditto", "-x", "-k", editor, home], check=True)  # keeps permissions and the signature
        else:
            with zipfile.ZipFile(editor) as z:
                z.extractall(home)
        editor.unlink()                     # unpacked: the download is not needed again
    folder = home / "editor_data/export_templates" / f"{VERSION}.stable"
    wanted = ("version.txt", "ios.zip", "macos.zip", "android_debug.apk", "android_release.apk")
    if not all((folder / n).exists() for n in wanted):
        folder.mkdir(parents=True, exist_ok=True)
        templates = download(*TEMPLATES)
        with zipfile.ZipFile(templates) as z:
            for n in wanted:
                (folder / n).write_bytes(z.read("templates/" + n))
        templates.unlink()
    return {"openbfme": OPENBFME_COMMIT, "godot": str(godot())}
