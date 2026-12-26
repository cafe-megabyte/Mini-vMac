<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/Images/AppIcon-Dark.png">
  <img src="Docs/Images/AppIcon-Light.png" width="160" alt="App icon">
</picture>

# Mini vMac for macOS

A fork of the emulator [Mini vMac](https://www.gryphel.com/c/minivmac/) by Paul C. Pratt, as a native Mac app

</div>

It emulates a **Macintosh 128K**, a **Macintosh Plus** and a **Macintosh II**. What needs a new build of the original Mini
vMac is a setting here: model, memory, resolution, colors, speed and disks.

- Copy and paste text, and exchange files through a folder, without additional software in the emulated Mac
- Full screen, and a window of any size
- Each disk image can be put back to its original state
- In English and German
- Pure AppKit, no dependencies, builds offline

While the app is running, the Dock shows the emulated model, in light and dark:

<div align="center">

| Macintosh Plus | Macintosh Plus, dark | Macintosh II | Macintosh II, dark |
|:-:|:-:|:-:|:-:|
| <img src="Mac/Dock%20Icons/Dock%20Plus.png" width="128" alt="Macintosh Plus"> | <img src="Mac/Dock%20Icons/Dock%20Plus%20Dark.png" width="128" alt="Macintosh Plus, dark"> | <img src="Mac/Dock%20Icons/Dock%20II.png" width="128" alt="Macintosh II"> | <img src="Mac/Dock%20Icons/Dock%20II%20Dark.png" width="128" alt="Macintosh II, dark"> |

</div>

## No Apple software

This project **does not contain any software by Apple**: no ROMs, no system software, no disk images. The app needs a ROM and
a startup disk from you. Please do not ask for them here.

## Building

Open `Mini vMac.xcodeproj` in Xcode 27 and run it. It needs macOS 27. Everything else is in the [guide](Docs/Guide.md).

## Thanks

This app would not exist without [Mini vMac](https://www.gryphel.com/c/minivmac/) by **Paul C. Pratt** and its contributors.
It descends from vMac by Philip Cummins and others, and its processor emulation from the Un\*x Amiga Emulator by Bernd
Schmidt. Many thanks to all of them! This is an unofficial fork, so please report problems with it here
and not to them.

## License

[GNU General Public License, version 2](LICENSE.txt), like Mini vMac itself.

Apple, Mac and Macintosh are trademarks of Apple Inc. This project is not affiliated with Apple.

Proudly generated with Claude.
