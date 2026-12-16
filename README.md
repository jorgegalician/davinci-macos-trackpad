<img src="assets/icon.svg" width="64" height="64" alt="">

# ResolveTrackpad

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

## Build & Install

Requires macOS 14+ and Xcode / Swift 6 toolchain.

```bash
# Run unit tests
swift test

# Build & ad-hoc sign dist/ResolveTrackpad.app
./scripts/build-app.sh

# Build, install into /Applications, and launch
./scripts/build-app.sh --install --open
```

## First-Time Setup

1. Launch `ResolveTrackpad.app` (it appears in your macOS menu bar as a pinch icon).
2. Grant **Accessibility** permission when prompted (*System Settings → Privacy & Security → Accessibility*). The gesture engine activates automatically the instant permission is granted.
3. For the most natural Ableton-like timeline navigation in DaVinci Resolve:
   - Enable **DaVinci Resolve → Preferences → User → UI Settings → 2D Timeline Scrolling**.
   - **View → Zoom Around Mouse Pointer** is automatically synced by ResolveTrackpad.
   - For **Double-Tap to Fit**, ensure **Smart zoom** is enabled in *System Settings → Trackpad → Scroll & Zoom*.
