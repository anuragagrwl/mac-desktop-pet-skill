---
name: mac-desktop-pet
description: >-
  Turns a photo of a user's pet (dog, cat, bunny, etc.) into a native macOS 13+
  Swift/AppKit desktop virtual pet app with 14 transparent pixel-locked PNG poses,
  smooth 60 fps walking, Dock Downloads fan & physical download-fetching,
  illustrated tricks, notch-safe fullscreen auto-hide, and zero-dependency Swift
  chroma-key matting. Use when a user shares a pet photo or asks to turn their
  pet into a Mac desktop companion.
---

# Mac Desktop Pet Creator

Turn any user-supplied pet photo (or character brief) into a polished, native **macOS 13+ Swift/AppKit desktop pet** that walks along the bottom of the screen, naps while they work, performs illustrated tricks, and fetches new downloads straight from their macOS Dock.

## Assets in This Skill
- **Prompt templates for all 14 poses:** [pose-prompts.md](./references/pose-prompts.md)
- **Zero-dependency Swift chroma-key → transparent PNG tool:** [chroma_to_png.swift](./scripts/chroma_to_png.swift)
- **Complete, tested macOS 13+ Swift/AppKit app template:** [app-template/](./resources/app-template/)

---

## Step 1: Canonical Character Sheet & Approval

1. Inspect the user's pet photo (note exact markings, fur/coat texture, ear shape, eye color, tail, and personality). If they did not provide a photo, ask for one or offer 4 distinct breed/style options first.
2. Generate a **16:9 3-pose character sheet** (Sitting, Walking facing right, Sleeping) on a solid pure white (`#FFFFFF`) background with **no text, borders, or floor shadows** in a soft painterly 3D-storybook style (no flat clip art, no thick uniform outlines, connected organic anatomy, large glossy eyes set low and wide).
3. Show the user the 3-pose sheet plus an **actual-size (~130 px wide) sitting preview on both light and dark backgrounds**.
4. **Stop and get approval** before generating the full 14-pose sprite set.

---

## Step 2: Generate All 14 Pixel-Locked Transparent PNG Poses

Follow the exact prompts and edit dependencies in [pose-prompts.md](./references/pose-prompts.md). Generate in small batches (2–3 concurrent image requests max) on a **flat, uniform `#00FF00` chroma-key green background** (no shadows, no floor, no text, no green spill; same 1:1 square canvas and character scale throughout):

1. **Base pose:** `01_sit` (sitting, facing 3/4 right, eyes open, gentle closed-mouth smile).
2. **Direct edits of `01_sit`** (only change face/paws so fur and silhouette stay pixel-locked):
   - `02_sit_blink` (eyes gently closed)
   - `03_sit_happy` (happy squinting eyes, open mouth/tongue)
   - `04_sit_yawn` (eyes shut, big sleepy yawn)
   - `trick_paw` (one front paw raised politely to shake)
3. **Walk cycle & action poses:**
   - `05_walk_1` (near front leg reaching forward, near back leg pushing back)
   - `06_walk_2` (**edited from `05_walk_1`**: legs passing under body)
   - `07_walk_3` (**edited from `05_walk_1`**: legs swapped to opposite stride)
   - `08_lie` (lying awake, chin up, eyes open, front paws forward)
   - `09_sleep` (curled up / sprawled peacefully asleep)
   - `10_held` (dangling limp in mid-air, NO hands visible, wide surprised eyes)
   - `grab_dig` (crouched low in front pawing eagerly, rump & tail raised — doubles as `trick_bow`)
   - `trick_beg` (sitting up tall on hind legs, both front paws tucked)
   - `trick_play_dead` (belly-up on back with paws curled in the air, eyes shut)

### Convert to Halo-Free Transparent PNGs

Compile `chroma_to_png.swift` once and convert every raw `#00FF00` output to a `1024 × 1024` transparent PNG + light/dark verification strip:

```bash
swiftc -O scripts/chroma_to_png.swift -o /tmp/chroma_to_png
/tmp/chroma_to_png <raw.jpg> <out_poses_dir>/<pose_name>.png <preview.png>
```

Inspect every light/dark preview image to verify zero green fringe, consistent scale, and faithful character likeness. *(Note: if the user's pet has green feathers/fur or bright green eyes, generate on `#FF00FF` magenta instead and adjust the excess-channel check in `chroma_to_png.swift`.)*

---

## Step 3: Assemble, Customize, and Test the macOS App

1. Copy [resources/app-template/](./resources/app-template/) to a new project directory (e.g. `Desktop<PetName>/`).
2. Copy all 14 transparent PNGs into `Resources/poses/` (and copy `grab_dig.png` to `trick_bow.png`).
3. Customize the template for the user's pet:
   - `Brain.swift`: set `Memory.name` default to the pet's name (and update `Speak` bubble text in `SpriteRig.swift` if not a dog, e.g., `"meow!"` / `"chirp!"`).
   - `main.swift`: update `status.button?.title` to a matching menu bar emoji (`🐶`, `🐱`, `🐰`, `🐦`, etc.).
   - `build.sh`: update `APP`, `CFBundleName`, `CFBundleIdentifier`, and `CFBundleExecutable` if desired.
   - Measure paw bottom Y of `01_sit.png` vs `05_walk_1.png` and adjust `groundAlignY` in `SpriteRig.swift` if needed so there is zero vertical pop when starting/stopping a walk.
4. **Verify before delivering:**
   ```bash
   swiftc -O -parse-as-library Brain.swift DownloadsWatcher.swift test/behaviour_test.swift -o /tmp/pt && /tmp/pt
   xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
     Brain.swift DownloadsWatcher.swift DownloadsFan.swift SpriteRig.swift main.swift -o /tmp/pet_bin
   ```
   Confirm **all behaviour tests pass** and compilation succeeds with **0 errors and 0 warnings**.
5. Instruct the user to build and launch with `bash build.sh` (and note that macOS will ask for **Downloads** folder permission on first launch for the press-and-hold Downloads fan and Dock download-fetching).
