<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="WinSnap icon">
</p>

<h1 align="center">WinSnap</h1>

<p align="center">Windows 11-style window snapping for macOS, built for the mouse.</p>

<p align="center">
  <img src="docs/snap-assist-full.png" alt="A window snapped to the left half while Snap Assist offers live previews of other windows for the right half">
</p>

WinSnap is a small menu bar app. Drag a window to a screen edge and it snaps into place,
the way it does on Windows: halves, thirds on ultrawide screens, a layouts bar at the top
edge, Snap Assist to fill the empty space, and resizing that moves neighbouring windows
together. No keyboard shortcuts to learn.

## Features

**Drag to snap.** Drag a window by its title bar and let go at an edge. A translucent
preview shows where it will land.

| Drag to | Result |
| --- | --- |
| Left or right edge | Left or right half |
| Left or right edge, right in a corner | Quarter in that corner |
| Top edge | Maximize, and the layouts bar drops down |
| Bottom edge, on an ultrawide screen | Left, centre or right third |

**Layouts bar.** Touching the top edge drops down a bar of layouts. Move onto a cell and
let go to snap there: halves, 2/3 + 1/3, 1/3 + 2/3, plus thirds and 1/4 + 1/2 + 1/4 on
ultrawide screens (a quarters grid on regular ones).

**Snap Assist.** After a snap, the empty space shows your other windows. Click one to fill
it; Esc or a click elsewhere closes it. With Screen Recording allowed, the tiles are live
previews of each window; otherwise they show the app icon and title.

<img src="docs/snap-assist.png" width="560" alt="Snap Assist showing live previews of Safari, Finder and System Settings">

**Linked resizing.** Drag the edge between two snapped windows and the neighbour follows.
While you drag, the windows are covered by a blur with their app icon, like Windows, so
slow apps never look torn.

**Dock like a taskbar.** The Dock stays visible until you snap a window, then hides so
snapped windows get the full height. Drag a snapped window out and it comes back. Your own
Dock setting is restored when WinSnap quits.

**Unsnap to restore.** Dragging a snapped window away gives it back its earlier size.

Everything can be switched on or off from the menu bar icon, along with edge sensitivity,
the gap between windows and launch at login.

## Requirements

- macOS 13 Ventura or later (live previews in Snap Assist need macOS 14 Sonoma or later)
- Apple's Command Line Tools: `xcode-select --install` (or full Xcode)

## Install

Takes about five minutes. No Xcode, no Apple account.

1. **Open Terminal** (press ⌘ Space, type Terminal, press Return).
2. **Install Apple's free developer tools** (skip if you've done this before):
   ```bash
   xcode-select --install
   ```
   Click **Install** in the window that appears and wait for it to finish.
3. **Download and install WinSnap** by pasting this and pressing Return:
   ```bash
   git clone https://github.com/panav-codes/winsnap.git && cd winsnap && ./scripts/build-app.sh --install
   ```
   WinSnap opens by itself and its icon appears in the menu bar.
4. **Allow Accessibility.** When macOS asks, open **System Settings > Privacy & Security >
   Accessibility** and switch on **WinSnap**. Snapping starts within a second.
5. **Turn off macOS's own tiling** so the two don't fight: **System Settings > Desktop &
   Dock**, under Windows, switch off the three "Drag windows…" / "Hold ⌥ key…" tiling options.

That's it. Drag any window to a screen edge.

**Optional extras** (all from the WinSnap menu bar icon):

- **Launch at login**: tick it so WinSnap starts with your Mac.
- **Live window previews in Snap Assist**: choose **Show window previews in suggestions…**
  and allow **Screen Recording** (macOS 14 or later).
- Quit any other window manager you use (Rectangle, Magnet, Swish and so on).

### Updating

```bash
cd winsnap && git pull && ./scripts/build-app.sh --install
```

macOS ties permissions to an app's signature, so after an update it may ask for
Accessibility again. To avoid that, run this once before you build (it creates a private
signing certificate in your keychain, used only on your Mac; enter your password and click
**Always Allow** if asked):

```bash
./scripts/make-signing-cert.sh
```

## Troubleshooting

- **Nothing snaps.** Check the menu says "WinSnap is running". If it keeps asking for
  permission while WinSnap is ticked, remove WinSnap from the Accessibility list with −,
  add it again with +, and relaunch.
- **Windows snap twice or jump.** macOS tiling or another window manager is still on.
- **Top edge fights the menu bar.** Turn off "Drag windows to menu bar to fill screen".
- **Bottom edge opens the Dock instead of thirds.** With the Dock on auto-hide at the
  bottom, both react to that edge. Move the Dock to a side, or turn off bottom-edge thirds
  in the menu.

## How it works

WinSnap is a Swift Package (no Xcode project). It watches mouse drags with global event
monitors, moves and resizes other apps' windows through the Accessibility API, draws its
previews and Snap Assist in borderless panels, and captures window previews with
ScreenCaptureKit. `scripts/build-app.sh` turns the build into a signed `.app`.

## Licence

MIT, see [LICENSE](LICENSE). WinSnap is an independent project and is not affiliated with
Microsoft or Apple.
