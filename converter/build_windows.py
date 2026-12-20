"""Builds "BFME Converter" for Windows into out/windows. Run it on a Windows PC: python converter/build_windows.py  GPL-3.0.

The result is a folder with a small program that starts the window, Python, the scripts and what they need. It holds no game
files and no part of OpenBFME: those are fetched on the player's PC."""
import hashlib
import io
import shutil
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out/windows/BFME Converter"
PYTHON = ("https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.12.16%2B20261215-x86_64-pc-windows-msvc-install_only_stripped.tar.gz",
          "51ce1061f62891598a63d3adefd55d4e6381ac82f2d2dbc7fe352511789831da")
START = '''using System; using System.Diagnostics; using System.IO; using System.Windows.Forms;
class Start { [STAThread] static void Main() {
  string here = AppDomain.CurrentDomain.BaseDirectory;
  var p = new ProcessStartInfo(Path.Combine(here, "python", "pythonw.exe"), "-m bfmeport.window");
  p.WorkingDirectory = Path.Combine(here, "project"); p.UseShellExecute = false;
  p.EnvironmentVariables["PYTHONDONTWRITEBYTECODE"] = "1";
  p.EnvironmentVariables.Remove("PYTHONHOME"); p.EnvironmentVariables.Remove("PYTHONPATH");
  try { Process.Start(p); } catch (Exception e) {
    MessageBox.Show("Unzip the whole folder first, then start BFME Converter from it.\\n\\n" + e.Message, "BFME Converter"); }
} }'''


def main() -> None:
    if sys.platform != "win32":
        sys.exit("this builds the Windows converter, on Windows; for a Mac there is converter/build.sh")
    shutil.rmtree(OUT, ignore_errors=True)
    OUT.mkdir(parents=True)
    data = urllib.request.urlopen(PYTHON[0]).read()
    if hashlib.sha256(data).hexdigest() != PYTHON[1]:
        sys.exit("Python's download does not match its published checksum")
    with tarfile.open(fileobj=io.BytesIO(data)) as t:
        t.extractall(OUT, filter="data")                     # makes the folder "python"
    python = OUT / "python/python.exe"
    subprocess.run([python, "-m", "pip", "install", "--no-warn-script-location", "--disable-pip-version-check", "--only-binary", ":all:",
                    "--prefer-binary", "-r", ROOT / "requirements.txt", "-r", ROOT / "converter/requirements-windows.txt"], check=True)
    for name in subprocess.run(["git", "ls-files", "bfmeport", "phone", "requirements.txt"], cwd=ROOT, capture_output=True, text=True, check=True).stdout.splitlines():
        (OUT / "project" / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(ROOT / name, OUT / "project" / name)
    shutil.copy2(ROOT / "LICENSE", OUT / "LICENSE.txt")
    work = OUT.parent / "start"
    work.mkdir(exist_ok=True)
    (work / "start.cs").write_text(START, encoding="utf-8")
    subprocess.run([python, "-c", "import sys; from PIL import Image; Image.open(sys.argv[1]).resize((256, 256)).save(sys.argv[2], sizes=[(s, s) for s in (16, 32, 48, 256)])",
                    ROOT / "phone/icon.png", work / "icon.ico"], check=True)
    # this compiler is part of Windows
    subprocess.run([r"C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe", "/nologo", "/target:winexe", f"/win32icon:{work / 'icon.ico'}",
                    "/r:System.Windows.Forms.dll", f"/out:{OUT / 'BFME Converter.exe'}", work / "start.cs"], check=True)
    for d in OUT.rglob("__pycache__"):
        shutil.rmtree(d, ignore_errors=True)
    print(OUT, sum(p.stat().st_size for p in OUT.rglob("*") if p.is_file()) // 1_000_000, "MB")


if __name__ == "__main__":
    main()
