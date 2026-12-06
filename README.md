# WinSnap

Windows 11-style window snapping for macOS, mouse first. A small menu bar app built on the
Accessibility API.

Plan and feasibility: [Windows-style window snapping for Mac](https://claude.ai/artifact/HE9YgNJ7bqfaTtqX1sLMSN)

## Phase 1: drag snapping (this version)

Drag a window by its title bar and let go at a screen edge:

| Drag to | Result |
| --- | --- |
| Left or right edge | Left or right half |
| Left or right edge, right in a corner (top or bottom 6%) | Quarter in that corner |
| Top edge, very left or right end | Top-left or top-right quarter |
| Top edge, middle | Maximize, and the layouts picker drops down (see below) |
| Bottom edge, on an ultrawide screen | Left, centre or right third, by where the cursor is |

A translucent preview shows where the window will land. Dragging a snapped window away
gives it back its earlier size, like Windows.

Menu bar icon settings: on/off, layouts picker, Snap Assist, resize blur, Dock hiding, restore size, bottom-edge thirds, edge sensitivity (2, 5 or
12 px), gap between windows (0, 4 or 8 px), launch at login.

Layouts picker: touching the top edge drops down a small bar of layouts, like Windows 11.
Move onto a cell and let go to snap there. On an ultrawide screen: halves, thirds, 2/3 + 1/3,
1/3 + 2/3 and 1/4 + 1/2 + 1/4. Let go at the top edge itself to maximize.

Snap Assist: after you snap a window to a half, a third or a layout cell, the empty
space shows your other windows. Click one to fill it; Esc or a click elsewhere closes it.
Tiles show app icons and titles; to see pictures of the windows instead, choose "Show
window previews in suggestions…" in the menu and allow Screen Recording (macOS 14+).

Linked resizing: once two or more windows are snapped, dragging the edge between them
resizes the neighbours too, for halves, thirds and quarters. The windows resize live
under a blur with their app icon while you drag, like Windows. Turn off "Blur windows while
resizing" to see them without the blur.

Dock like a taskbar: the Dock stays visible until you snap a window, then hides (snapped
windows use its space). Drag a snapped window out and the Dock comes back; any windows
still snapped keep their full height under it. Your own Dock setting is put back
when WinSnap quits. Toggle it in the menu.

Not yet: menu bar controls, keyboard shortcuts.

## One-time setup on the Mac

1. Install the Command Line Tools (`xcode-select --install`), or full Xcode.
2. Run `./scripts/make-signing-cert.sh` once. It creates a private code-signing
   certificate in your login keychain that the build script signs with, so macOS keeps
   the Accessibility and Screen Recording permissions between rebuilds. (Signing in to
   Xcode > Settings > Accounts with an Apple ID works too.)
3. In **System Settings > Desktop & Dock > Windows**, turn off:
   - Drag windows to left or right edge of screen to tile
   - Drag windows to menu bar to fill screen
   - Hold ⌥ key while dragging windows to tile
4. Quit Rectangle, Swish and Hammerspoon, and remove them from
   **System Settings > General > Login Items**.

## Build and run

```bash
git clone https://github.com/panav-codes/winsnap.git
cd winsnap
./scripts/build-app.sh --install
```

On first launch macOS asks for Accessibility permission. Open
**System Settings > Privacy & Security > Accessibility**, turn on **WinSnap**, and snapping
starts within a second (no restart needed). Then tick **Launch at login** in the WinSnap
menu.

To update later: `git pull && ./scripts/build-app.sh --install`.

## If something is off

- **Nothing snaps:** check the menu says "WinSnap is running". If it asks for permission
  even though WinSnap is ticked, remove WinSnap from the Accessibility list with −, then
  relaunch it and grant it again.
- **Windows snap twice or jump:** macOS tiling or another window manager is still on.
- **Top edge maximize fights the menu bar:** turn off "Drag windows to menu bar to fill
  screen" (step 3 above).
- **Bottom edge opens the Dock instead:** with the Dock on auto-hide at the bottom, both
  react to the bottom edge. Move the Dock to the left or right, or turn off bottom-edge
  thirds in the menu.

Please report what you see with a screenshot or short screen recording.
