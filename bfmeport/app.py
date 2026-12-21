"""Assemble the phone app: a copy of OpenBFME's Godot project plus our phone layer. Contains no game files."""
from __future__ import annotations

import os
import plistlib
import re
import shutil
import subprocess
import zipfile
from pathlib import Path

from .engine import BIN, IOS_MINIMUM, OUTPUT
from .errors import BuildError
from .scripts import make_loadable
from .tools import MAC, OPENBFME, ROOT, TOOLS, WINDOWS, godot, write_lf

SOURCE = OPENBFME / "godot"
PACKAGE = "org.bfmeport.phone"
NAME = "BFME II"
# the name inside the app; Android only packs libraries whose names start with "lib"
PACKED = {"android": "libopenbfme.so", "android-emulator": "libopenbfme.so", "ios": "libopenbfme.dylib"}
ANDROID = '''[preset.0]
name="Android"
platform="Android"
runnable=true
advanced_options=false
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
script_export_mode=2

[preset.0.options]
gradle_build/use_gradle_build=false
architectures/armeabi-v7a=false
architectures/arm64-v8a=true
architectures/x86=false
architectures/x86_64=false
version/code=1
version/name="0.1"
package/unique_name="%s"
package/name="%s"
package/signed=true
screen/immersive_mode=true
user_data_backup/allow=false
command_line/extra_args=""
''' % (PACKAGE, NAME)
IOS = '''[preset.0]
name="iOS"
platform="iOS"
runnable=true
advanced_options=false
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
script_export_mode=2

[preset.0.options]
architectures/arm64=true
application/app_store_team_id="%(team)s"
application/bundle_identifier="%(bundle)s"
application/short_version="0.1"
application/version="1"
application/min_ios_version="%(minimum)s"
application/targeted_device_family=2
application/export_project_only=true
entitlements/increased_memory_limit=true
user_data/accessible_from_files_app=true
user_data/accessible_from_itunes_sharing=true
'''

MACOS = '''[preset.0]
name="macOS"
platform="macOS"
runnable=true
advanced_options=false
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""
script_export_mode=2

[preset.0.options]
export/distribution_type=0
binary_format/architecture="universal"
application/bundle_identifier="%(bundle)s"
application/short_version="0.1"
application/version="1"
application/min_macos_version="13.00"
codesign/codesign=0
notarization/notarization=0
'''


def replace_once(text: str, old: str, new: str) -> str:
    if text.count(old) != 1:
        raise BuildError(f"OpenBFME changed: expected one {old!r}")
    return text.replace(old, new)


REPORT = "This is an unofficial phone version. Please do not report its problems to OpenBFME, but at github.com/Sausagerolls/bfme2-mobile."


def assemble(dest: Path, platform: str | None, preset: str = "", testing: str = "") -> Path:
    shutil.rmtree(dest, ignore_errors=True)
    shutil.copytree(SOURCE, dest, ignore=shutil.ignore_patterns(".godot", "*.debug", "*.pdb", "*.cpp", OUTPUT["android"], OUTPUT["android-emulator"], OUTPUT["ios"]))
    shutil.copytree(ROOT / "phone", dest / "phone", ignore=shutil.ignore_patterns(".godot", "tests", "project.godot"))
    make_loadable(dest)
    release = dest / "scripts/release/release.gd"
    text = release.read_text(encoding="utf-8")
    for name, why in (("REPORT_HINT", ""), ("NO_LOG_REPORT_HINT", "No session log was created. ")):
        line = next(x for x in text.splitlines() if x.startswith(f"const {name} := "))
        text = replace_once(text, line + "\n", f'const {name} := "{why}{REPORT}"\n')
    write_lf(release, text)
    # OpenBFME's low graphics shader for the ground does not compile: the call lacks the ground's colour, which the full one passes
    low = dest / "shaders/terrain_low.gdshader"
    write_lf(low, replace_once(low.read_text(encoding="utf-8"), "sel_alpha_at(vec3(v_sage_xy, 0.0), false);",
                                "sel_alpha_at(vec3(v_sage_xy, 0.0), false, clamp(output_gamma == 1.0 ? ALBEDO : shadow_to_gamma(ALBEDO), 0.0, 1.0));"))
    phone = platform if platform != "macos" else None   # OpenBFME's own project already names the Mac library
    if phone:
        shutil.copy2(BIN / OUTPUT[platform], dest / "bin" / PACKED[platform])
    if testing:
        shutil.copy2(ROOT / "phone/tests" / testing, dest / "phone/real_game.gd")
    project = dest / "project.godot"
    text = project.read_text(encoding="utf-8")
    text = replace_once(text, "[autoload]\n", '[autoload]\n\nPhone="*res://phone/phone.gd"' + ('\nTouchTest="*res://phone/real_game.gd"' if testing else ""))
    text = replace_once(text, 'config/name="OpenBFME"\n', 'config/name="OpenBFME"\nconfig/icon="res://phone/icon.png"\n')
    text = replace_once(text, "window/size/viewport_height=720\n", "window/size/viewport_height=720\nwindow/handheld/orientation=4\n"
                        "window/frame_pacing/android/enable_frame_pacing=false\n")  # with it, some drivers never show a frame and then hang
    text = replace_once(text, 'config/name="OpenBFME"\n', 'config/name="OpenBFME"\nconfig/quit_on_go_back=false\n')
    if platform:    # the name under the icon; a PC test keeps the old one, which also names its settings folder
        text = replace_once(text, 'config/name="OpenBFME"\n', f'config/name="{NAME}"\n')
    write_lf(project, text)
    ext = dest / "openbfme.gdextension"
    lines = "".join(f'{platform.split("-")[0]}.{k}.{"x86_64" if "emulator" in platform else "arm64"} = "res://bin/{PACKED[platform]}"\n' for k in ("debug", "release")) if phone else ""
    write_lf(ext, replace_once(ext.read_text(encoding="utf-8"), "[libraries]\n", "[libraries]\n\n" + lines))
    if platform == "macos":       # Godot's Mac template is universal; the engine is built for Apple silicon, so name that one everywhere
        write_lf(ext, ext.read_text(encoding="utf-8").replace("macos.template_debug.universal.dylib", "macos.template_debug.arm64.dylib"))
    write_lf(dest / "export_presets.cfg", preset)
    return dest


def configure_godot() -> dict:
    """Point the portable Godot at the portable Java and SDK, with a throwaway signing key."""
    jdk, key = next((TOOLS / "jdk").iterdir()), TOOLS / "debug.keystore"
    if MAC:
        jdk = jdk / "Contents/Home"
    env = {**os.environ, "JAVA_HOME": str(jdk)}
    if not key.exists():
        subprocess.run([jdk / ("bin/keytool" if MAC else "bin/keytool.exe"), "-genkeypair", "-keystore", key, "-storepass", "android", "-keypass", "android",
                        "-alias", "androiddebugkey", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000",
                        "-dname", "CN=Android Debug,O=Android,C=US"], check=True, capture_output=True, env=env)
    values = {"java_sdk_path": jdk, "android_sdk_path": TOOLS / "sdk", "debug_keystore": key}
    body = "".join(f'export/android/{k} = "{v.as_posix()}"\n' for k, v in values.items())
    body += 'export/android/debug_keystore_user = "androiddebugkey"\nexport/android/debug_keystore_pass = "android"\n'
    (TOOLS / "godot/editor_data/editor_settings-4.7.tres").write_text('[gd_resource type="EditorSettings" format=3]\n\n[resource]\n' + body)
    return env


def touch_test(out: Path, bfme2: Path, rotwk: Path, size: str = "1600x720", menus: bool = False) -> dict:
    """Play a real skirmish on this PC with simulated touches. Settings and saves go to a scratch folder."""
    bfme2, rotwk = bfme2.resolve(), rotwk.resolve()  # the game runs in another folder
    out = out.resolve()
    project, user, shots = assemble(out / "touchtest", None, testing="real_menu.gd" if menus else "real_game.gd"), out / "touchtest-user", out / "touchtest-shots"
    for d in (user, shots):
        shutil.rmtree(d, ignore_errors=True)
        d.mkdir(parents=True)
    env = {**(os.environ if MAC else configure_godot()), "BFME2_INSTALL": str(bfme2), "ROTWK_INSTALL": str(rotwk)}
    subprocess.run([godot(), "--headless", "--path", project, "--import"], capture_output=True, env=env, timeout=300)
    p = subprocess.run([godot(), "--headless", "--path", project, "--check-only", "-s", "res://phone/real_game.gd"], capture_output=True, text=True, env=env, timeout=120)
    if p.returncode:
        raise BuildError("the test script does not load:\n" + p.stderr[-600:])
    env |= {"HOME": str(user)} if MAC else {"APPDATA": str(user), "LOCALAPPDATA": str(user)}
    log = out / "touchtest.log"
    battle = [] if menus else ["--auto", "--advance=600", "--seed=7", "--start-spot=0"]
    with open(log, "w", encoding="utf-8") as f:
        code = subprocess.run([godot(), "--path", project, "--rendering-method", "mobile", "--windowed", "--resolution", size, "--",
                               *battle, "--touch-test", f"--touch-shots={shots}"],
                              stdout=f, stderr=subprocess.STDOUT, env=env, timeout=540).returncode
    text = log.read_text(encoding="utf-8", errors="replace").splitlines()
    lines = [x for x in text if x.startswith(("TOUCH", "SHADER ERROR", "SCRIPT ERROR"))]
    return {"exit": code or int(any("ERROR" in x for x in lines)), "results": lines, "pictures": str(shots)}


def export(project: Path, name: str, target: Path, log: Path, env: dict | None = None) -> list[str]:
    """Run Godot's importer and exporter; returns the errors that make the result unusable."""
    text = ""
    for args in (["--import"], ["--export-debug", name, str(target)]):
        p = subprocess.run([godot(), "--headless", "--path", project, *args], capture_output=True, text=True,
                           encoding="utf-8", errors="replace", env=env)
        text += p.stdout + p.stderr
    log.write_text(text, encoding="utf-8")
    return [x for x in text.splitlines() if re.search(r"error:.*(parse|compile|script|library|\.so|\.dylib|export|project)", x, re.I)]


def fail_if(errors: list[str], log: Path) -> None:
    if errors:
        raise BuildError(f"Godot could not export the app; see {log}\n" + "\n".join(errors[-12:]))


def need(platform: str) -> None:
    if not (BIN / OUTPUT[platform]).exists():
        raise BuildError(f"build the engine first: python -m bfmeport engine {platform}")


def game_files(names) -> list[str]:
    return [f"game file in the app: {n}" for n in names if n.lower().endswith((".big", ".w3d", ".vp6", ".dat", ".exe", ".dll"))]


def build_android(out: Path, emulator: bool = False, play: bool = False) -> dict:
    """play: an app that plays itself with touches and saves pictures in its own storage, for testing"""
    need("android")
    need("windows" if WINDOWS else "macos")   # Godot loads this copy to read the project while exporting
    out = out.resolve()
    project, apk, log = assemble(
        out / "app-android", "android-emulator" if emulator else "android",
        ANDROID.replace("arm64-v8a=true", "arm64-v8a=false").replace("x86_64=false", "x86_64=true") if emulator else ANDROID,
        testing="real_menu.gd" if play else "",
    ), out / ("bfme-emulator-test.apk" if emulator else "bfme-phone-test.apk"), out / "app-android.log"
    apk.unlink(missing_ok=True)
    errors = export(project, "Android", apk, log, configure_godot())
    if apk.exists():
        with zipfile.ZipFile(apk) as z:
            names = z.namelist()
        if f"lib/{'x86_64' if emulator else 'arm64-v8a'}/{PACKED['android']}" not in names:
            errors.append("the engine library is missing from the app")
        errors += game_files(names)
    else:
        errors.append("no app was written")
    if errors:
        apk.unlink(missing_ok=True)
    fail_if(errors, log)
    return {"apk": str(apk), "bytes": apk.stat().st_size}


def build_ios(out: Path, team: str, bundle: str) -> dict:
    """Write an Xcode project. Signing and installing are done in Xcode with the player's own Apple account."""
    if not re.fullmatch(r"[A-Z0-9]{10}", team):
        raise BuildError("pass --team with your 10-character Apple Team ID (README: Find your Team ID)")
    if not re.fullmatch(r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+", bundle):
        raise BuildError("the bundle id must look like com.example.bfme")
    need("ios")
    need("macos")   # Godot loads this copy to read the project while exporting
    out = out.resolve()
    project = assemble(out / "app-ios", "ios", IOS % {"team": team, "bundle": bundle, "minimum": IOS_MINIMUM})
    folder, log = out / "xcode", out / "app-ios.log"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    errors = export(project, "iOS", folder / "bfme.ipa", log)
    names = [p.relative_to(folder).as_posix() for p in folder.rglob("*")]
    if not (folder / "bfme.xcodeproj").exists():
        errors.append("no Xcode project was written")
    if not any("openbfme" in n and "framework" in n for n in names):
        errors.append("the engine library is missing from the Xcode project")
    fail_if(errors + game_files(names), log)
    return {"xcode_project": str(folder / "bfme.xcodeproj")}


def icloud_wishes(bundle: str) -> dict:
    """What the app asks for to keep files in its own iCloud container."""
    container = f"iCloud.{bundle}"
    return {"com.apple.developer.icloud-container-identifiers": [container], "com.apple.developer.icloud-services": ["CloudDocuments"],
            "com.apple.developer.ubiquity-container-identifiers": [container]}


def has_icloud(app: Path) -> bool:
    """Whether the signed app may use iCloud."""
    p = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", app], capture_output=True)
    return b"ubiquity-container-identifiers" in p.stdout


def build_ios_app(out: Path, team: str = "", bundle: str = PACKAGE, device: str = "") -> Path:
    """Compile the Xcode project: signed for one device with the player's own account (a free one will do), or unsigned for an
    installer that signs the app itself."""
    out = out.resolve()
    build_ios(out, team or "ABCDE12345", bundle)
    wishes = out / "xcode/bfme/bfme.entitlements"
    if team:
        # iCloud, for saved games shared between the player's devices (phone/cloud_saves.gd). A paid account gets it, and
        # Xcode makes the container; a free account cannot have iCloud, and the app is built without it
        asked = plistlib.loads(wishes.read_bytes())
        asked.update(icloud_wishes(bundle))
        wishes.write_bytes(plistlib.dumps(asked))
    data = out / ("dd-signed" if team else "dd-unsigned")
    where = [f"id={device}", "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration"] if team else ["generic/platform=iOS", "CODE_SIGNING_ALLOWED=NO"]
    for _ in range(3):
        p = subprocess.run(["xcodebuild", "-project", out / "xcode/bfme.xcodeproj", "-scheme", "bfme", "-configuration", "Debug",
                            "-derivedDataPath", data, "-destination", *where, "build"],
                           capture_output=True, text=True, encoding="utf-8", errors="replace")
        text = p.stdout + p.stderr
        (out / "xcodebuild.log").write_text(text, encoding="utf-8")
        if not p.returncode:
            break
        asked = plistlib.loads(wishes.read_bytes())
        if team and re.search(r"icloud|ubiquity", text, re.I) and any(k in asked for k in icloud_wishes(bundle)):
            for k in icloud_wishes(bundle):              # an account that may not have iCloud: do without
                asked.pop(k, None)
        elif team and re.search("increased.memory", text, re.I) and asked.pop("com.apple.developer.kernel.increased-memory-limit", None) is not None:
            pass                                  # an account that may not ask for more memory: do without
        else:
            raise BuildError(explain(text))
        wishes.write_bytes(plistlib.dumps(asked))
    else:
        raise BuildError(explain(text))
    app = data / "Build/Products/Debug-iphoneos/bfme.app"
    if not team:
        # a throwaway signature: installers replace it, but read what the app asks for from it
        sign(app / "Frameworks/libopenbfme.framework")
        sign(app, "--entitlements", wishes)
    return app


REASONS = (
    (r"No Accounts?\b|No account for team|session has expired|Unable to log in|credentials", "Xcode is not signed in. Open Xcode > Settings > Accounts and sign in with your Apple Account, then try again"),
    (r"maximum App ID limit|maximum number of App IDs", "Apple lets a free account register 10 apps a week, and yours has. Try again in a few days"),
    (r"maximum number of (installed )?apps|free (developer|development) profile", "Apple lets a free account keep 3 apps on a phone. Delete one that you installed this way, then try again"),
    (r"license agreement|PLA Update", "Apple has new terms to accept. Sign in at developer.apple.com/account, accept them, then try again"),
    (r"Developer Mode", "Turn on Developer Mode on the phone: Settings > Privacy & Security > Developer Mode"),
    (r"errSecInternalComponent|User interaction is not allowed", "The Mac did not let Xcode use your signing key. Try again, and choose Always Allow when asked for your Mac's password"),
    (r"is not installed\. (Please )?download|iOS [0-9.]+ is not installed", "Xcode's iOS component is missing. Open Xcode > Settings > Components and install iOS"),
    (r"Locked|not, or could not be, unlocked|device is locked|passcode", "The phone is locked. Unlock it, keep it awake, then try again"),
    (r"not paired|Unable to connect|not connected|connection was (lost|interrupted|invalidated)|Unable to find a (device|destination)", "The phone is not connected. Plug it in, unlock it and tap Trust, then try again"),
    (r"not enough (space|storage)|No space left|insufficient storage", "There is not enough free space. The phone needs about 9 GB"),
)


def explain(text: str) -> str:
    for pattern, words in REASONS:
        if re.search(pattern, text, re.I):
            return words
    found = [x.strip() for x in text.splitlines() if "error:" in x.lower()] or text.strip().splitlines()
    return "Something went wrong:\n" + "\n".join(found[-4:])


def build_mac_app(out: Path) -> Path:
    need("macos")
    out = out.resolve()
    project, folder, log = assemble(out / "app-macos", "macos", MACOS % {"bundle": PACKAGE}), out / "mac", out / "app-macos.log"
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    app = folder / f"{NAME}.app"
    errors = export(project, "macOS", app, log)
    if not any(app.rglob("*openbfme*.dylib")):
        errors.append("the engine library is missing from the app")
    fail_if(errors, log)
    for program in (app / "Contents/MacOS").iterdir():      # without the Intel half, an Intel Mac says why it cannot open the app
        if subprocess.run(["lipo", program, "-thin", "arm64", "-output", program], capture_output=True).returncode:
            raise BuildError(f"{program.name} has no Apple silicon part")
    return app


def sign(path: Path, *extra) -> None:
    p = subprocess.run(["codesign", "--force", "--sign", "-", *extra, path], capture_output=True, text=True)
    if p.returncode:
        raise BuildError(f"{path.name} could not be signed: {p.stderr.strip()}")
