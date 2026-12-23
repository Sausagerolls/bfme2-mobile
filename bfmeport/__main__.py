import argparse
import json
import sys
from pathlib import Path

from .errors import BuildError, InstallError


def games(a) -> dict[str, Path]:
    from .phone import GAMES, find
    roots = {"bfme2": a.game or find("bfme2"), "rotwk": a.rotwk or find("rotwk")}
    for game, root in roots.items():
        if root is None:
            raise InstallError(f"{GAMES[game][0]} was not found; pass --game and --rotwk")
    return roots


def main() -> int:
    ap = argparse.ArgumentParser(prog="bfmeport", description="Run your own copy of BFME2 and Rise of the Witch-king on a phone.")
    sub = ap.add_subparsers(dest="command", required=True)
    sub.add_parser("setup", help="fetch OpenBFME, Godot and its export templates")
    p = sub.add_parser("phone", help="check your games and prepare their files for a phone")
    p.add_argument("--dry-run", action="store_true", help="check without copying")
    t = sub.add_parser("touchtest", help="play a skirmish on this PC with simulated touches (Windows)")
    t.add_argument("--menus", action="store_true", help="begin at the main menu and use every on-screen button")
    t.add_argument("--size", default="1600x720", help="window size, such as 1024x768 for a tablet's shape")
    for x in (p, t):
        x.add_argument("--game", type=Path, help="BFME2 folder")
        x.add_argument("--rotwk", type=Path, help="Rise of the Witch-king folder")
    e = sub.add_parser("engine", help="build the engine library")
    e.add_argument("target", choices=("ios", "macos", "android", "android-emulator", "windows"))
    b = sub.add_parser("app", help="make the Android app, the Xcode project, or an unsigned .ipa without game files")
    b.add_argument("target", choices=("ios", "ipa", "android", "android-emulator"))
    b.add_argument("--play", action="store_true", help="Android: an app that tests itself instead of waiting for you")
    b.add_argument("--team", default="", help="iOS: your Apple Team ID")
    b.add_argument("--bundle-id", default="org.bfmeport.phone", help="iOS: must be unique to you")
    i = sub.add_parser("install", help="put the app and your game files on your Android phone by USB")
    i.add_argument("--device", help="which phone, if several are connected")
    i.add_argument("--apk", type=Path, help=argparse.SUPPRESS)
    m = sub.add_parser("bundle", help="pack the prepared game files into one file to move to a Mac")
    for x in (p, t, e, b, i, m):
        x.add_argument("--out", type=Path, default=Path("out"))
    c = sub.add_parser("convert", help="make a finished Mac app, iPhone app, Android app or .ipa, game files included (used by the Mac converter)")
    c.add_argument("--to", choices=("iphone", "android", "ipa", "mac", "iphone-files", "check"), required=True, help="iphone-files: only copy the game into an app that is already on the iPhone; check: only look at the game files")
    c.add_argument("--source", type=Path, action="append", required=True, help="the folder with both games, or bfme-game-files.tar; or give each game's folder")
    c.add_argument("--dest", type=Path, help="ipa, mac: the folder to write to")
    c.add_argument("--device", default="", help="iphone, android: its identifier")
    c.add_argument("--team", default="", help="iphone: your Apple Team ID")
    c.add_argument("--bundle-id", default="", help="iphone: the app's identifier; one is made from your team if left out")
    c.add_argument("--renewal", action=argparse.BooleanOptionalAction, help="iphone: give Renewal (github.com/Sausagerolls/renewal) a copy, so the app does not expire; the default if it is installed")
    c.add_argument("--out", type=Path, default=Path("out"))
    n = sub.add_parser("android-phones", help="list the Android phones connected by USB (used by the converter)")
    n.add_argument("--get", action="store_true", help="first fetch Android's adb from Google, whose licence you accept by using it")
    sub.add_parser("iphones", help="list the connected iPhones and whether the app is on them (used by the Windows converter)")
    a = ap.parse_args()
    if a.command == "convert":
        from .convert import main as convert
        return convert(a)
    log = lambda s: print(s, file=sys.stderr)
    try:
        if a.command == "android-phones":
            from .install_android import phones
            from .tools import adb_only, fetch_tools
            if a.get:
                fetch_tools(adb_only())
            r = phones()
        elif a.command == "iphones":
            from .iphone_files import phones
            r = phones()
        elif a.command == "setup":
            from .tools import setup
            r = setup()
        elif a.command == "phone":
            from .phone import prepare
            r = prepare(games(a), a.out / "phone", a.dry_run, log=log)
        elif a.command == "bundle":
            from .bundle import bundle
            r = bundle(a.out)
        elif a.command == "engine":
            from .engine import build_engine
            r = build_engine(a.target, a.out)
        elif a.command == "app":
            from .app import build_android, build_ios
            from .convert import empty_ipa
            r = empty_ipa(a.out) if a.target == "ipa" else build_android(a.out, a.target != "android", a.play) if a.target != "ios" else build_ios(a.out, a.team, a.bundle_id)
        elif a.command == "install":
            from .install_android import install
            r = install(a.out, a.device, a.apk)
        else:
            from .app import touch_test
            g = games(a)
            r = touch_test(a.out, g["bfme2"], g["rotwk"], a.size, a.menus)
    except (InstallError, BuildError, OSError, ValueError) as err:
        print(f"error: {err}", file=sys.stderr)
        return 1
    print(json.dumps(r, indent=2))
    return 0


sys.exit(main())
