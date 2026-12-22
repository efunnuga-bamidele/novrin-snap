# Novrin Snap

Screenshots and screen recording for the Mac, with arrows, text, blur and text capture.

## What it does

- **Pictures** of an area, a window or the whole screen. The screen stands still while you choose; a window is then photographed by itself, with the parts behind other windows. A new picture is on the clipboard straight away and opens for marking up.
- **Marking up:** arrows, boxes, text, highlighting, blur, cover and crop, with undo. The original is never changed, and saving always makes a new file.
- **Copy text** from any part of the screen or from a picture. It uses the Live Text of macOS, on your Mac.
- **Recording** of an area, a window's place or the whole screen, with the Mac's sound and your voice if you want them. Snap's own windows are not in the recording. Needs macOS 15 or later. Before macOS 27, the Mac's sound and your voice become two sound tracks, and some players play only one.

| Shortcut | |
|---|---|
| ⌥⇧⌘3 | Whole screen |
| ⌥⇧⌘4 | Area or window |
| ⌥⇧⌘5 | Record; press again to stop |
| ⌥⇧⌘6 | Copy text from the screen |

They can be changed in Settings. macOS keeps its own ⇧⌘3, 4 and 5.

**Blur or cover?** Blur makes small print unreadable, but someone may still guess large letters. Use Cover for passwords and numbers: nothing of what is under it is in the copy or the file.

Nothing leaves your Mac. Pictures are kept only when you save them, in Pictures/Novrin Snap unless you choose another folder.

## Requirements

A Mac with Apple silicon and macOS 14 or later. macOS asks you to allow Snap under **Privacy & Security → Screen & System Audio Recording**.

## Building

Check out [novrin-kit](https://github.com/efunnuga-bamidele/novrin-kit) next to this folder, then:

```bash
cd macos
swift test
../../novrin-kit/scripts/package-app.sh .
```

In a debug build, `NOVRIN_SELFTEST=<folder>` drives choosing and marking up with made-up pictures.

MIT licence.
