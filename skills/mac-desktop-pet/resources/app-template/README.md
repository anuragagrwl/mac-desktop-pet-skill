# DesktopPuppy (macOS 13+)

A lightweight, calm macOS desktop virtual pet featuring your fluffy Shih Tzu puppy.

## Features
- **Real transparent Shih Tzu PNG sprites** (`Resources/poses/`) with silky breathing, blinking, happy hops, yawning, and cozy sleeping — automatically picks up any additional poses (`05_walk_1.png`, `06_walk_2.png`, `07_walk_3.png`, `08_lie.png`, `10_held.png`) or full frame sequences (`walk_00.png`, `walk_01.png`, …) dropped into `Resources/poses/`.
- **Calm, non-irritating behavior:** Stays cozy in peripheral vision while you work, sleeps when you step away, greets you warmly when you return, and includes a **Quiet Mode (Stay Cozy)** menu toggle.
- **Pixel-accurate click-through:** Clicks on transparent space beside the puppy pass straight through to your browser and apps; clicks on him pet or drag him without stealing keyboard focus.
- **Notch-safe full-screen auto-hide:** Automatically hides during full-screen videos, games, and presentations without vanishing on normal desktop windows.
- **Zero privacy footprint:** No network calls, no keylogging, no screen capture — only saves `{ name, pets, favourite, size, quietMode }` locally in `UserDefaults`.

## Build & Run
```bash
bash build.sh
```
This compiles and installs `~/Applications/DesktopPuppy.app` and launches it. Look for **🐶** in your menu bar (or press `⌃⌥P` to hide/show him from any app).

## Run Behaviour Tests
```bash
swiftc -O -parse-as-library Brain.swift test/behaviour_test.swift -o /tmp/desktop_puppy_test && /tmp/desktop_puppy_test
```
