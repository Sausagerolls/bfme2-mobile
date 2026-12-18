# BFME2 Mobile

Run **your own copies** of The Battle for Middle-earth II and The Rise of the Witch-king on a phone or
tablet, with touch controls.

This project adds a phone layer and build tools to [OpenBFME](https://github.com/Open-BFME/openbfme-godot),
an open-source engine (GPL-3.0, C++ and Godot) that reads the original game files.

**You must own both games.** Nothing here contains or downloads game files, and piracy is not supported.
OpenBFME's own launcher offers a download of the games; it is not used here. This is an unofficial fan
project, not affiliated with or endorsed by EA, the OpenBFME team or any rights holder.

## Status: experimental

| | |
|---|---|
| Prepare game files on a PC | Works with English BFME2 1.06 + Witch-king 2.01 |
| Touch gestures | Work in a real skirmish on a PC, using simulated touches |
| Android | The app builds. It has never been run on a phone |
| iOS | Builds on a GitHub-hosted Mac with Xcode 26, unsigned. **Never run on an iPhone or iPad** |
| Finger-sized battle buttons | Work in the same PC test, at phone and tablet shapes |
| Finger-sized menus | Not started; menus are the original size |

## iOS: what you need

**Computer and accounts**

- [ ] A Mac with Apple silicon (M1 or later) that can run Xcode 26, with about 80 GB free
- [ ] [Xcode](https://apps.apple.com/app/xcode/id497799835) **26 or later**, opened once so it installs its iOS components
- [ ] An Apple Account, added in Xcode > Settings > Accounts. A free one is enough to test on your own
      device, but the app stops opening after 7 days until you install it again. The paid Apple Developer
      Program removes that limit
- [ ] Your 10-character Team ID (see below)

**Device**

- [ ] An iPhone or iPad with iOS 16 or later and at least 12 GB free. Choose the one with the most memory:
      the game's textures are not converted for phones yet, so memory use will be high
- [ ] A USB cable
- [ ] Developer Mode on: Settings > Privacy & Security > Developer Mode (it appears after the device has
      been connected to Xcode)

**Tools on the Mac**

- [ ] [Homebrew](https://brew.sh), then `brew install python@3.12 git git-lfs`
- [ ] CMake, Ninja, Godot 4.7.2 and OpenBFME: the steps below fetch these

**Game files**

- [ ] The Battle for Middle-earth II, patched to 1.06, and The Rise of the Witch-king, patched to 2.01, both
      in English, installed on a Windows PC
- [ ] The bundle made on that PC (about 8.3 GB), and a way to move it to the Mac, such as an
      exFAT USB drive

## iOS: steps

**1. On the Windows PC: prepare the game files** (Python 3.12 and Git needed)

    python -m venv .venv
    .venv\Scripts\python -m pip install -r requirements.txt
    .venv\Scripts\python -m bfmeport setup
    .venv\Scripts\python -m bfmeport phone
    .venv\Scripts\python -m bfmeport bundle

This writes `out\bfme-game-files.tar` (about 8.3 GB) and a small `.sha256` file. Copy both to the Mac; the
drive must be exFAT, as FAT32 cannot hold files over 4 GB. On the Mac, in the folder with both files:

    shasum -a 256 -c bfme-game-files.tar.sha256     # should say OK
    tar -xf bfme-game-files.tar                     # makes the "game" folder

Your installed games are only read, never changed.

**2. On the Mac: get the tools**

    xcode-select -p                 # should print a path inside Xcode.app
    git clone https://github.com/Sausagerolls/bfme2-mobile.git
    cd bfme2-mobile
    python3.12 -m venv .venv
    source .venv/bin/activate
    python -m pip install -r requirements.txt
    python -m bfmeport setup        # about 1.5 GB, checksums verified

If `xcode-select -p` prints a CommandLineTools path, run
`sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`.

**3. Build the engine and the Xcode project**

    python -m bfmeport engine macos   # Godot needs this copy to export the project
    python -m bfmeport engine ios
    python -m bfmeport app ios --team YOURTEAMID --bundle-id com.yourname.bfme
    open out/xcode/bfme.xcodeproj

**4. Install it.** In Xcode, choose your device at the top, tick *Automatically manage signing* under Signing
& Capabilities, and press Run. With a free account, also approve the app on the device in Settings > General
> VPN & Device Management.

**5. Copy the game files.** Open the app once and close it. In Finder, select the device, open the Files tab
and drag the `game` folder onto the app. It must contain `bfme2` and `rotwk`. Open the app again.

### Find your Team ID

Paid account: [developer.apple.com/account](https://developer.apple.com/account) > Membership details. Free
account: in Xcode, set a team on any project once, then open Keychain Access, find the *Apple Development*
certificate, choose Get Info and read **Organizational Unit**.

### If something fails

The export log is `out/app-ios.log`. Likely first problems: code in OpenBFME that iOS does not allow,
graphics effects the phone cannot draw, and running out of memory while loading a map.

## Touch controls

| Gesture | Action |
|---|---|
| Tap | Select, or give an order |
| Double tap | Double-click |
| Drag | Move the camera |
| Pinch / twist | Zoom / rotate |
| Hold, then drag | Selection box |
| Two-finger tap | Cancel or deselect |
| Hold a large button | Show its description without pressing it |

In a battle, large copies of the small round buttons appear: menu, powers and objectives at the top left, and
the selected unit's or building's commands at the bottom right. They are about 9 mm wide where the screen
allows. Touches that land just beside other small round controls are moved onto them.

They live in `phone/` and use OpenBFME's existing camera and mouse functions, so its code is not modified.

## Android

Needs the Android NDK r28c in `toolchain/ndk`, the Android SDK (build-tools 36, platform 36) in
`toolchain/sdk` and a JDK 17 in `toolchain/jdk`. Currently Windows only.

    python -m bfmeport engine android
    python -m bfmeport app android

Game files go in `/storage/emulated/0/Android/data/org.bfmeport.phone/files/game`.

## Tests

    python -m unittest discover -s tests -t .
    <godot> --headless --path phone -s tests/run.gd

`python -m bfmeport touchtest` plays a real skirmish on a Windows PC. Add `--size 1024x768` for a
tablet's shape. It needs your games and the Windows engine
(`python -m bfmeport engine windows`, with llvm-mingw in `toolchain/llvm`).

## Privacy

The app turns off OpenBFME's crash uploads, update checks and player counts. Opening the game's Online
screen would still contact OpenBFME's servers.

## Licence and legal

GPL-3.0, see [LICENSE](LICENSE). Any app you share that includes OpenBFME must come with its source. Parts of
OpenBFME are based on decompiled game code, so consider the legal position before distributing builds. Never
commit, share or upload game files or the contents of `out/`.
