"""Opens the Windows converter's window with made-up phones and photographs every page: python tests/window_pictures.py <folder>"""
import json
import sys
import tempfile
import tkinter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from bfmeport import window  # noqa: E402
from tests.test_window import ANDROID, IPHONE  # noqa: E402

PLAN = [{"id": "check", "title": "Check your game files"}, {"id": "engine-android", "title": "Build the engine for Android"}, {"id": "games", "title": "Copy the game to your phone"}]


def main(folder: Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    if sys.platform == "win32":                                   # as the converter does, so pictures match the screen
        import ctypes
        ctypes.windll.shcore.SetProcessDpiAwareness(1)
    problems = []
    tkinter.Tk.report_callback_exception = lambda self, *e: problems.append(e)
    window.Window.look = lambda self: None                        # no real phones
    root = tkinter.Tk()
    work = Path(tempfile.mkdtemp())
    (work / "phone").mkdir()
    (work / "phone/icon.png").write_bytes((window.PROJECT / "phone/icon.png").read_bytes())
    w = window.Window(root, work)
    root.attributes("-topmost", True)

    def shot(name: str) -> None:
        for _ in range(5):
            root.update()
            root.after(60)
        try:
            from PIL import ImageGrab
            x, y = root.winfo_rootx(), root.winfo_rooty()
            ImageGrab.grab((x, y, x + root.winfo_width(), y + root.winfo_height())).save(folder / f"{name}.png")
        except ImportError:
            print("no pictures without Pillow")

    def state(goal: str, phones: list, accepted: bool = True) -> None:
        w.goal.set(goal)
        w.settings["android_licence"], w.phones, w.needs = accepted, phones, []
        w.judge()

    w.sources = []
    state("android", [], accepted=False)
    shot("1-android-first")
    w.sources = [r"C:\Program Files (x86)\Electronic Arts\The Battle for Middle-earth II", r"C:\Program Files (x86)\Electronic Arts\The Rise of the Witch-king"]
    state("android", [])
    shot("2-android-no-phone")
    state("android", [ANDROID, {**ANDROID, "id": "S2", "name": "Pixel 9"}])
    shot("3-android-ready")
    state("iphone", [{**IPHONE, "app": ""}])
    shot("4-iphone-no-app")
    state("iphone", [{**IPHONE, "developer_mode": False, "until": "2026-12-27"}])
    shot("5-iphone-ready")
    if any(n["state"] == window.MISSING for n in w.needs) or not w.ready():
        problems.append("a ready iPhone is not accepted")
    w.show_working()
    for event in ({"event": "plan", "steps": PLAN}, {"event": "step", "id": "check"}, {"event": "step", "id": "engine-android"}):
        w.read("@@" + json.dumps(event))
    w.read("[700/1973] Building CXX object a.o")
    shot("6-working")
    w.read("@@" + json.dumps({"event": "error", "message": "The phone needs 8.3 GB free, and has 2.0 GB"}))
    shot("7-failed")
    w.show_finished({"opened": True})
    shot("8-finished")
    w.again()
    root.update()
    root.destroy()
    problems += big_text(folder)
    if problems:
        sys.exit(f"problems: {problems}")
    print("every page opened")


def big_text(folder: Path) -> list:
    """At 225% text scaling (a 4K screen) the Install button must still be on screen."""
    root = tkinter.Tk()
    root.tk.call("tk", "scaling", 3.0)                           # 216 dots per inch
    work = Path(tempfile.mkdtemp())
    (work / "phone").mkdir()
    w = window.Window(root, work)
    root.attributes("-topmost", True)
    w.sources = [r"C:\BFME2", r"C:\RotWK"]
    w.goal.set("android")
    w.settings["android_licence"], w.phones, w.needs = True, [ANDROID], []
    w.judge()
    for _ in range(5):
        root.update()
        root.after(60)
    try:
        from PIL import ImageGrab
        x, y = root.winfo_rootx(), root.winfo_rooty()
        ImageGrab.grab((x, y, x + root.winfo_width(), y + root.winfo_height())).save(folder / "9-big-text.png")
    except ImportError:
        pass
    right = w.go.winfo_x() + w.go.winfo_width() + w.go.master.winfo_x()
    bottom = w.go.winfo_y() + w.go.winfo_height() + w.go.master.winfo_y()
    seen = w.go.winfo_ismapped() and w.go.winfo_width() > 1 and right <= root.winfo_width() and bottom <= root.winfo_height()
    size = (root.winfo_width(), root.winfo_height())
    root.destroy()
    return [] if seen else [f"at 225% the button is off the window {size}"]


main(Path(sys.argv[1]))
