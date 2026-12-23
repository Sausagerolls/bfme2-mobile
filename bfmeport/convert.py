"""From the player's game files to something they can play: an app on their iPhone or Android phone, an .ipa file, or a Mac app.

Progress goes to standard output as lines that start with @@ and hold JSON; every other line is log text."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import venv
from pathlib import Path, PurePosixPath
from types import SimpleNamespace

from .app import NAME, build_ios_app, build_mac_app, explain, sign
from .errors import BuildError, InstallError
from .phone import GAMES, load_policy, on_disk, plan_files
from .tools import ROOT, TOOLS, WINDOWS, setup, setup_android, setup_git, setup_llvm

GB = 1_000_000_000
BATCH = 400_000_000           # bytes sent to the phone at a time, so the progress bar moves
VIDEO = ".vp6"


def tell(event: str, **more) -> None:
    print("@@" + json.dumps({"event": event, **more}), flush=True)


class Progress:
    def __init__(self, total: int):
        self.total, self.done, self.shown = max(total, 1), 0, -1

    def __call__(self, n: int) -> None:
        self.done += n
        part = int(self.done * 200 / self.total)
        if part != self.shown:
            self.shown = part
            tell("progress", value=min(self.done / self.total, 1.0))


# ---- the game files -----------------------------------------------------------------------------------------------------

class Member:
    """A file inside the .tar, with the few things plan_files() and the copying need from a Path."""

    def __init__(self, tar: tarfile.TarFile, info: tarfile.TarInfo):
        self.tar, self.info = tar, info
        self.name = PurePosixPath(info.name).name
        self.suffix = PurePosixPath(info.name).suffix

    def stat(self):
        return SimpleNamespace(st_size=self.info.size)

    def open(self, _mode: str = "rb"):
        return self.tar.extractfile(self.info)


def likeness(disk: dict, policy: dict) -> float:
    """How much of a game is here, by the names and sizes of its archives."""
    hits = sum(1 for a in policy["archives"] if a["path"].lower() in disk and disk[a["path"].lower()][1].stat().st_size == a["size"])
    return hits / max(len(policy["archives"]), 1)


def look(source: Path) -> list[dict]:
    """Every place that could be a game: folders up to two levels down, or the folders in the bundle."""
    if source.is_file():
        try:
            tar = tarfile.open(source)
            members = [m for m in tar if m.isfile()]
        except (tarfile.TarError, OSError) as e:
            raise InstallError(f"{source.name} cannot be read. Copy it again from your PC") from e
        places: dict[str, dict] = {}
        for m in members:
            parts = PurePosixPath(m.name).parts
            if len(parts) > 2 and parts[0] == "game" and not parts[-1].startswith("._"):
                rel = "/".join(parts[2:])
                places.setdefault(parts[1], {})[rel.lower()] = (rel, Member(tar, m))
        return list(places.values())
    if not source.is_dir():
        raise InstallError(f"{source} was not found. If it is on an external drive, connect the drive")
    level, found = [source], []
    for _ in range(3):
        following = []
        for folder in level:
            try:
                children = [p for p in folder.iterdir() if not p.name.startswith(".")]
            except OSError:
                continue
            if any(p.suffix.lower() == ".big" for p in children):
                found.append(folder)              # a game: its own folders are not more games
            else:
                following += [p for p in children if p.is_dir() and not p.is_symlink()]
        level = following
    return [on_disk(f) for f in found]


def find_games(source, policies: dict | None = None) -> list[dict]:
    """source: one place, or a list of them"""
    places = [p for s in (source if isinstance(source, list) else [source]) for p in look(s)]
    files, problems = [], []
    for game in GAMES:
        policy = policies[game] if policies else load_policy(game)
        best = max(places, key=lambda d: likeness(d, policy), default=None)
        if best is None or likeness(best, policy) < 0.5:
            problems.append(f"{GAMES[game][0]} was not found here")
            continue
        f, p = plan_files(game, best, policy)
        files += f
        problems += p
    if problems:
        more = f"\n…and {len(problems) - 8} more" if len(problems) > 8 else ""
        raise InstallError("These game files will not work:\n" + "\n".join(problems[:8]) + more)
    return arrange(files)


def arrange(files: list[dict]) -> list[dict]:
    """Both games carry the same videos: keep one of each, in a folder of their own."""
    out, videos = [], {}
    for f in files:
        f = {**f, "size": f["src"].stat().st_size}
        if not f["dst"].lower().endswith(VIDEO):
            out.append(f)
            continue
        f["dst"] = "videos/" + PurePosixPath(f["dst"]).name.lower()
        videos.setdefault(f["dst"], f)
    return out + [videos[k] for k in sorted(videos)]


class Checked:
    """Reads a game file and compares it with the original's checksum at the end."""

    def __init__(self, f: dict):
        self.f, self.file, self.md5 = f, f["src"].open("rb"), hashlib.md5()

    def read(self, n: int) -> bytes:
        data = self.file.read(n)
        self.md5.update(data)
        if not data:
            self.file.close()
            if self.f["md5"] and not self.f["loose"] and self.md5.hexdigest() != self.f["md5"]:
                raise InstallError(f"{PurePosixPath(self.f['dst']).name} is damaged or has been modified. Copy your game files again")
        return data


def copy(f: dict, target: Path, progress) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    source = Checked(f)
    with open(target, "wb") as o:
        while data := source.read(4 << 20):
            o.write(data)
            progress(len(data))


# ---- the steps ------------------------------------------------------------------------------------------------------------

def build_tools() -> None:
    """CMake and Ninja, in a folder of our own: nothing is installed on the computer itself."""
    if WINDOWS:                                        # the converter brings them along, next to its Python
        for package in ("cmake", "ninja"):
            try:
                where = Path(__import__(package).__file__).parent
            except ImportError:
                raise BuildError(f"{package} is missing; run: python -m pip install -r requirements.txt") from None
            program = next((p for p in (*where.rglob(f"{package}.exe"), Path(sys.prefix) / "Scripts" / f"{package}.exe") if p.exists()), None)
            if program is None:
                raise BuildError(f"{package}.exe is missing")
            os.environ["PATH"] = f"{program.parent}{os.pathsep}{os.environ['PATH']}"
        os.environ["PATH"] = f"{Path(sys.executable).parent}{os.pathsep}{os.environ['PATH']}"
        return
    env = TOOLS / "python"
    os.environ["PATH"] = f"{env / 'bin'}{os.pathsep}{os.environ['PATH']}"
    if (env / "bin/cmake").exists() and (env / "bin/ninja").exists():
        return
    venv.create(env, with_pip=True, clear=True)
    p = subprocess.run([env / "bin/python3", "-m", "pip", "install", "--disable-pip-version-check", "-r", ROOT / "requirements.txt"],
                       stdout=sys.stdout, stderr=subprocess.STDOUT)
    if p.returncode:
        raise BuildError("The build tools could not be downloaded. Check your internet connection and try again")


def room(folder: Path, need: int, what: str) -> None:
    free = shutil.disk_usage(folder).free
    if free < need:
        raise BuildError(f"{what} needs {need / GB:.0f} GB free, and there is {free / GB:.0f} GB. Free some space or choose another place")


def engine(target: str, out: Path) -> None:
    from .engine import build_engine
    build_engine(target, out)


def to_mac(files: list[dict], out: Path, dest: Path) -> dict:
    app, final = build_mac_app(out), dest / f"{NAME}.app"
    tell("step", id="games")
    room(dest, sum(f["size"] for f in files) + GB, "The Mac app")
    work = Path(tempfile.mkdtemp(prefix=".bfme-", dir=dest))
    try:
        half = work / final.name
        shutil.copytree(app, half, symlinks=True)
        progress = Progress(sum(f["size"] for f in files))
        for f in files:
            copy(f, half / "Contents/Resources/game" / f["dst"], progress)
        tell("step", id="finish")
        for library in half.rglob("*.dylib"):
            sign(library)
        sign(half)
        if final.exists():
            final.rename(work / "old.app")
        half.rename(final)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return {"path": str(final)}


def pack(ipa, app: Path) -> None:
    for p in sorted(app.rglob("*")):
        if p.is_file():
            with open(p, "rb") as f:
                ipa.add(f"Payload/{app.name}/{p.relative_to(app).as_posix()}", f, 0o755 if os.access(p, os.X_OK) else 0o644)


def empty_ipa(out: Path, bundle: str = "", final: Path | None = None) -> dict:
    """The iPhone app without any game files, for an installer that signs it: what GitHub builds for players with a Windows PC."""
    from .app import game_files
    from .ipa import Ipa
    from .app import PACKAGE
    app, final = build_ios_app(out, bundle=bundle or PACKAGE), final or out / "bfme-iphone.ipa"
    final.parent.mkdir(parents=True, exist_ok=True)
    found = game_files(p.relative_to(app).as_posix() for p in app.rglob("*"))
    if found:
        raise BuildError("\n".join(found))
    with Ipa(final) as ipa:
        pack(ipa, app)
    return {"ipa": str(final), "bytes": final.stat().st_size}


def to_ipa(files: list[dict], out: Path, dest: Path) -> dict:
    from .ipa import Ipa
    app = build_ios_app(out)
    tell("step", id="games")
    games = [f for f in files if not f["dst"].startswith("videos/")]
    videos = [f for f in files if f["dst"].startswith("videos/")]
    room(dest, 6 * GB, "The .ipa file")
    final, part = dest / f"{NAME}.ipa", dest / f".{NAME}.ipa.part"
    progress = Progress(sum(f["size"] for f in files))
    try:
        with Ipa(part) as ipa:
            pack(ipa, app)
            for f in games:
                ipa.add(f"Payload/{app.name}/game/{f['dst']}", Checked(f), 0o644, progress)
        os.replace(part, final)
    finally:
        part.unlink(missing_ok=True)
    folder = dest / f"{NAME} videos" / "videos"
    for f in videos:
        copy(f, folder / PurePosixPath(f["dst"]).name, progress)
    return {"path": str(final), "videos": str(folder)}


def devicectl(*args, output: Path | None = None) -> dict:
    with tempfile.TemporaryDirectory() as t:
        report = Path(t) / "r.json"
        p = subprocess.run(["xcrun", "devicectl", *args, "--json-output", report], capture_output=True, text=True, encoding="utf-8", errors="replace")
        if p.returncode:
            print(p.stdout + p.stderr, flush=True)
            raise BuildError(explain(p.stderr or p.stdout))
        return json.loads(report.read_text(encoding="utf-8")).get("result", {})


def on_phone(device: str, bundle: str) -> dict[str, int]:
    """The game files the phone already has."""
    try:
        r = devicectl("device", "info", "files", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                      "--subdirectory", "Documents/game")
    except BuildError:
        return {}                                 # a new app: there is no such folder yet
    return {f["relativePath"]: f.get("metadata", {}).get("size", -1) for f in r.get("files", [])}


def batches(files: list[dict]) -> list[list[dict]]:
    """Files for one folder of the phone, sent together."""
    out: list[list[dict]] = []
    for f in sorted(files, key=lambda f: (str(PurePosixPath(f["dst"]).parent), f["dst"])):
        if not out or PurePosixPath(out[-1][0]["dst"]).parent != PurePosixPath(f["dst"]).parent or sum(x["size"] for x in out[-1]) + f["size"] > BATCH:
            out.append([])
        out[-1].append(f)
    return out


RENEWAL = Path.home() / "Library/Application Support/Renewal/renewal.py"


def give_to_renewal(app: Path, tool: Path = RENEWAL) -> bool:
    """Renewal keeps the app and installs it again before it expires. The install itself is done, so a failure only gets a line in the log."""
    try:
        return not subprocess.run([tool, "add", app], stdout=sys.stdout, stderr=subprocess.STDOUT).returncode
    except OSError as e:
        print(f"Renewal did not get a copy: {e}", flush=True)
        return False


def give_files_to_renewal(files: list[dict], bundle: str, tool: Path = RENEWAL) -> bool:
    """The game files too, so that Renewal can install both again if this Mac loses them. It does not take a file twice."""
    listing = "".join(f"{f['src']}\tgame/{f['dst']}\n" for f in files)
    try:
        return not subprocess.run([tool, "files", bundle, "--list"], input=listing, encoding="utf-8", stdout=sys.stdout, stderr=subprocess.STDOUT).returncode
    except OSError as e:
        print(f"Renewal did not get the game files: {e}", flush=True)
        return False


def to_iphone(files: list[dict], out: Path, device: str, team: str, bundle: str, renewal: bool = False) -> dict:
    bundle = bundle or f"org.bfmeport.{team.lower()}"     # an identifier belongs to one account, so each needs its own
    app = build_ios_app(out, team, bundle, device)
    tell("step", id="install")
    devicectl("device", "install", "app", "--device", device, app)
    tell("step", id="games")
    there = on_phone(device, bundle)
    missing = [f for f in files if there.get(f["dst"]) != f["size"]]
    progress = Progress(sum(f["size"] for f in missing) * 2)
    for group in batches(missing):
        # through this Mac's disk: checked on the way, and with the names the engine expects
        with tempfile.TemporaryDirectory(dir=out) as t:
            sources = []
            for f in group:
                local = Path(t) / PurePosixPath(f["dst"]).name
                copy(f, local, progress)
                sources += ["--source", local]
            folder = f"Documents/game/{PurePosixPath(group[0]['dst']).parent.as_posix()}/"
            devicectl("device", "copy", "to", "--device", device, "--domain-type", "appDataContainer", "--domain-identifier", bundle,
                      *sources, "--destination", folder if len(group) > 1 else folder + local.name)
            progress(sum(f["size"] for f in group))
    tell("step", id="finish")
    there = on_phone(device, bundle)
    lost = [f["dst"] for f in files if there.get(f["dst"]) != f["size"]]
    if lost:
        raise BuildError(f"{len(lost)} game files did not reach the phone. Keep it unlocked and plugged in, then try again: only those are sent")
    opened = subprocess.run(["xcrun", "devicectl", "device", "process", "launch", "--device", device, bundle], capture_output=True, text=True)
    untrusted = "trust" in (opened.stderr + opened.stdout).lower()
    from .app import has_icloud
    result = {"opened": opened.returncode == 0, "trust": untrusted, "copied": len(missing), "bundle": bundle, "icloud": has_icloud(app)}
    if renewal:
        result["renewal"] = give_to_renewal(app)
        if result["renewal"]:
            give_files_to_renewal(files, bundle)
    until = expiry(app)
    if until:
        result["until"] = until.date().isoformat()
    try:                                             # a help for later: the install itself is done
        result["kit"] = renewal_kit(out, bundle, until, Path.home() / "Downloads" / "BFME II renewal")
    except (BuildError, OSError) as e:
        print(f"the renewal kit was not made: {e}", flush=True)
    return result


def expiry(app: Path):
    """When the phone stops opening the signed app: the end of its profile, or of the certificate that signed it."""
    import datetime
    import plistlib
    dates = []
    p = subprocess.run(["security", "cms", "-D", "-i", app / "embedded.mobileprovision"], capture_output=True)
    if not p.returncode:
        dates.append(plistlib.loads(p.stdout)["ExpirationDate"].replace(tzinfo=datetime.timezone.utc))
    with tempfile.TemporaryDirectory() as t:
        subprocess.run(["codesign", "-d", f"--extract-certificates={t}/c", app], capture_output=True)
        p = subprocess.run(["openssl", "x509", "-inform", "der", "-in", f"{t}/c0", "-noout", "-enddate"], capture_output=True, text=True)
        if not p.returncode:
            dates.append(datetime.datetime.strptime(p.stdout.strip().split("=", 1)[1].replace("  ", " "), "%b %d %H:%M:%S %Y %Z")
                         .replace(tzinfo=datetime.timezone.utc))
    return min(dates) if dates else None


RENEW = """How to renew BFME II on your iPhone or iPad

The app on the phone has the identifier {bundle}.
{until}
When Apple stops it from opening, the app, its game files and your saved games stay on the phone.
Renewing installs the app again over itself. Never delete the app to renew it: that deletes the game
files and the saved games too.

On a Mac: open BFME Converter, plug the phone in and press Install. Use the same Apple Account.

On a Windows PC:
1. Install iTunes and iCloud from Apple's website (not the Microsoft Store), and Sideloadly
   from sideloadly.io.
2. Plug the phone in, unlock it, and drop "BFME II.ipa" from this folder onto Sideloadly.
3. Sign in with the same Apple Account as before.
4. In Sideloadly's advanced options, make sure the bundle ID is exactly {bundle}
   If it differs, Sideloadly installs a second, empty app beside yours.
5. Press Start.

BFME Converter for Windows shows the identifier and the date too, and can copy the game files
again if they are ever missing.

If a second BFME II appears without your game, delete that one only.
With a free Apple Account, the app works for 7 days after each renewal, and at most 3 apps
installed this way can be on the phone at once.
"""


def renewal_kit(out: Path, bundle: str, until, folder: Path) -> str:
    """The app without game files and how to install it again: to take to a Windows PC."""
    tell("step", id="kit")
    empty_ipa(out, bundle, folder / "BFME II.ipa")
    when = f"This copy works until {until:%d %B %Y}. Renew it before then, or when it stops opening." if until else ""
    write = (folder / "How to renew BFME II.txt")
    write.write_text(RENEW.format(bundle=bundle, until=when), encoding="utf-8")
    return str(folder)


def to_android(files: list[dict], out: Path, serial: str) -> dict:
    from . import install_android as phone
    from .app import PACKAGE, build_android
    apk = build_android(out)["apk"]
    tell("step", id="install")
    phone.run(serial, "install", "-r", apk)
    tell("step", id="games")
    there = phone.on_phone(serial)
    missing = [f for f in files if there.get(f["dst"]) != f["size"]]
    progress = Progress(sum(f["size"] for f in missing) * 2)
    if missing:
        # each file is on the phone twice for a moment, on its way into the app's own storage
        phone.room(serial, sum(f["size"] - max(there.get(f["dst"], 0), 0) for f in missing) + max(f["size"] for f in missing) + GB // 2)
        phone.make_folders(serial, [f["dst"] for f in missing])
    for f in missing:
        local = out / "to-phone.tmp"                   # always the same name: a stopped run leaves at most one behind
        try:
            copy(f, local, progress)
            phone.put(serial, local, f["dst"])
            progress(f["size"])
        finally:
            local.unlink(missing_ok=True)
    tell("step", id="finish")
    there = phone.on_phone(serial)
    lost = [f["dst"] for f in files if there.get(f["dst"]) != f["size"]]
    if lost:
        raise BuildError(f"{len(lost)} game files did not reach the phone. Keep it plugged in, then try again: only those are sent")
    opened = subprocess.run([phone.adb(), "-s", serial, "shell", "monkey", "-p", PACKAGE, "-c", "android.intent.category.LAUNCHER", "1"], capture_output=True, text=True)
    return {"opened": opened.returncode == 0 and "aborted" not in opened.stdout, "copied": len(missing)}


def to_iphone_files(files: list[dict], device: str) -> dict:
    from .iphone_files import copy_games
    tell("step", id="games")
    return {"copied": copy_games(files, device, Checked, Progress, lambda name: tell("step", id=name))}


def steps(to: str) -> list[dict]:
    if to == "check":
        return [{"id": "check", "title": "Check your game files"}]
    if to == "iphone-files":
        return [{"id": i, "title": t} for i, t in (("check", "Check your game files"), ("games", "Copy the game to your iPhone or iPad"), ("finish", "Finish"))]
    names = [("check", "Check your game files"), ("tools", "Get the build tools"), ("engine-own", "Build the engine")]
    if to == "android":
        names.insert(2, ("android-tools", "Get Android's build tools"))
        names.append(("engine-android", "Build the engine for Android"))
    elif to != "mac":
        names.append(("engine-ios", "Build the engine for iPhone and iPad"))
    names.append(("app", "Build the app"))
    if to in ("iphone", "android"):
        name = "iPhone" if to == "iphone" else "phone"
        names += [("install", f"Install the app on your {name}"), ("games", f"Copy the game to your {name}")]
    else:
        names.append(("games", "Add your game files"))
    if to != "ipa":
        names.append(("finish", "Finish"))
    if to == "iphone":
        names.append(("kit", "Save a copy for renewing from Windows"))
    return [{"id": i, "title": t} for i, t in names]


def run(a) -> dict:
    out = a.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    if a.to in ("ipa", "mac") and (a.dest is None or not a.dest.is_dir()):
        raise BuildError("Choose a folder to save to")
    if a.to == "iphone" and not (a.device and a.team):
        raise BuildError("Choose an iPhone or iPad, and an Apple Account")
    if a.to == "android" and not a.device:
        raise BuildError("Choose an Android phone")
    if a.to == "iphone-files" and not a.device:
        raise BuildError("Choose an iPhone or iPad")
    if WINDOWS and a.to in ("iphone", "ipa", "mac"):
        raise BuildError("Apple only allows this on a Mac")
    tell("plan", steps=steps(a.to))
    tell("step", id="check")
    files = find_games([s.resolve() for s in a.source])
    if a.to == "check":
        return {"files": len(files), "bytes": sum(f["size"] for f in files)}
    if a.to == "iphone-files":
        return to_iphone_files(files, a.device)
    tell("step", id="tools")
    from .tools import OPENBFME, fetch_engine
    if WINDOWS:
        setup_git()
    if not (OPENBFME / "engine/CMakeLists.txt").exists():
        fetch_engine()
    android = a.to == "android" and not (TOOLS / "ndk/android-ndk-r28c").exists()
    room(out, ((4 if (TOOLS / "godot").exists() else 8) + (4 if android else 0) + (2 if WINDOWS and not (TOOLS / "llvm").exists() else 0)) * GB, "Building the app")
    build_tools()
    setup()
    setup_llvm()
    if a.to == "android":
        tell("step", id="android-tools")
        setup_android()
    tell("step", id="engine-own")
    engine("windows" if WINDOWS else "macos", out)    # Godot loads it to make any of the apps
    if a.to == "android":
        tell("step", id="engine-android")
        engine("android", out)
    elif a.to != "mac":
        tell("step", id="engine-ios")
        engine("ios", out)
    tell("step", id="app")
    if a.to == "mac":
        return to_mac(files, out, a.dest.resolve())
    if a.to == "ipa":
        return to_ipa(files, out, a.dest.resolve())
    if a.to == "android":
        return to_android(files, out, a.device)
    return to_iphone(files, out, a.device, a.team, a.bundle_id, RENEWAL.exists() if a.renewal is None else a.renewal)


def main(a) -> int:
    if hasattr(os, "setpgrp"):                    # stopping the conversion also stops the compilers it started
        os.setpgrp()

        def stop(*_):
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            os.killpg(0, signal.SIGTERM)
            raise SystemExit(130)                 # and the temporary files are removed on the way out
        signal.signal(signal.SIGTERM, stop)
    try:
        tell("done", **run(a))
        return 0
    except (InstallError, BuildError) as e:
        tell("error", message=str(e))
    except OSError as e:
        tell("error", message=f"{e.strerror or e}: {e.filename}" if e.filename else str(e))
    except Exception as e:                        # the window shows this instead of stopping without a word
        import traceback
        traceback.print_exc()
        tell("error", message=f"Something unexpected went wrong ({type(e).__name__}: {e}). The log has the details")
    return 1
