<img src="assets/icon.svg" width="64" height="64" alt="">

# ResolveTrackpad

[Download for macOS](https://github.com/jorgegalician/davinci-macos-trackpad/releases/latest) · [Install](#install)

Native macOS menu bar utility that brings smooth, Ableton-like trackpad navigation and full [PinchZoom for Resolve](https://pinchzoomresolve.com/) functionality to **DaVinci Resolve** (Free & Studio).

## Features

- **Pinch-to-Zoom Everywhere**: Smooth two-finger trackpad pinch-to-zoom on the Edit, Cut, Fairlight, Color, Viewer, and Fusion pages (with automatic Fusion page detection).
- **Mouse Pointer or Playhead Zoom Center**: Automatically syncs DaVinci Resolve's native `View → Zoom Around Mouse Pointer` setting and lets you toggle on the fly with a customizable shortcut (default `⌃⌥⌘M`) plus a floating macOS HUD pill.
- **Shift + Pinch Track Height Zoom**: Hold `⇧` while pinching to resize vertical track heights smoothly.
- **Ableton-Style DAW Scrolling**:
  - **Smart / Strict Axis Lock** eliminates accidental vertical track jitter while swiping horizontally across time (and preserves the lock through macOS momentum/inertia coasting).
  - Independent **Horizontal** & **Vertical** scroll speed multipliers and direction inversion.
  - Optional **Ableton `⌘ + Scroll` to Zoom** modifier remap.
- **Twist to Scrub + Haptic Clicks**: Rotate two fingers like a jog wheel—slow twists step single frames (`←` / `→`) with Force Touch haptic clicks; fast flicks accelerate into 1-second jumps (`⇧←` / `⇧→`).
- **Double-Tap to Fit**: Two-finger double-tap toggles Zoom to Fit (`⇧Z`) and jumps right back.
- **Zero Background Bloat**: Menu bar only (`LSUIElement`), active exclusively when DaVinci Resolve is the frontmost window, with native Launch at Login (`SMAppService`).

## Install

Requires macOS 14 or later, on Apple silicon or Intel.

1. Open the [downloaded DMG](https://github.com/jorgegalician/davinci-macos-trackpad/releases/latest) and drag **ResolveTrackpad.app** to **Applications**. Eject the DMG and open the app from Applications.
2. The app is not notarized by Apple, so macOS blocks the first launch. If you trust the download, go to *System Settings → Privacy & Security*, scroll to **Security** and click **Open Anyway**. See [Apple's instructions](https://support.apple.com/en-us/102445).
3. Follow [First-Time Setup](#first-time-setup).

## Updates

Click **Check for Updates…** in the menu bar popover, or right-click the menu bar icon. On the second launch, the app asks whether to check automatically. When an automatic check finds a new version, an arrow appears next to the menu bar icon and nothing interrupts Resolve.

## Build from Source

Requires macOS 14+ and Xcode with a Swift 6 toolchain.

```bash
# Run all checks
./scripts/verify.sh

# Build & sign dist/ResolveTrackpad.app
./scripts/build-app.sh

# Build, install into /Applications, and launch
./scripts/build-app.sh --install --open
```

Without the release certificate, builds are ad-hoc signed. macOS then treats every rebuild as a new app, so you need to remove and re-add it under Accessibility each time. Maintainers: see [Releasing](docs/releasing.md).

## First-Time Setup

1. Launch `ResolveTrackpad.app` (it appears in your macOS menu bar as a pinch icon).
2. Grant **Accessibility** permission when prompted (*System Settings → Privacy & Security → Accessibility*). The gesture engine activates automatically the instant permission is granted.
3. For the most natural Ableton-like timeline navigation in DaVinci Resolve:
   - Enable **DaVinci Resolve → Preferences → User → UI Settings → 2D Timeline Scrolling**.
   - **View → Zoom Around Mouse Pointer** is automatically synced by ResolveTrackpad.
   - For **Double-Tap to Fit**, ensure **Smart zoom** is enabled in *System Settings → Trackpad → Scroll & Zoom*.
