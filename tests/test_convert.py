import hashlib
import io
import random
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

from bfmeport import install_android
from bfmeport.app import explain
from bfmeport.convert import Checked, batches, empty_ipa, find_games, give_files_to_renewal, give_to_renewal, steps, to_android
from bfmeport.errors import BuildError, InstallError
from bfmeport.ipa import BLOCK, Ipa, TooLarge
from bfmeport.phone import POLICIES as POLICY_COPY, load_policy, on_disk, plan_files

INI, RINI, VIDEO = b"one" * 50, b"two" * 70, b"film" * 9


def archive(path, data):
    return {"path": path, "size": len(data), "md5": hashlib.md5(data).hexdigest()}


POLICIES = {"bfme2": {"archives": [archive("ini.big", INI)], "excluded": []}, "rotwk": {"archives": [archive("INI.big", RINI)], "excluded": []}}


class Files(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def write(self, name, data):
        p = self.root / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(data)

    def games(self, one="The Battle for Middle-earth II", two="Rise of the Witch-king"):
        self.write(f"EA/{one}/INI.BIG", INI)
        self.write(f"EA/{one}/data/movies/Intro.vp6", VIDEO)
        self.write(f"EA/{two}/ini.big", RINI)
        self.write(f"EA/{two}/gi.dat", b"names")
        self.write(f"EA/{two}/data/movies/intro.vp6", VIDEO)
        self.write(f"EA/{two}/._ini.big", b"a note from macOS")

    def test_installed_folders_are_recognised_whatever_their_names(self):
        self.games()
        files = find_games(self.root, POLICIES)
        self.assertEqual(sorted(f["dst"] for f in files), ["bfme2/ini.big", "rotwk/INI.big", "rotwk/gi.dat", "videos/intro.vp6"])
        self.assertEqual([f["src"].read_bytes() for f in files if f["dst"] == "rotwk/INI.big"], [RINI])

    def test_a_bundle_gives_the_same_files(self):
        self.games("bfme2", "rotwk")
        tar = self.root / "b.tar"
        with tarfile.open(tar, "w") as t:
            t.add(self.root / "EA", "game")
        files = find_games(tar, POLICIES)
        self.assertEqual(sorted(f["dst"] for f in files), ["bfme2/ini.big", "rotwk/INI.big", "rotwk/gi.dat", "videos/intro.vp6"])
        source = Checked(next(f for f in files if f["dst"] == "bfme2/ini.big"))
        self.assertEqual(source.read(1 << 20), INI)
        self.assertEqual(source.read(1 << 20), b"")

    def test_missing_games_and_damaged_files_are_reported(self):
        with self.assertRaisesRegex(InstallError, "Witch-king 2.01 was not found"):
            find_games(self.root, POLICIES)
        self.games()
        files = find_games(self.root, POLICIES)
        self.write("EA/The Battle for Middle-earth II/INI.BIG", INI[::-1])
        source = Checked(files[0])
        source.read(1 << 20)
        with self.assertRaisesRegex(InstallError, "damaged"):
            source.read(1 << 20)


class Languages(unittest.TestCase):
    """Non-English installs swap lang/English*.big for their own, as OpenBFME does."""
    POLICY = {"game": "bfme2", "patch": "1.06", "excluded": {"archives": []}, "archives": [
        {"path": "ini.big", "md5": "a", "size": 3, "language": "ALL"},
        {"path": "lang/english.big", "md5": "b", "size": 4, "language": "EN"},
        {"path": "lang/englishaudio.big", "md5": "c", "size": 5, "language": "EN NL"},
        {"path": "lang/englishpatch105.big", "md5": "d", "size": 6, "language": "EN"}],
        "languages": {"german": [{"path": "lang/German.big", "md5": "g", "size": 7}, {"path": "lang/GermanAudio.big", "md5": "h", "size": 8},
                                 {"path": "lang/germanpatch105.big", "md5": "i", "size": 9}]}}

    def plan(self, files: dict):
        root = Path(tempfile.mkdtemp())
        for name, size in {"ini.big": 3, "gi.dat": 1, **files}.items():
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_bytes(b"x" * size)
        return plan_files("bfme2", on_disk(root), self.POLICY)

    def test_english_is_unchanged(self):
        files, problems = self.plan({"lang/english.big": 4, "lang/englishaudio.big": 5, "lang/englishpatch105.big": 6})
        self.assertEqual(problems, [])
        self.assertEqual(sorted(f["md5"] for f in files if f["md5"]), ["a", "b", "c", "d"])

    def test_a_known_language_is_pinned(self):
        files, problems = self.plan({"lang/german.big": 7, "lang/germanaudio.big": 8, "lang/germanpatch105.big": 9})
        self.assertEqual(problems, [])
        self.assertEqual(sorted(f["md5"] for f in files if f["md5"]), ["a", "g", "h", "i"])
        self.assertIn("bfme2/lang/germanaudio.big", [f["dst"] for f in files])   # the English entry's case style

    def test_a_wrong_size_is_still_found(self):
        _, problems = self.plan({"lang/german.big": 70, "lang/germanaudio.big": 8, "lang/germanpatch105.big": 9})
        self.assertEqual(len(problems), 1)
        self.assertIn("(German)", problems[0])

    def test_shared_speech_and_unknown_languages(self):
        files, problems = self.plan({"lang/dutch.big": 2, "lang/englishaudio.big": 5, "lang/dutchpatch105.big": 2})
        self.assertEqual(problems, [])
        md5 = {f["dst"]: f["md5"] for f in files}
        self.assertEqual(md5["bfme2/lang/englishaudio.big"], "c")
        self.assertIsNone(md5["bfme2/lang/dutch.big"])

    def test_missing_shared_speech_is_named(self):
        policy = {**self.POLICY, "languages": {"dutch": [{"path": "lang/Dutch.big", "md5": "j", "size": 2}]}}
        root = Path(tempfile.mkdtemp())
        for name in ("ini.big", "gi.dat", "lang/dutch.big", "lang/dutchpatch105.big"):
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_bytes(b"x" * {"ini.big": 3}.get(name, 2))
        _, problems = plan_files("bfme2", on_disk(root), policy)
        self.assertEqual(problems, ["The Battle for Middle-earth II 1.06 (Dutch): lang/englishaudio.big is missing"])

    def test_the_real_lists_are_the_engines(self):
        """bfmeport/retail-archives is a copy of OpenBFME's lists at the pinned commit."""
        engine = Path(__file__).resolve().parent.parent / "openbfme/engine/data/retail-archives"
        if not engine.is_dir():
            self.skipTest("no OpenBFME checkout")
        for f in engine.glob("*.json"):
            # a Windows checkout may have CRLF line endings
            self.assertEqual((POLICY_COPY / f.name).read_bytes().replace(b"\r\n", b"\n"), f.read_bytes().replace(b"\r\n", b"\n"), f.name)
        self.assertIn("german", load_policy("rotwk")["languages"])


class Archive(unittest.TestCase):
    def test_the_ipa_is_an_ordinary_zip(self):
        noise = random.Random(1).randbytes(BLOCK + 12345) if hasattr(random.Random, "randbytes") else b"x" * BLOCK
        contents = {"Payload/a.app/a": b"", "Payload/a.app/game/ü.big": noise, "Payload/a.app/b": b"abc" * BLOCK}
        with tempfile.TemporaryDirectory() as t:
            path = Path(t) / "x.ipa"
            with Ipa(path) as ipa:
                for name, data in contents.items():
                    ipa.add(name, io.BytesIO(data), 0o755)
            with zipfile.ZipFile(path) as z:
                self.assertIsNone(z.testzip())
                self.assertEqual({i.filename: z.read(i) for i in z.infolist()}, contents)
                self.assertEqual({(i.external_attr >> 16) & 0o777 for i in z.infolist()}, {0o755})

    def test_it_stops_before_the_size_altstore_cannot_open(self):
        with tempfile.TemporaryDirectory() as t, self.assertRaises(TooLarge):
            with Ipa(Path(t) / "x.ipa", limit=1000) as ipa:
                ipa.add("a", io.BytesIO(random.Random(2).randbytes(5000)))


@unittest.skipUnless(sys.platform == "darwin", "the stand-in is written for a Mac")
class FakePhone(unittest.TestCase):
    """A stand-in for adb, which keeps the 'phone' in a folder."""

    ADB = """#!/bin/sh
[ "$1" = devices ] && { printf 'List of devices attached\\nS1\\tdevice\\nS2\\tunauthorized\\n'; exit 0; }
shift 2
case "$1 $2" in
  "install -r") [ -f "$PHONE/other" ] && { echo 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures]' >&2; exit 1; }; exit 0;;
  "push "*) [ -f "$PHONE/lossy" ] && : > "$PHONE/drop" || cp "$2" "$PHONE/drop";;
  *getprop*) printf 'samsung\\nSM-S911B\\n15\\n35\\narm64-v8a\\n/dev/x 100 50 20000000 1%% /data\\npackage:/a.apk\\n';;
  *"df -k"*) echo "/dev/x 100 50 $(cat "$PHONE/free") 1% /data";;
  *"find ."*) cd "$PHONE/files/game" 2>/dev/null && find . -type f -exec stat -f '%z %N' {} +; exit 0;;
  *mkdir*) cd "$PHONE" && eval "$(echo "$2" | sed 's/run-as [^ ]*//')";;
  *" cp "*) f=$(echo "$2" | sed "s/.*'\\(.*\\)'.*/\\1/"); cp "$PHONE/drop" "$PHONE/$f";;
esac
"""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        (self.root / "free").write_text("20000000")
        tool = self.root / "adb"
        tool.write_text(self.ADB)
        tool.chmod(0o755)
        for p in (mock.patch.object(install_android, "adb", lambda: tool), mock.patch.dict("os.environ", PHONE=str(self.root)),
                  mock.patch("bfmeport.app.build_android", lambda out: {"apk": "x.apk"})):
            p.start()
            self.addCleanup(p.stop)
        self.files = []
        for name, data in (("bfme2/ini.big", INI), ("rotwk/data/a b.big", RINI), ("videos/intro.vp6", VIDEO)):
            src = self.root / str(len(self.files))
            src.write_bytes(data)
            self.files.append({"src": src, "dst": name, "size": len(data), "md5": hashlib.md5(data).hexdigest(), "loose": False})

    def test_phones_are_described(self):
        ready, waiting = install_android.phones()
        self.assertEqual((ready["name"], ready["api"], ready["arm64"], ready["installed"]), ("Samsung SM-S911B", 35, True, True))
        self.assertEqual(ready["free"], 20000000 * 1024)
        self.assertEqual(waiting["state"], "unauthorized")

    def test_only_missing_files_are_sent(self):
        self.assertEqual(to_android(self.files, self.root, "S1")["copied"], 3)
        self.assertEqual((self.root / "files/game/rotwk/data/a b.big").read_bytes(), RINI)
        (self.root / "files/game/videos/intro.vp6").write_bytes(b"half")
        self.assertEqual(to_android(self.files, self.root, "S1")["copied"], 1)

    def test_problems_are_explained(self):
        (self.root / "free").write_text("10")
        with self.assertRaisesRegex(BuildError, "GB free"):
            to_android(self.files, self.root, "S1")
        (self.root / "free").write_text("20000000")
        (self.root / "lossy").touch()
        with self.assertRaisesRegex(BuildError, "3 game files did not reach"):
            to_android(self.files, self.root, "S1")
        (self.root / "other").touch()
        with self.assertRaisesRegex(BuildError, "another computer"):
            to_android(self.files, self.root, "S1")


class EmptyApp(unittest.TestCase):
    def test_the_app_is_packed_and_game_files_are_refused(self):
        with tempfile.TemporaryDirectory() as t:
            app = Path(t) / "bfme.app"
            (app / "Frameworks").mkdir(parents=True)
            (app / "bfme").write_bytes(b"program")
            (app / "bfme").chmod(0o755)
            with mock.patch("bfmeport.convert.build_ios_app", lambda out, bundle="": app):
                with zipfile.ZipFile(empty_ipa(Path(t))["ipa"]) as z:
                    self.assertEqual(z.namelist(), ["Payload/bfme.app/bfme"])
                (app / "INI.big").write_bytes(INI)
                with self.assertRaisesRegex(BuildError, "game file in the app"):
                    empty_ipa(Path(t))


class Renewal(unittest.TestCase):
    @unittest.skipIf(sys.platform == "win32", "Renewal and iPhone installs need a Mac")
    def test_a_failure_does_not_stop_the_install(self):
        with tempfile.TemporaryDirectory() as t:
            tool = Path(t) / "renewal.py"
            self.assertFalse(give_to_renewal(Path("x.app"), tool))              # not installed
            for code in (0, 1):
                tool.write_text(f'#!/bin/sh\n[ "$1 $2" = "add x.app" ] || exit 2\nexit {code}\n')
                tool.chmod(0o755)
                with mock.patch("sys.stdout", open(Path(t) / "log", "w")):
                    self.assertEqual(give_to_renewal(Path("x.app"), tool), code == 0)

    @unittest.skipIf(sys.platform == "win32", "Renewal and iPhone installs need a Mac")
    def test_the_game_files_are_listed_with_their_place_on_the_phone(self):
        with tempfile.TemporaryDirectory() as t:
            tool, got = Path(t) / "renewal.py", Path(t) / "got"
            files = [{"src": Path("/games/BFME é/INI.big"), "dst": "bfme2/ini.big"}]
            self.assertFalse(give_files_to_renewal(files, "a.b", tool))         # not installed
            tool.write_text(f'#!/bin/sh\n[ "$*" = "files a.b --list" ] && cat > "{got}"\n')
            tool.chmod(0o755)
            with mock.patch("sys.stdout", open(Path(t) / "log", "w")):
                self.assertTrue(give_files_to_renewal(files, "a.b", tool))
            self.assertEqual(got.read_text(encoding="utf-8"), "/games/BFME é/INI.big\tgame/bfme2/ini.big\n")


class Plan(unittest.TestCase):
    def test_batches_hold_one_folder_and_split_large_ones(self):
        files = [{"dst": n, "size": s} for n, s in (("a/1", 300_000_000), ("b/1", 5), ("a/2", 300_000_000), ("b/2", 5))]
        self.assertEqual([[f["dst"] for f in b] for b in batches(files)], [["a/1"], ["a/2"], ["b/1", "b/2"]])

    def test_every_goal_has_its_steps(self):
        self.assertEqual([s["id"] for s in steps("iphone")][-3:], ["games", "finish", "kit"])
        self.assertNotIn("engine-ios", [s["id"] for s in steps("mac")])
        android = [s["id"] for s in steps("android")]
        self.assertEqual(android, ["check", "tools", "android-tools", "engine-own", "engine-android", "app", "install", "games", "finish"])

    def test_apples_messages_become_advice(self):
        self.assertIn("Settings > Accounts", explain("x\nerror: No Account for Team \"ABC\"."))
        self.assertIn("Unlock", explain("ERROR: Unable to launch because the device was not, or could not be, unlocked."))
        self.assertIn("it broke", explain("a\nerror: it broke\nb"))


if __name__ == "__main__":
    unittest.main()
