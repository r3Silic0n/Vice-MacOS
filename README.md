# VICE 3.11 for macOS, with a native Aqua interface

The [VICE](https://vice-emu.sourceforge.io) 3.11 Commodore emulators as native
Apple Silicon applications with a real Mac interface (AppKit), by r3Silic0n.
VICE itself is the work of the VICE team; this is an unofficial version, so please
do not report its problems to them.

**Emulators:** x64sc (C64), x128, xvic (VIC-20), xplus4 (Plus/4, C16), xpet,
xcbm2, xcbm5x0, xscpu64, x64dtv and vsid (SID player).

## What is native

- Menu bar with every function of the emulators, and a settings window (⌘,)
- Disk and tape panels: files, the contents of the selected image next to them,
  autostart of any program, drag and drop from the Finder
- Cartridge panel with the header and the chips of the image
- Keyboard shortcuts that can be changed in the settings window
- Status bar with the drives and the tape, each with its own menu
- Monitor in its own window, with command history
- PNG screenshots to the Desktop (⌥⌘S), live window resizing, soft reset (⌘R)

Requires macOS 11 or later on an Apple Silicon Mac. The applications are not
notarized by Apple, so run `xattr -cr <folder>` once after unzipping them.
More in [macos/README.txt](macos/README.txt), with the list of changes.

## Source

The first commit is the unmodified 3.11 source, everything after it is this version.
The new code is in `src/arch/sdl/cocoa_*`; it sits on top of the SDL2 port and is
enabled with `--enable-cocoaui`.

    ./autogen.sh
    ./configure --enable-sdl2ui --enable-cocoaui
    make

The applications are cross-built on Linux with
[macos/cross-build.sh](macos/cross-build.sh). A build on a Mac should work with the
commands above, but has not been tried yet.

## License

GNU GPL version 2 or later, see [COPYING](COPYING). The original VICE readme is
[README](README).
