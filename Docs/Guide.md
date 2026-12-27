# Guide

How to build and use the app, and how the project is organized. See the [README](../README.md) for an overview.

| Model           | Processor | Memory        | Screen                                     | Systems   |
|-----------------|-----------|---------------|--------------------------------------------|-----------|
| Macintosh 128K  | 68000     | 128 KB, 512 KB | any size, black and white                 | 1 to 3    |
| Macintosh Plus  | 68000     | 1 to 4 MB     | any size, black and white                  | 1 to 7.5  |
| Macintosh II    | 68020     | 1 to 8 MB     | any size, up to millions of colors         | 6 and 7   |

## Building

Needs macOS 27 and Xcode 27, nothing else. There are no packages, no scripts to run first and nothing to download:
open `Mini vMac.xcodeproj` and run the scheme **Mini vMac Mac**. On the command line:

    xcodebuild -project "Mini vMac.xcodeproj" -scheme "Mini vMac Mac" -configuration Release build

ROMs and system software are not part of the project, they belong to Apple. Without them the app asks for files. To let
it download them at the first start, copy `Config/PrivateResourceURLs.example.h` to `Config/PrivateResourceURLs.h` and
enter the addresses of your own ZIP archives. If the project was built before, choose Product > Clean Build Folder, because
Xcode does not notice the new file. Git ignores this file. The addresses end up in the app, so do not publish an
app built with them.

- The archive with the ROMs has one file for each model. The app recognizes them by size and checksum, not by name.
- The archives with the disk images have one image each: one for the 128K, and one for the Plus and the II.

### Signing

If Xcode reports a missing certificate or team, choose your own team under Signing & Capabilities, or "Sign to Run
Locally". On the command line, add `CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=` to the command above.

### Version and build number

The version is in `Config/Version.xcconfig`. The build number is the time of the build. A pre-action of the scheme writes
it to `Config/BuildNumber.xcconfig` before each build, see `Scripts/bump_build_number.sh`.

### Tests

The scheme also runs the tests. One of them starts System 1 and needs `Mac 128K.ROM` and `System 1.img` in
`Tests/Resources`. Git ignores both. Without them the test is skipped.

## Using the app

The app keeps its files in `~/Library/Application Support/Mini vMac` (File > Show Data Folder in Finder).

- **Keyboard and mouse:** While the window is active, all shortcuts except the ones of macOS go to the emulated Mac. Hold
  down Fn (the Globe key) to use the menu bar of the app. Fn-F switches full screen on and off, and in full screen the
  mouse stays in the emulated Mac. The Emulator menu can also capture the shortcuts of macOS such as Command-Tab, if
  macOS allows it under Accessibility.
- **Original state:** Before a disk image is used for the first time, the app makes a copy of it, which takes almost no
  space on APFS. The settings for the disks can restore this state.
- **Disk images** can also be dropped on the window. Raw images and Disk Copy 4.2 images work.
- **Size of the screen:** If the resolution follows the window, restart the emulated Mac after changing the size of the
  window. Its own Restart command is enough. This also applies changed settings for the memory, the colors and the ROM.
- **Shut down the emulated Mac** before you quit, as you would with a real one.

### Exchanging files

The app makes a disk with the files of a folder, `Exchange` in the data folder or another one, and inserts it at the
start. This works without any software in the emulated Mac, with every system.

- New and changed files on the disk are copied to the folder a moment after the emulated Mac has written them.
- Files deleted on the disk go to the Trash when the disk is ejected.
- If a file has changed on both sides, both versions are kept.
- New files in the folder get onto the disk when it is made again: eject it, then choose File > Insert Exchange Disk.
- Type, creator and resource fork are kept, in the way macOS stores them.
- With a system that starts from an MFS disk (Macintosh 128K) the exchange disk has 400 KB and no folders.

### Clipboard

Copy and paste text between macOS and the emulated Mac as usual, with the keys or the Edit menus of both. This works with
all models and systems and needs no additional software in the emulated Mac.

- Text that is copied in the emulated Mac is on the clipboard of macOS immediately.
- The other way, the emulated Mac gets the text when you paste. macOS may ask whether Mini vMac may read the clipboard.
  Allow it permanently in System Settings under Privacy & Security, and programs also get the text without a paste command.
- Only text is exchanged, without fonts and styles. Characters that Mac OS Roman does not have are replaced.
- Texts must not be longer than 1/16 of the memory of the emulated Mac.
- Programs that only look at the clipboard when they become active may need a switch to another program and back.

### Colors

The Macintosh II starts in color. Its ROM can only draw with up to 256 colors, so with 16 or 32 bits per pixel it is black
and white for a moment, until the system has loaded 32-Bit QuickDraw. This is part of System 7 and an extension of System 6.
Without it the picture stays black and white.

### Speed

The Macintosh 128K runs at its original speed, the Macintosh Plus and the Macintosh II run as fast as your Mac allows,
unless you choose another speed.

While the emulated Mac only waits for input, it slows down, so that it does not keep a processor core of your Mac busy all
the time. If games or other programs run too slowly or not smoothly, turn off "Reduce processor load when idle" in the
settings. It then always runs at the chosen speed.

## How it is organized

| Folder          | Content                                                                                        |
|-----------------|------------------------------------------------------------------------------------------------|
| `Core/Upstream` | The hardware emulation of Mini vMac 36.04, with small changes                                   |
| `Core/Machine`  | The three models. Each one is compiled from one file that includes the upstream sources.        |
| `Core/Host`     | The interface to the app (`EmulatorCore.h`), in plain C without any user interface              |
| `Shared`        | Everything else that does not depend on AppKit: settings, disks, downloads, exchange disk, sound |
| `Mac`           | The Mac app, AppKit only                                                                        |
| `Tests`         | Tests for `Core` and `Shared`                                                                   |
| `Config`        | Version, build number, private addresses and signing                                            |
| `Docs`          | This guide and the pictures of the README                                                       |

An app for iOS needs a new folder with its user interface and a target that compiles `Core`, `Shared` and this folder.

Differences to upstream: memory size, resolution and color depth are variables instead of constants, the 68000 and the
68020 are in one program, the emulator can be stopped and started again in the same process, and all code compiles without
warnings. Four things are new:

- `Core/Host/GuestCalls.h` lets the emulated Mac call its own Toolbox when a program asks for the next event. The clipboard
  and the switch to thousands and millions of colors work this way.
- An error in the ROM of the Macintosh II is corrected in memory, in `ROMEMDEV.c`. It turned off the sound about one second
  after the sound driver was opened, and programs waiting for the end of a sound hung, such as the extension SoundMaster.
- `Core/Host/GuestTiming.h` keeps the timers going while the emulated Mac measures the speed of its processor. Above the
  original speed they stand still most of the time, so the result was wrong or 0. System 7.5 crashed with a division by
  zero when the Macintosh II was restarted.
- `Core/Host/GuestIdle.h` recognizes that the emulated Mac only waits, from the calls with which the Mac OS does so.

The texts of the app are in `Shared/Localizable.xcstrings`. Xcode adds new ones at each build.

## License

GNU General Public License, version 2 only, see `LICENSE.txt`. Files in `Core/Upstream` that differ from Mini vMac 36.04
say so at their beginning. The original source code is available from [gryphel.com](https://www.gryphel.com/c/minivmac/).
