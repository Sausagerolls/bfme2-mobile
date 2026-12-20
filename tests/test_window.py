import asyncio
import io
import unittest
from pathlib import Path
from unittest import mock

from bfmeport import window
from bfmeport.errors import BuildError
from bfmeport.iphone_files import FOLDER, latest, our_app, send

ANDROID = {"id": "S1", "state": "device", "name": "Samsung S23", "system": "15", "api": 35, "arm64": True, "free": 20 * window.GB, "installed": False}
IPHONE = {"id": "I1", "state": "device", "name": "iPhone", "system": "26.1", "free": 20 * window.GB, "app": "a.b", "developer_mode": True}


def missing(needs):
    return [n["title"] for n in needs if n["state"] == window.MISSING]


class Needs(unittest.TestCase):
    def test_android(self):
        def ask(**change):
            return missing(window.android_needs(True, {**ANDROID, **change}))
        self.assertEqual(ask(), [])
        self.assertEqual(ask(state="unauthorized"), ["Allow this PC"])
        self.assertEqual(ask(api=27), ["A newer Android"])
        self.assertEqual(ask(free=window.GB), ["Free space on Samsung S23"])
        self.assertEqual(ask(free=window.GB, installed=True), [])
        self.assertEqual(missing(window.android_needs(True, None)), ["Your Android phone"])
        self.assertEqual(window.android_needs(False, None)[0]["action"], "licence")

    def test_iphone(self):
        def ask(**change):
            return missing(window.iphone_needs({**IPHONE, **change}))
        self.assertEqual(ask(), [])
        self.assertEqual(ask(developer_mode=False), [])
        self.assertEqual(ask(app=""), ["1. Get the app", "2. Put it on the device"])
        self.assertEqual(ask(state="untrusted"), ["Trust this PC"])
        self.assertEqual(ask(system="15.8"), ["A newer iOS"])
        self.assertEqual(window.iphone_needs(None, "no driver")[0]["action"], "itunes")
        today = window.date(2027, 1, 10)
        renewal = window.iphone_needs({**IPHONE, "until": "2027-01-12"}, today=today)[-1]
        self.assertEqual((renewal["title"], renewal["state"]), ("Renewal", window.ADVICE))
        self.assertIn("exactly a.b", renewal["detail"])
        self.assertEqual(missing(window.iphone_needs({**IPHONE, "until": "2027-01-09"}, today=today)), ["Renew the app"])

    def test_the_command_and_its_answer(self):
        self.assertEqual(window.command("iphone", ["C:/a b", "D:/c"], "I1")[3:], ["convert", "--to", "iphone-files", "--device", "I1", "--source", "C:/a b", "--source", "D:/c"])
        self.assertEqual(window.last_json('downloading x\n[\n  {\n    "name": "[odd]"\n  }\n]'), [{"name": "[odd]"}])
        with self.assertRaises(ValueError):
            window.last_json("error: no")


class FakeAfc:
    def __init__(self, keep=True):
        self.files, self.folders, self.open, self.keep = {}, {FOLDER}, {}, keep

    async def exists(self, p):
        return p in self.files or p in self.folders

    async def makedirs(self, p):
        path = Path(p)
        self.folders |= {p, *(x.as_posix() for x in path.parents)}

    async def listdir(self, p):
        return sorted({x[len(p) + 1:].split("/")[0] for x in (*self.files, *self.folders) if x.startswith(p + "/")})

    async def stat(self, p):
        return {"st_ifmt": "S_IFDIR" if p in self.folders else "S_IFREG", "st_size": len(self.files.get(p, b""))}

    async def fopen(self, p, _mode):
        self.open[len(self.open)] = p
        self.files[p] = b""
        return len(self.open) - 1

    async def fwrite(self, handle, data):
        if self.keep:
            self.files[self.open[handle]] += data

    async def fclose(self, handle):
        pass


class IPhone(unittest.TestCase):
    FILES = [{"dst": n, "size": len(d), "data": d} for n, d in (("bfme2/ini.big", b"one"), ("rotwk/data/a b.big", b"twelve"), ("videos/intro.vp6", b"film"))]

    def send(self, afc):
        sent = []
        return asyncio.run(send(afc, self.FILES, lambda f: io.BytesIO(f["data"]), sent.append)), sum(sent)

    def test_only_missing_files_are_sent(self):
        afc = FakeAfc()
        self.assertEqual(self.send(afc), (3, 13))
        self.assertEqual(afc.files[FOLDER + "/rotwk/data/a b.big"], b"twelve")
        afc.files[FOLDER + "/videos/intro.vp6"] = b"hal"
        self.assertEqual(self.send(afc), (1, 4))

    def test_lost_files_are_noticed(self):
        with self.assertRaisesRegex(BuildError, "3 game files did not reach"):
            self.send(FakeAfc(keep=False))

    def test_the_app_is_found_whatever_its_identifier(self):
        ours = {"CFBundleDisplayName": "BFME II", "CFBundleExecutable": "bfme"}
        self.assertEqual(our_app({"x.y": {"CFBundleDisplayName": "Mail"}, "org.bfmeport.phone.TEAM": ours}), "org.bfmeport.phone.TEAM")
        self.assertEqual(our_app({}), "")

    def test_the_apps_own_profile_gives_its_date(self):
        from datetime import datetime
        def profile(app, day):
            return {"Entitlements": {"application-identifier": "TEAM." + app}, "ExpirationDate": datetime(2027, 1, day)}
        self.assertEqual(latest([profile("*", 30), profile("a.b", 3), profile("a.b", 9), profile("a.bc", 20)], "a.b"), "2027-01-09")
        self.assertEqual(latest([profile("*", 30)], "a.b"), "")


if __name__ == "__main__":
    unittest.main()


class Settled(unittest.TestCase):
    def test_a_busy_folder_is_tried_again_on_windows(self):
        from bfmeport import tools
        calls = []

        def move():
            calls.append(1)
            if len(calls) < 3:
                raise PermissionError("in use")
            return "moved"
        with mock.patch.object(tools, "WINDOWS", True), mock.patch.object(tools.time, "sleep"):
            self.assertEqual(tools.settled(move), "moved")
        self.assertEqual(len(calls), 3)
        with mock.patch.object(tools, "WINDOWS", False), self.assertRaises(PermissionError):
            tools.settled(lambda: (_ for _ in ()).throw(PermissionError("in use")))
