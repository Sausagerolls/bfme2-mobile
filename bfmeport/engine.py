"""Build OpenBFME's engine library for one target."""
import subprocess
from pathlib import Path

from .errors import BuildError
from .tools import MAC, OPENBFME, ROOT, TOOLS

BIN = OPENBFME / "godot/bin"
OUTPUT = {
    "ios": "openbfme.ios.template_debug.arm64.dylib",
    "android": "openbfme.android.template_debug.arm64.so",
    "windows": "openbfme.windows.template_debug.x86_64.dll",
}
IOS_MINIMUM = "16.0"


def options(target: str) -> list[str]:
    if target == "ios":
        if not MAC:
            raise BuildError("the iOS library can only be built on a Mac with Xcode")
        return ["-DCMAKE_SYSTEM_NAME=iOS", "-DCMAKE_OSX_SYSROOT=iphoneos", "-DCMAKE_OSX_ARCHITECTURES=arm64",
                f"-DCMAKE_OSX_DEPLOYMENT_TARGET={IOS_MINIMUM}"]
    if target == "android":
        ndk = next(iter(sorted((TOOLS / "ndk").glob("android-ndk-*"))), None)
        if ndk is None:
            raise BuildError("unpack the Android NDK r28c into toolchain/ndk")
        return [f"-DCMAKE_TOOLCHAIN_FILE={(ndk / 'build/cmake/android.toolchain.cmake').as_posix()}", "-DANDROID_ABI=arm64-v8a",
                "-DANDROID_PLATFORM=android-28", "-DANDROID_STL=c++_static"]
    llvm = (TOOLS / "llvm/bin").as_posix()
    return [f"-DCMAKE_C_COMPILER={llvm}/x86_64-w64-mingw32-clang.exe", f"-DCMAKE_CXX_COMPILER={llvm}/x86_64-w64-mingw32-clang++.exe",
            f"-DCMAKE_RC_COMPILER={llvm}/x86_64-w64-mingw32-windres.exe"]


def build_engine(target: str, out: Path) -> dict:
    if not (OPENBFME / "engine/CMakeLists.txt").exists():
        raise BuildError("OpenBFME is missing; run: python -m bfmeport setup")
    folder = out.resolve() / ("win" if target == "windows" else target)
    for args in (["-S", OPENBFME / "engine", "-B", folder, "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DOPENBFME_BUILD_TESTS=OFF", *options(target)],
                 ["--build", folder, "--target", "openbfme"]):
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
