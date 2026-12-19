import hashlib
import io
import random
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

from bfmeport.app import explain
from bfmeport.convert import Checked, batches, find_games, steps
from bfmeport.errors import InstallError
from bfmeport.ipa import BLOCK, Ipa, TooLarge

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


class Plan(unittest.TestCase):
    def test_batches_hold_one_folder_and_split_large_ones(self):
        files = [{"dst": n, "size": s} for n, s in (("a/1", 300_000_000), ("b/1", 5), ("a/2", 300_000_000), ("b/2", 5))]
        self.assertEqual([[f["dst"] for f in b] for b in batches(files)], [["a/1"], ["a/2"], ["b/1", "b/2"]])

    def test_every_goal_has_its_steps(self):
        self.assertIn("install", [s["id"] for s in steps("iphone")])
        self.assertNotIn("engine-ios", [s["id"] for s in steps("mac")])

    def test_apples_messages_become_advice(self):
        self.assertIn("Settings > Accounts", explain("x\nerror: No Account for Team \"ABC\"."))
        self.assertIn("Unlock", explain("ERROR: Unable to launch because the device was not, or could not be, unlocked."))
        self.assertIn("it broke", explain("a\nerror: it broke\nb"))


if __name__ == "__main__":
    unittest.main()
