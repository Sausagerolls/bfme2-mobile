import hashlib
import tarfile
import tempfile
import unittest
from pathlib import Path

from bfmeport.bundle import bundle
from bfmeport.errors import InstallError
from bfmeport.phone import prepare
from tests.test_big import make_big


class PhoneTests(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dir = Path(t.name)
        self.game, self.out = self.dir / "game", self.dir / "out"
        (self.game / "apt").mkdir(parents=True)
        self.data = make_big({"a.ini": b"hello"})
        (self.game / "ini.big").write_bytes(self.data)          # disk case differs from the policy's
        (self.game / "apt/Menu.big").write_bytes(self.data)
        (self.game / "intro.vp6").write_bytes(b"movie")
        (self.game / "game.dat").write_bytes(b"MZ")
        self.policy = {"excluded": {"archives": [{"path": "hd.big"}]}, "archives": [
            {"path": p, "size": len(self.data), "md5": hashlib.md5(self.data).hexdigest()} for p in ("INI.big", "apt/Menu.big")]}

    def run_it(self, **k):
        return prepare({"bfme2": self.game}, self.out, policies={"bfme2": self.policy}, **k)

    def test_copies_only_what_is_needed_with_engine_names(self):
        self.assertEqual(self.run_it()["copied"], 3)
        got = sorted(p.relative_to(self.out).as_posix() for p in self.out.rglob("*") if p.is_file())
        self.assertEqual(got, ["bfme2/INI.big", "bfme2/apt/Menu.big", "bfme2/intro.vp6", "prepared.json"])

    def test_bundle_holds_every_file_and_notices_damage(self):
        self.out = self.dir / "work/phone"
        self.run_it()
        r = bundle(self.dir / "work")
        with tarfile.open(r["file"]) as t:
            self.assertEqual(t.getnames(), ["game/bfme2/INI.big", "game/bfme2/apt/Menu.big", "game/bfme2/intro.vp6"])
        (self.out / "bfme2/intro.vp6").write_bytes(b"MOVIE")
        with self.assertRaisesRegex(InstallError, "changed"):
            bundle(self.dir / "work")

    def test_resumes(self):
        self.run_it()
        self.assertEqual(self.run_it()["copied"], 0)
        (self.out / "bfme2/INI.big").unlink()
        self.assertEqual(self.run_it()["copied"], 1)

    def test_same_size_modification_is_refused_and_leaves_nothing(self):
        (self.game / "ini.big").write_bytes(self.data[:-1] + b"X")
        with self.assertRaisesRegex(InstallError, "modified"):
            self.run_it()
        self.assertEqual([p.name for p in (self.out / "bfme2").rglob("*") if p.is_file()], [])

    def test_missing_wrong_version_and_mods(self):
        (self.game / "ini.big").unlink()
        (self.game / "apt/Menu.big").write_bytes(b"short")
        (self.game / "mymod.big").write_bytes(b"x")
        (self.game / "hd.big").write_bytes(b"known extra, ignored")
        with self.assertRaises(InstallError) as e:
            self.run_it()
        for word in ("INI.big is missing", "Menu.big is a different version", "mymod.big is not part"):
            self.assertIn(word, str(e.exception))
        self.assertNotIn("hd.big", str(e.exception))
        self.assertFalse(self.out.exists())

    def test_dry_run_writes_nothing(self):
        self.run_it(dry_run=True)
        self.assertFalse(self.out.exists())

    def test_output_must_be_separate(self):
        for out in (self.game, self.game / "x", self.dir):
            with self.assertRaisesRegex(InstallError, "separate"):
                prepare({"bfme2": self.game}, out, policies={"bfme2": self.policy})


if __name__ == "__main__":
    unittest.main()
