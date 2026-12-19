"""Build OpenBFME's engine library for one target."""
import platform
import subprocess
from pathlib import Path

from .errors import BuildError
from .patches import write_patches
from .tools import MAC, OPENBFME, ROOT, TOOLS

BIN = OPENBFME / "godot/bin"
OUTPUT = {
    "ios": "openbfme.ios.template_debug.arm64.dylib",
    "macos": "openbfme.macos.template_debug.arm64.dylib",
    "android": "openbfme.android.template_debug.arm64.so",
    "android-emulator": "openbfme.android.template_debug.x86_64.so",
    "windows": "openbfme.windows.template_debug.x86_64.dll",
}
IOS_MINIMUM = "16.0"  # oldest device version
IOS_SDK = 26           # oldest SDK that Godot 4.7.2's iOS template links with


def options(target: str) -> list[str]:
    if target == "ios":
        if not MAC:
            raise BuildError("the iOS library can only be built on a Mac with Xcode")
        p = subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True, text=True)
        if p.returncode:
            raise BuildError("Xcode's iOS SDK was not found. Open Xcode once, then see README step 2 (xcode-select)")
        sdk = subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], capture_output=True, text=True).stdout.strip()
        if int(sdk.split(".")[0] or 0) < IOS_SDK:
            raise BuildError(f"Xcode {IOS_SDK} or later is needed (this one has the iOS {sdk} SDK); Godot's iOS files use it")
        # the full path: OpenBFME's build passes a bare SDK name straight to the compiler
        return ["-DCMAKE_SYSTEM_NAME=iOS", "-DCMAKE_SYSTEM_PROCESSOR=arm64", f"-DCMAKE_OSX_SYSROOT={p.stdout.strip()}", "-DCMAKE_OSX_ARCHITECTURES=arm64",
                f"-DCMAKE_OSX_DEPLOYMENT_TARGET={IOS_MINIMUM}"]
    if target == "macos":
        if not MAC or platform.machine() != "arm64":
            raise BuildError("this needs a Mac with Apple silicon (M1 or later)")
        return ["-DCMAKE_OSX_ARCHITECTURES=arm64"]
    if target in ("android", "android-emulator"):
        ndk = next(iter(sorted((TOOLS / "ndk").glob("android-ndk-*"))), None)
        if ndk is None:
            raise BuildError("unpack the Android NDK r28c into toolchain/ndk")
        return [f"-DCMAKE_TOOLCHAIN_FILE={(ndk / 'build/cmake/android.toolchain.cmake').as_posix()}", f"-DANDROID_ABI={'arm64-v8a' if target == 'android' else 'x86_64'}",
                "-DANDROID_PLATFORM=android-28", "-DANDROID_STL=c++_static"]
    llvm = (TOOLS / "llvm/bin").as_posix()
    return [f"-DCMAKE_C_COMPILER={llvm}/x86_64-w64-mingw32-clang.exe", f"-DCMAKE_CXX_COMPILER={llvm}/x86_64-w64-mingw32-clang++.exe",
            f"-DCMAKE_RC_COMPILER={llvm}/x86_64-w64-mingw32-windres.exe"]


def build_engine(target: str, out: Path) -> dict:
    if not (OPENBFME / "engine/CMakeLists.txt").exists():
        raise BuildError("OpenBFME is missing; run: python -m bfmeport setup")
    folder = out.resolve() / ("win" if target == "windows" else target)
    for args in (["-S", OPENBFME / "engine", "-B", folder, "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DOPENBFME_BUILD_TESTS=OFF", *write_patches(out.resolve() / "engine-patches"), *options(target)],
                 ["--build", folder, "--target", "openbfme", "--", "-k", "0"]):
        try:
            code = subprocess.run(["cmake", *args], cwd=ROOT).returncode
        except FileNotFoundError:
            raise BuildError("cmake is missing; run: python -m pip install -r requirements.txt") from None
        if code:
            raise BuildError(f"the {target} engine build failed; the first error is above")
    library = BIN / OUTPUT[target]
    if not library.exists():
        raise BuildError(f"the build finished but did not write {library.name}; found: {sorted(p.name for p in BIN.glob('*'))}")
    return {"library": str(library), "bytes": library.stat().st_size}
