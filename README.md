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
| Android | Plays a skirmish on a Samsung phone with Android 17 and 8 GB of memory. Long battles and the campaign are untested |
| iOS | Plays a skirmish on an iPhone 15 Pro Max. Selecting an enemy with a double tap is tested on a Mac only. Long battles, the campaign and iPads are untested |
| Touch menus and battle buttons | Work in the PC and virtual phone tests, at phone and tablet shapes |

A battle used about 2.3 GB of memory on the virtual phone, so expect trouble on devices with 4 GB or less.

## The easy way: BFME Converter for Mac

A Mac app that does everything below for you. It checks what your Mac needs, tells you how to get what is missing, and then:

- **puts the game on your iPhone or iPad** by cable. An ordinary, free Apple Account is enough
- or **puts it on your Android phone** by cable. This is new: the conversion is tested, but not yet with a real phone
- or **makes a Mac app** with the game inside
- or **saves an `.ipa` file** for AltStore and similar installers

It needs a Mac with Apple silicon and macOS 14 or later, and Xcode 26 for an iPhone or an `.ipa`. For Android it fetches
Google's tools itself, once you accept their licence (about 1.3 GB), and needs 12 GB free the first time. To build it:

    git clone https://github.com/Sausagerolls/bfme2-mobile.git
    cd bfme2-mobile
    converter/build.sh          # makes "out/BFME Converter.app"

Give it your installed game folders, copied from the PC, or `bfme-game-files.tar`.

With a free account, Apple stops the app from opening after 7 days. Plug the phone in and press Install again: it is quick,
and saved games stay. The `.ipa` leaves the cutscenes in a separate folder, because AltStore cannot open files over 4 GB.

**Keep it from expiring.** An app you build yourself stops opening when its signing profile or certificate runs out, after a year with a
paid Apple developer account. Install [Renewal](https://github.com/Sausagerolls/renewal), a free tool for the Mac, and leave
**Keep it from expiring with Renewal** on. It gets a copy of the app and installs it again in time.
If its library is on a server, it also keeps your game files there, and can install both again.

What it makes contains your game files, so do not share it. The rest of this page is for doing the same by hand.

## BFME Converter for Windows

The same idea for a PC with 64-bit Windows 10 or 11. It finds your installed games, checks what is missing and says what to do next.
It is new: GitHub opens it and builds the Android app with it on a real Windows, but nobody has yet used it with a phone.

- **Android:** everything happens on the PC. It needs 14 GB free the first time, and fetches Google's tools (about 1.1 GB) once you
  accept their licence
- **iPhone:** Apple only allows the app to be built on a Mac, so one at GitHub does it. The converter shows the way, then copies
  the game files

To get it, sign in to GitHub, open the newest green run of
[Windows converter](https://github.com/Sausagerolls/bfme2-mobile/actions/workflows/windows.yml) and download `BFME-Converter-Windows`.
Unzip the whole folder and start *BFME Converter*. Windows may warn that it does not know the program: choose *More info* > *Run anyway*.
Or build it yourself with Python 3.12 and Git: `python converter/build_windows.py` makes it in `out\windows`.

**The iPhone app, step by step.** You need a free GitHub account and a free Apple Account.

1. Press *Fork* at the top of this page. In your fork, open *Actions*, allow workflows, choose *Build my iPhone app* and press
   *Run workflow*. After about half an hour, open the finished run, download `bfme-iphone` within a day and unzip it. It holds no
   game files. Do not share it: Apple's licence does not allow that, and while it is there, other people who are signed in to
   GitHub can also download it from a public fork. Delete it from the run once you have it.
2. Install iTunes and iCloud from Apple's website, not from the Microsoft Store, and [Sideloadly](https://sideloadly.io). Plug in the
   iPhone, drop `bfme-iphone.ipa` on Sideloadly, enter your Apple Account and press Start. On the phone, turn on Settings >
   Privacy & Security > Developer Mode, and approve your account under Settings > General > VPN & Device Management.
3. The converter now sees the app. Press *Copy the game*.

With a free account, repeat step 2 every 7 days with the same file. Your saved games and game files stay, as long as you do not
delete the app.

## Leaving the app during a battle

Phones close apps in the background to get memory back. The battle is therefore saved when you leave the app, and if the phone
has closed it, the next start goes straight back to that battle at the pause menu. This is for games on your own, not for
games with other people. If the app closes while loading it, the next start shows the main menu, with the battle among your saved games.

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

- [ ] The Battle for Middle-earth II, patched to 1.06, and The Rise of the Witch-king, patched to 2.01, in English
      or another language OpenBFME knows, installed on a Windows PC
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
| Tap | Select one of your units or buildings, or give an order |
| Double tap | Double-click. On an enemy, selects it instead of attacking |
| Drag | Move the camera |
| Pinch / twist | Zoom / rotate |
| Hold, then drag | Selection box |
| Two-finger tap | Cancel or deselect |
| Hold a large button | Show its description without pressing it |
| Android's Back | Close a screen, or open the pause menu |

**In a battle**, large copies of the small round buttons appear: menu, powers and objectives at the top left,
and the selected unit's or building's commands at the bottom right. They are about 9 mm wide where the screen
allows. Touches that land just beside other small round controls are moved onto them. There are also:

- **All** selects every fighting unit, **Base** moves the camera home, and **?** shows these controls
- **+** saves the selected units as a group, which gets a numbered button: tap to select them, tap twice to go
  to them, hold to save other units there

Powers you have taken get large buttons at the top right, clear of a phone's camera cut-out.

On the powers screen, the first tap on a power describes it and the second takes it.

Leaving the app during a battle pauses it.

**In menus**, small menus are enlarged by themselves. Pinch to enlarge the full ones, such as the skirmish
setup. Drag a list to scroll it. Tapping a text field opens the phone's keyboard.

The touch controls live in `phone/` and use OpenBFME's existing functions. The app is built from a copy of
OpenBFME's Godot project with a few small changes, all made in `bfmeport/app.py` and `bfmeport/scripts.py`:
one script that overflows a phone's stack, one shader that does not compile, the start-up and display
settings, and the text saying where to report problems. Please report problems with this app here, not to
OpenBFME.

A few engine files are also compiled from changed copies (`bfmeport/patches.py`): a tap on your own unit selects it
rather than walking there, the ring of buttons over a building is round on wide screens, and on iOS saved games go to
the app's Documents folder.

## Android

Use BFME Converter (above). On a Mac you can also run `python3 -m bfmeport convert --to android --source <your games> --device <phone>`,
with the phone's name from `python3 -m bfmeport android-phones --get`. An app made on one computer can only be updated from that computer.

By hand on Windows, without the converter, it needs the Android NDK r28c in `toolchain/ndk`, the Android SDK (platform-tools,
build-tools 36, platform 36) in `toolchain/sdk` and a JDK 17 in `toolchain/jdk`.

    python -m bfmeport phone            # prepare your game files
    python -m bfmeport engine windows   # Godot needs this copy; with llvm-mingw in toolchain/llvm
    python -m bfmeport engine android
    python -m bfmeport app android

On the phone (64-bit ARM, Vulkan, about 10 GB free): open Settings > About phone and tap *Build number* seven
times, then turn on *USB debugging* in Developer options. Connect it by USB, accept the question on its screen, and run:

    python -m bfmeport install

This installs the app and copies about 8.3 GB into its private storage. If it is interrupted, run it again and
it continues. Uninstalling the app also deletes the copied files and your saves.

The app icon is drawn for this project; its source is `art/icon.svg`.

## Tests

    python -m unittest discover -s tests -t .
    <godot> --headless --path phone -s tests/run.gd

`python -m bfmeport touchtest` plays a real skirmish on a Windows PC or a Mac, and `touchtest --menus` goes from the
main menu into a battle and back. Add `--size 1024x768` for a tablet's shape. It needs your games and the Windows engine
(`python -m bfmeport engine windows`, with llvm-mingw in `toolchain/llvm`) or the Mac one. On a Mac, name your prepared
game files with `--game game/bfme2 --rotwk game/rotwk`.

For a virtual phone (x86_64, Android 15), build with the target `android-emulator`. Adding `--play` to the
`app` command makes an app that runs the menu test by itself.

## Related projects

- [Generals Launcher](https://github.com/Sausagerolls/generals-launcher): Command & Conquer Generals and Zero Hour on iPhone, iPad, Android and Mac
- [C&C 3 Native](https://github.com/Sausagerolls/cnc3-native): Command & Conquer 3 Tiberium Wars and Kane's Wrath on iPhone, iPad, Android and Mac
- [Red Alert 3 Native](https://github.com/Sausagerolls/red-alert-3-native): Red Alert 3 and Uprising on iPhone, iPad, Android and Mac
- [Dawn of War Native](https://github.com/Sausagerolls/dawn-of-war-native): Dawn of War, Winter Assault, Dark Crusade and Soulstorm on iPhone, iPad and Mac
- [Renewal](https://github.com/Sausagerolls/renewal): keeps the iPhone and iPad apps you built yourself from expiring

## Privacy

The app turns off OpenBFME's crash uploads, update checks and player counts. Opening the game's Online
screen would still contact OpenBFME's servers.

## Licence and legal

GPL-3.0, see [LICENSE](LICENSE). Any app you share that includes OpenBFME must come with its source. Parts of
OpenBFME are based on decompiled game code, so consider the legal position before distributing builds. Never
commit, share or upload game files or the contents of `out/`.
