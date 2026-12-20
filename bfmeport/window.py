"""BFME Converter for Windows: checks the PC and the phone, then runs `python -m bfmeport convert` and shows how it goes.

The Mac has its own window, in converter/."""
from __future__ import annotations

import ctypes
import json
import os
import platform
import queue
import re
import shutil
import subprocess
import sys
import threading
import webbrowser
from datetime import date
from pathlib import Path

PROJECT = Path(__file__).resolve().parent.parent
REPO = "https://github.com/Sausagerolls/bfme2-mobile"
GB = 1_000_000_000
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
OK, MISSING, ADVICE = "ok", "missing", "advice"
GOALS = {
    "android": ("Play on my Android phone", "Builds the game on this PC and installs it by cable. Free, and no account is needed."),
    "iphone": ("Play on my iPhone or iPad", "Helps you get the app onto the device, then copies the game by cable. A free Apple Account is enough."),
}


# ---- what is needed: no window here, so it can be tested ------------------------------------------------------------------

def need(title: str, detail: str, state: str = MISSING, button: str = "", action: str = "") -> dict:
    return {"title": title, "detail": detail, "state": state, "button": button, "action": action}


def android_needs(accepted: bool, phone: dict | None, problem: str = "", getting: bool = False) -> list[dict]:
    tools = "Google's Android tools"
    if not accepted:
        return [need(tools, "Free, fetched by this converter: with the build, about 9 GB in its own folder. Google asks you to accept its licence first.", button="Review…", action="licence")]
    if getting:
        return [need(tools, "Fetching the part that finds your phone…")]
    if problem:
        return [need(tools, problem, button="Try Again", action="retry")]
    out = [need(tools, "Licence accepted. What is missing is downloaded during the conversion.", OK)]
    if phone is None:
        return out + [need("Your Android phone", "1. On the phone, open Settings > About phone and tap Build number seven times (on a Samsung it is under Software information).\n"
                           "2. In the new Developer options, turn on USB debugging.\n3. Plug the phone in with a cable that carries data. It appears here by itself.\n"
                           "If it does not, Windows may need the phone maker's USB driver.", button="USB drivers", action="drivers")]
    if phone["state"] == "unauthorized":
        return out + [need("Allow this PC", "Unlock the phone and accept “Allow USB debugging?”. If it does not ask, unplug it and plug it in again.")]
    if phone["state"] != "device":
        return out + [need("The phone is not answering", "Unplug it, unlock it and plug it in again.")]
    if not phone["arm64"]:
        return out + [need("A 64-bit phone", f"{phone['name']} has a processor the game cannot use.")]
    if phone["api"] < 28:
        return out + [need("A newer Android", f"{phone['name']} has Android {phone['system']}. The game needs Android 9 or later.")]
    if not phone["installed"] and phone["free"] < 10 * GB:
        return out + [need(f"Free space on {phone['name']}", f"The game needs 10 GB and there is {phone['free'] // GB} GB. Free some space on the phone first.")]
    return out + [need(phone["name"], f"Android {phone['system']}, ready", OK)]


def iphone_needs(phone: dict | None, problem: str = "", today: date | None = None) -> list[dict]:
    if problem:
        return [need("Apple's device driver", problem, button="Get iTunes", action="itunes")]
    out = [need("Apple's device driver", "Installed", OK)]
    if phone is None:
        return out + [need("Your iPhone or iPad", "Plug it in with a cable, unlock it and tap Trust. It appears here by itself.")]
    if phone["state"] == "locked":
        return out + [need("Unlock the device", "It must be unlocked the first time it meets this PC.")]
    if phone["state"] != "device":
        return out + [need("Trust this PC", "Unlock the device and tap Trust. If it does not ask, unplug it and plug it in again.")]
    if int((phone["system"].split(".")[0] or "0")) < 16:
        return out + [need("A newer iOS", f"{phone['name']} has iOS {phone['system']}. The game needs iOS 16 or later.")]
    out.append(need(phone["name"], f"iOS {phone['system']}, connected", OK))
    if not phone["app"]:
        return out + [
            need("1. Get the app", "Did someone install the game for you with a Mac? Use “BFME II.ipa” from the folder “BFME II renewal” it made, and skip to step 2. "
                 "Otherwise: Apple only allows this on a Mac, so one at GitHub does it, free. In your own fork: Actions > Build my iPhone app > Run workflow. "
                 "After about half an hour, download bfme-iphone from the finished run and unzip it.", button="Open GitHub", action="fork"),
            need("2. Put it on the device", "Install Sideloadly, with iTunes and iCloud from Apple's website. Drop bfme-iphone.ipa on it, enter your Apple Account and press Start. "
                 "This step ticks itself off.", button="Sideloadly", action="sideloadly"),
        ]
    out.append(need("The app", f"BFME II is on the device, as {phone['app']}", OK))
    if phone.get("until"):
        left = (date.fromisoformat(phone["until"]) - (today or date.today())).days
        when = date.fromisoformat(phone["until"]).strftime("%d %B %Y").lstrip("0")
        steps = (f"To renew: open Sideloadly, drop the same BFME II.ipa on it, sign in with the same Apple Account, and in its advanced options set the "
                 f"bundle ID to exactly {phone['app']}. Then press Start. Never delete the app to renew it: that deletes the game files and saved games.")
        if left < 0:
            out.append(need("Renew the app", f"Apple stopped it opening on {when}. Your game files and saves are still there. " + steps, button="Sideloadly", action="sideloadly"))
        else:
            out.append(need("Renewal", f"The app opens until {when}" + (f", {left} days from now. " if left > 1 else ". Renew it soon. ") + steps,
                            ADVICE, button="Sideloadly", action="sideloadly"))
    if not phone["developer_mode"]:
        out.append(need("Developer Mode", "The app will not open without it. On the device: Settings > Privacy & Security > Developer Mode, at the bottom.", ADVICE))
    return out


def space_need(workspace: Path, goal: str) -> dict:
    have = shutil.disk_usage(workspace).free // GB
    if goal == "iphone":
        least = 1
    else:
        least = (4 if (workspace / "toolchain/godot").exists() else 8) + (0 if (workspace / "toolchain/ndk/android-ndk-r28c").exists() else 4) \
            + (0 if (workspace / "toolchain/llvm").exists() else 2)
    if have >= least:
        return need("Free space on this PC", f"{have} GB free", OK)
    return need("Free space on this PC", f"This needs {least} GB and there is {have} GB. Free some space first.", button="Open Storage", action="storage")


def last_json(text: str):
    """The list a command printed; downloads may write lines before it."""
    lines = text.splitlines()
    for i in range(len(lines) - 1, -1, -1):
        if lines[i] in ("[", "[]"):
            return json.loads("\n".join(lines[i:]))
    raise ValueError(lines[-1] if lines else "no answer")


# ---- running the scripts ----------------------------------------------------------------------------------------------------

def python() -> str:
    exe = Path(sys.executable)
    return str(exe.with_name("python.exe")) if exe.name.lower() == "pythonw.exe" else str(exe)


def environment() -> dict:
    env = {**os.environ, "PYTHONUTF8": "1", "PYTHONDONTWRITEBYTECODE": "1"}
    for k in ("PYTHONPATH", "PYTHONHOME", "CFLAGS", "CXXFLAGS", "LDFLAGS"):
        env.pop(k, None)
    return env


def ask(workspace: Path, *args: str) -> tuple[list, str]:
    """(the list it printed, what went wrong)"""
    p = subprocess.run([python(), "-m", "bfmeport", *args], cwd=workspace, env=environment(), capture_output=True, text=True, encoding="utf-8",
                       errors="replace", creationflags=HIDDEN, stdin=subprocess.DEVNULL)
    if p.returncode:
        said = [x for x in p.stderr.splitlines() if x.strip()]
        return [], (said[-1] if said else "The converter's tools did not answer").removeprefix("error: ")
    try:
        return last_json(p.stdout), ""
    except ValueError as e:
        return [], str(e)


def unpack(workspace: Path) -> None:
    """The scripts run in a folder of their own, where they may write."""
    workspace.mkdir(parents=True, exist_ok=True)
    if workspace.resolve() == PROJECT:
        return
    for name in ("bfmeport", "phone"):
        shutil.rmtree(workspace / name, ignore_errors=True)
        shutil.copytree(PROJECT / name, workspace / name, ignore=shutil.ignore_patterns("__pycache__", ".godot"))


def command(goal: str, sources: list[str], device: str) -> list[str]:
    args = ["-u", "-m", "bfmeport", "convert", "--to", "iphone-files" if goal == "iphone" else "android", "--device", device]
    for s in sources:
        args += ["--source", s]
    return args


def find_installed() -> list[str]:
    from .phone import find
    found = [find(g) for g in ("bfme2", "rotwk")]
    return [str(p) for p in found] if all(p and p.is_dir() for p in found) else []


# ---- the window ---------------------------------------------------------------------------------------------------------------

class Window:
    def __init__(self, root, workspace: Path, goal: str = ""):
        import tkinter as tk
        from tkinter import ttk
        self.tk, self.ttk, self.root, self.workspace = tk, ttk, root, workspace
        self.file = workspace / "settings.json"
        try:
            self.settings = json.loads(self.file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            self.settings = {}
        self.goal = tk.StringVar(value=goal or self.settings.get("goal", "android"))
        self.sources = [s for s in self.settings.get("sources", []) if Path(s).exists()] or find_installed()
        self.device = tk.StringVar()
        self.phones: list[dict] = []
        self.needs: list[dict] = []
        self.problem, self.getting, self.looking, self.stopped = "", False, False, False
        self.job: subprocess.Popen | None = None
        self.events: queue.Queue = queue.Queue()
        self.log: list[str] = []
        self.steps: list[dict] = []
        self.page, self.timer = "choose", None
        root.title("BFME Converter")
        # Tk sizes are in screen pixels, but fonts follow the Windows text scaling
        # (225% on a 4K screen), so every size here is scaled the same way
        self.scale = max(1.0, root.winfo_fpixels("1i") / 96)
        # the size is of the inside of the window: its title bar and the taskbar need room too
        left, top, free_width, free_height = work_area(root)
        width = min(self.px(760), int(free_width * 0.9))
        height = min(self.px(780), int(free_height * 0.9) - self.px(40))
        root.geometry(f"{width}x{height}+{left + (free_width - width) // 2}+{top + max(0, (free_height - height - self.px(40)) // 2)}")
        root.minsize(min(self.px(640), width), min(self.px(560), height))
        root.protocol("WM_DELETE_WINDOW", self.close)
        icon = workspace / "phone/icon.png"
        if icon.exists():
            self.icon = tk.PhotoImage(file=str(icon))
            root.iconphoto(True, self.icon)
        style = ttk.Style()
        self.colour = style.lookup("TFrame", "background") or "SystemButtonFace"
        style.configure("Head.TLabel", font=("Segoe UI", 12, "bold"))
        style.configure("Title.TLabel", font=("Segoe UI", 17, "bold"))
        style.configure("Strong.TLabel", font=("Segoe UI", 10, "bold"))
        style.configure("Soft.TLabel", font=("Segoe UI", 9), foreground="#5c5c5c")
        style.configure("Goal.TRadiobutton", font=("Segoe UI", 10, "bold"))
        self.body = ttk.Frame(root)
        self.body.pack(fill="both", expand=True)
        self.show_choose()
        self.pump()
        self.look()

    def save(self) -> None:
        self.settings.update(goal=self.goal.get(), sources=self.sources)
        self.file.write_text(json.dumps(self.settings), encoding="utf-8")

    def clear(self) -> None:
        for w in self.body.winfo_children():
            w.destroy()

    def px(self, size: float) -> int:
        """A size in pixels at 100% text scaling, for this screen."""
        return round(size * self.scale)

    def label(self, parent, text: str, style: str = "TLabel", **pack):
        made = self.ttk.Label(parent, text=text, style=style, wraplength=self.px(pack.pop("wrap", 680)), justify="left")
        made.pack(anchor="w", **pack)
        return made

    # -- choosing

    def show_choose(self) -> None:
        self.page = "choose"
        self.clear()
        tk, ttk = self.tk, self.ttk
        bar = ttk.Frame(self.body, padding=(20, 12))
        bar.pack(side="bottom", fill="x")
        # the button is packed first so that it keeps its place when space is short
        self.go = ttk.Button(bar, command=self.start)
        self.go.pack(side="right", ipadx=14, ipady=3)
        ttk.Label(bar, text="The finished game contains your own game files. Please keep it to yourself.", style="Soft.TLabel").pack(side="left")
        ttk.Separator(self.body).pack(side="bottom", fill="x")
        # everything else scrolls, for small screens and large text
        canvas = tk.Canvas(self.body, highlightthickness=0, background=self.colour)
        scroll = ttk.Scrollbar(self.body, command=canvas.yview)
        canvas.configure(yscrollcommand=scroll.set)
        scroll.pack(side="right", fill="y")
        canvas.pack(side="left", fill="both", expand=True)
        page = ttk.Frame(canvas, padding=20)
        inside = canvas.create_window(0, 0, anchor="nw", window=page)
        page.bind("<Configure>", lambda _: canvas.configure(scrollregion=canvas.bbox("all")))
        canvas.bind("<Configure>", lambda e: canvas.itemconfigure(inside, width=e.width))
        self.root.bind("<MouseWheel>", lambda e: canvas.winfo_exists() and page.winfo_height() > canvas.winfo_height() and canvas.yview_scroll(-e.delta // 120, "units"))

        self.label(page, "What would you like to do?", "Head.TLabel")
        for key, (title, detail) in GOALS.items():
            ttk.Radiobutton(page, text=title, value=key, variable=self.goal, style="Goal.TRadiobutton", command=self.changed).pack(anchor="w", pady=(10, 0))
            self.label(page, detail, "Soft.TLabel", padx=(22, 0))
        self.label(page, "Your game files", "Head.TLabel", pady=(22, 6))
        row = ttk.Frame(page)
        row.pack(fill="x")
        buttons = ttk.Frame(row)
        buttons.pack(side="right", anchor="n")
        ttk.Button(buttons, text="Choose folder…", command=self.choose_folder).pack(fill="x")
        self.files = ttk.Label(row, wraplength=self.px(520), justify="left")
        self.files.pack(side="left", anchor="w")
        self.choice = ttk.Frame(page)
        self.choice.pack(fill="x")
        self.label(page, "What you need", "Head.TLabel", pady=(22, 6))
        self.list = ttk.Frame(page)
        self.list.pack(fill="x")
        self.refresh()

    def refresh(self) -> None:
        if self.page != "choose":
            return
        ttk = self.ttk
        self.files.configure(text="\n".join(self.sources) or "Not found by itself. Choose the folder that holds both The Battle for Middle-earth II (1.06) and "
                             "The Rise of the Witch-king (2.01), without mods.")
        for w in (*self.choice.winfo_children(), *self.list.winfo_children()):
            w.destroy()
        self.choice.configure(height=1)                # an emptied frame keeps its old height otherwise
        if len(self.phones) > 1:
            names = {f"{p['name']} ({p['id'][-6:]})": p["id"] for p in self.phones}
            self.label(self.choice, "Device", "Strong.TLabel", pady=(14, 2))
            box = ttk.Combobox(self.choice, values=list(names), state="readonly", width=44)
            box.set(next((n for n, i in names.items() if i == self.device.get()), ""))
            box.bind("<<ComboboxSelected>>", lambda _: (self.device.set(names[box.get()]), self.judge()))
            box.pack(anchor="w")
        if not self.needs:
            self.label(self.list, "Checking this PC…", "Soft.TLabel")
        for n in self.needs:
            row = ttk.Frame(self.list)
            row.pack(fill="x", pady=5)
            sign, colour = {OK: ("✔", "#107c10"), MISSING: ("●", "#c45500"), ADVICE: ("i", "#005fb8")}[n["state"]]
            ttk.Label(row, text=sign, foreground=colour, width=3, font=("Segoe UI", 11, "bold")).pack(side="left", anchor="n")
            if n["button"]:
                ttk.Button(row, text=n["button"], command=lambda a=n["action"]: self.act(a)).pack(side="right", anchor="n", padx=(10, 0))
            text = ttk.Frame(row)
            text.pack(side="left", fill="x", expand=True)
            self.label(text, n["title"], "Strong.TLabel")
            self.label(text, n["detail"], "Soft.TLabel", wrap=500)
        self.go.configure(text="Copy the game" if self.goal.get() == "iphone" else "Install", state="normal" if self.ready() else "disabled")

    def ready(self) -> bool:
        return bool(self.sources and self.needs and self.phone()) and all(n["state"] != MISSING for n in self.needs)

    def phone(self) -> dict | None:
        return next((p for p in self.phones if p["id"] == self.device.get()), None)

    def changed(self) -> None:
        self.phones, self.needs, self.problem = [], [], ""
        self.save()
        self.refresh()
        self.look()

    def choose_folder(self) -> None:
        from tkinter import filedialog
        picked = filedialog.askdirectory(title="Choose the folder that holds both games")
        if picked:
            self.sources = [picked]
            self.save()
            self.refresh()

    def judge(self) -> None:
        if self.phone() is None:
            self.device.set(self.phones[0]["id"] if self.phones else "")
        goal = self.goal.get()
        needs = []
        if platform.machine().upper() not in ("AMD64", "X86_64") and goal == "android":
            needs.append(need("A PC with a 64-bit Intel or AMD processor", "The build tools do not run on this one."))
        needs += iphone_needs(self.phone(), self.problem) if goal == "iphone" else \
            android_needs(self.settings.get("android_licence", False), self.phone(), self.problem, self.getting)
        needs.append(space_need(self.workspace, goal))
        if needs != self.needs:
            self.needs = needs
            self.refresh()
        elif self.page == "choose":
            self.go.configure(state="normal" if self.ready() else "disabled")

    def look(self) -> None:
        """Looks again every few seconds, so that what was just done ticks itself off."""
        if self.timer:
            self.root.after_cancel(self.timer)
            self.timer = None
        if self.page != "choose" or self.looking:
            return
        goal = self.goal.get()
        adb = (self.workspace / "toolchain/sdk/platform-tools/adb.exe").exists()
        if goal == "android" and (not self.settings.get("android_licence") or (self.problem and not adb)):
            self.judge()                                # waiting for the player
            return
        self.getting = goal == "android" and not adb
        if self.getting:
            self.judge()
        args = ["iphones"] if goal == "iphone" else ["android-phones"] + ([] if adb else ["--get"])
        self.looking = True
        threading.Thread(target=lambda: self.events.put(("phones", goal, *ask(self.workspace, *args))), daemon=True).start()

    def act(self, action: str) -> None:
        links = {"drivers": "https://developer.android.com/studio/run/oem-usb", "itunes": "https://www.apple.com/itunes/download/win64",
                 "fork": REPO + "/fork", "sideloadly": "https://sideloadly.io", "storage": "ms-settings:storagesense"}
        if action in links:
            webbrowser.open(links[action])
        elif action == "licence":
            self.licence()
        else:
            self.problem = ""
            self.look()

    def licence(self) -> None:
        tk, ttk = self.tk, self.ttk
        box = tk.Toplevel(self.root)
        box.title("Google's licence")
        box.configure(background=self.colour)
        box.transient(self.root)
        box.resizable(False, False)
        page = ttk.Frame(box, padding=20)
        page.pack()
        self.label(page, "Accept Google's licence for the Android tools?", "Head.TLabel")
        self.label(page, "The converter downloads Android's SDK and NDK from Google, and Java from Eclipse Adoptium, into its own folder. Using Google's tools "
                   "means agreeing to the Android Software Development Kit License Agreement.", pady=(8, 16), wrap=440)
        row = ttk.Frame(page)
        row.pack(fill="x")

        def accept():
            self.settings["android_licence"] = True
            self.save()
            box.destroy()
            self.look()
        ttk.Button(row, text="Read it", command=lambda: webbrowser.open("https://developer.android.com/studio/terms")).pack(side="left")
        ttk.Button(row, text="Cancel", command=box.destroy).pack(side="right")
        ttk.Button(row, text="Accept", command=accept).pack(side="right", padx=8)
        # Windows puts a new window in the corner of the screen, unfocused: put it over ours
        box.update_idletasks()
        x = self.root.winfo_rootx() + (self.root.winfo_width() - box.winfo_reqwidth()) // 2
        y = self.root.winfo_rooty() + (self.root.winfo_height() - box.winfo_reqheight()) // 3
        box.geometry(f"+{max(x, 0)}+{max(y, 0)}")
        box.lift()
        box.focus_force()
        box.grab_set()

    # -- working

    def start(self) -> None:
        if not self.ready():
            return
        self.save()
        self.log, self.steps, self.stopped = [], [], False
        self.show_working()
        try:
            self.job = subprocess.Popen([python(), *command(self.goal.get(), self.sources, self.device.get())], cwd=self.workspace, env=environment(),
                                        stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8",
                                        errors="replace", creationflags=HIDDEN)
        except OSError as e:
            self.show_failed(str(e))
            return
        awake(True)
        job = self.job

        def read():
            for line in job.stdout:
                self.events.put(("line", line.rstrip("\n")))
            self.events.put(("ended", job.wait()))
        threading.Thread(target=read, daemon=True).start()

    def show_working(self) -> None:
        self.page = "working"
        self.clear()
        ttk = self.ttk
        page = ttk.Frame(self.body, padding=24)
        page.pack(fill="both", expand=True)
        self.label(page, "Putting the game on your phone", "Title.TLabel")
        self.label(page, "Keep the phone plugged in and unlocked. You can use the PC meanwhile." + (
            "" if self.goal.get() == "iphone" else " The first time takes longest, because the tools are downloaded and the engine is built."), "Soft.TLabel", pady=(4, 16))
        self.step_list = ttk.Frame(page)
        self.step_list.pack(fill="x")
        self.bar = ttk.Progressbar(page, mode="indeterminate")
        self.bar.pack(fill="x", pady=14)
        self.bar.start(15)
        ttk.Button(page, text="Stop", command=self.stop).pack(side="bottom", anchor="e", pady=(12, 0))
        self.details(page)

    def details(self, page) -> None:
        self.text = self.tk.Text(page, height=8, font=("Consolas", 9), wrap="none", relief="flat", background="#f4f4f4", foreground="#202020")
        self.text.pack(fill="both", expand=True)
        self.text.insert("end", "\n".join(self.log[-200:]))
        self.text.see("end")

    def draw_steps(self) -> None:
        for w in self.step_list.winfo_children():
            w.destroy()
        for s in self.steps:
            sign, colour = {"done": ("✔", "#107c10"), "running": ("▶", "#005fb8"), "failed": ("✖", "#c42b1c"), "waiting": ("○", "#8a8a8a")}[s["state"]]
            row = self.ttk.Frame(self.step_list)
            row.pack(fill="x", pady=3)
            self.ttk.Label(row, text=sign, foreground=colour, width=3).pack(side="left")
            self.ttk.Label(row, text=s["title"], foreground="" if s["state"] != "waiting" else "#8a8a8a").pack(side="left")

    def part(self, value: float) -> None:
        self.bar.stop()
        self.bar.configure(mode="determinate", maximum=1.0, value=value)

    def read(self, line: str) -> None:
        if not line.startswith("@@"):
            self.log = (self.log + [line])[-3000:]
            self.text.insert("end", "\n" + line)
            if int(self.text.index("end-1c").split(".")[0]) > 1200:
                self.text.delete("1.0", "400.0")
            self.text.see("end")
            counted = re.match(r"\[(\d+)/(\d+)\]", line)     # the compiler counts its files
            if counted and int(counted[2]):
                self.part(int(counted[1]) / int(counted[2]))
            return
        event = json.loads(line[2:])
        kind = event["event"]
        if kind == "plan":
            self.steps = [{**s, "state": "waiting"} for s in event["steps"]]
        elif kind == "step":
            for s in self.steps:
                s["state"] = "running" if s["id"] == event["id"] else "done" if s["state"] == "running" else s["state"]
            self.bar.configure(mode="indeterminate")
            self.bar.start(15)
        elif kind == "progress":
            self.part(event["value"])
        elif kind == "done":
            self.show_finished(event)
        elif kind == "error":
            self.show_failed(event["message"])
        if self.page == "working" and kind in ("plan", "step"):
            self.draw_steps()

    def stop(self) -> None:
        self.stopped = True
        end(self.job)

    def show_finished(self, result: dict) -> None:
        self.page = "finished"
        self.clear()
        page = self.ttk.Frame(self.body, padding=28)
        page.pack(fill="both", expand=True)
        self.label(page, "BFME II is on your " + ("iPhone or iPad" if self.goal.get() == "iphone" else "phone"), "Title.TLabel", pady=(0, 14))
        if self.goal.get() == "iphone":
            notes = ["Open BFME II on the device. If it says the developer is not trusted, go to Settings > General > VPN & Device Management, tap your Apple Account and choose Trust.",
                     "With a free account, Apple stops the app from opening after 7 days. Install the same .ipa file again with Sideloadly: the game and your saved games stay.",
                     "Do not delete the app to renew it. That would delete the game files and your saved games too."]
        else:
            notes = ["The game is opening on your phone now. The first start takes a little longer." if result.get("opened") else "Open BFME II on your phone.",
                     "To update the game later, press Install here again on this PC. Your saved games stay.",
                     "Do not remove the app to update it. That would delete your saved games too.",
                     "You can turn USB debugging off again when you are done."]
        for n in notes:
            self.label(page, "•  " + n, pady=5)
        self.ttk.Button(page, text="Back", command=self.again).pack(side="bottom", anchor="w")

    def show_failed(self, message: str) -> None:
        if self.stopped:
            return
        for s in self.steps:
            s["state"] = "failed" if s["state"] == "running" else s["state"]
        self.page = "failed"
        self.clear()
        ttk = self.ttk
        page = ttk.Frame(self.body, padding=24)
        page.pack(fill="both", expand=True)
        self.label(page, "The conversion could not finish", "Title.TLabel")
        self.label(page, message, pady=(8, 14))
        self.step_list = ttk.Frame(page)
        self.step_list.pack(fill="x", pady=(0, 12))
        self.draw_steps()
        row = ttk.Frame(page)
        row.pack(side="bottom", fill="x", pady=(12, 0))
        ttk.Button(row, text="Back", command=self.again).pack(side="left")
        ttk.Button(row, text="Try Again", command=self.start).pack(side="right")
        ttk.Button(row, text="Copy Log", command=lambda: self.copy(message)).pack(side="right", padx=8)
        self.details(page)

    def copy(self, message: str) -> None:
        self.root.clipboard_clear()
        self.root.clipboard_append((message + "\n\n" + "\n".join(self.log[-400:])).replace(str(Path.home()), "~"))

    def again(self) -> None:
        self.needs = []
        self.show_choose()
        self.look()

    def pump(self) -> None:
        """Everything the threads report arrives here, on the window's own thread."""
        for _ in range(400):
            try:
                kind, *rest = self.events.get_nowait()
            except queue.Empty:
                break
            if kind == "phones":
                self.looking = self.getting = False
                goal, phones, problem = rest
                if goal == self.goal.get():
                    self.phones, self.problem = phones, problem
                    if self.page == "choose":
                        self.judge()
                if self.timer:
                    self.root.after_cancel(self.timer)
                self.timer = self.root.after(200 if goal != self.goal.get() else 4000, self.look)
            elif kind == "line" and self.page == "working":
                self.read(rest[0])
            elif kind == "ended":
                self.job = None
                awake(False)
                if self.stopped:
                    self.again()
                elif self.page == "working":
                    self.show_failed("The conversion stopped without saying why. The log has the details.")
        self.root.after(80, self.pump)

    def close(self) -> None:
        from tkinter import messagebox
        if self.job and not messagebox.askyesno("BFME Converter", "Stop the conversion and quit?\n\nWhat was already downloaded and built is kept for next time."):
            return
        self.stopped = True
        end(self.job)
        # the phone check starts adb's server, which would keep adb.exe open in our folder after we quit
        exe = self.workspace / "toolchain/sdk/platform-tools" / ("adb.exe" if os.name == "nt" else "adb")
        if exe.exists():
            try:
                subprocess.run([str(exe), "kill-server"], capture_output=True, timeout=10, creationflags=HIDDEN)
            except (OSError, subprocess.TimeoutExpired):
                pass
        self.root.destroy()


def end(job: subprocess.Popen | None) -> None:
    """Stops the conversion together with the compilers it started."""
    if job is None or job.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(["taskkill", "/PID", str(job.pid), "/T", "/F"], capture_output=True, creationflags=HIDDEN)
    else:
        job.terminate()


def awake(on: bool) -> None:
    if os.name == "nt":                                  # ES_CONTINUOUS, with ES_SYSTEM_REQUIRED while working
        ctypes.windll.kernel32.SetThreadExecutionState(0x80000001 if on else 0x80000000)


def work_area(root) -> tuple[int, int, int, int]:
    """Left, top, width and height of the main screen without the taskbar."""
    if os.name == "nt":
        r = (ctypes.c_long * 4)()
        if ctypes.windll.user32.SystemParametersInfoW(48, 0, r, 0):   # SPI_GETWORKAREA
            return r[0], r[1], r[2] - r[0], r[3] - r[1]
    return 0, 0, root.winfo_screenwidth(), root.winfo_screenheight()


def home() -> Path:
    if os.environ.get("BFME_WORKSPACE"):
        return Path(os.environ["BFME_WORKSPACE"])
    # a short path: Windows tools stop at 260 characters
    return Path(os.environ.get("LOCALAPPDATA", Path.home())) / "BFME"


def main() -> None:
    import tkinter as tk
    from tkinter import messagebox
    if os.name == "nt":
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)   # sharp text
        except (AttributeError, OSError):
            pass
    root = tk.Tk()
    workspace = home()
    try:
        unpack(workspace)
    except OSError as e:
        root.withdraw()
        messagebox.showerror("BFME Converter", f"The converter could not prepare its folder:\n{e}\n\nIs it already open?")
        return
    Window(root, workspace, os.environ.get("BFME_GOAL", ""))
    root.mainloop()


if __name__ == "__main__":
    main()
