# mac-desktop-pet (Agent Skill)

An AI agent skill that turns a photo of **your own pet** (dog, cat, bunny, bird, etc.) into a lightweight, native **macOS 13+ Swift/AppKit desktop virtual pet** — complete with 14 transparent pixel-locked poses, smooth 60 fps walking, a Dock-style Downloads fan, physical Dock download-fetching, and illustrated tricks.

![Example Shih Tzu Desktop Pet — Light & Dark Wallpapers](docs/hero_sheet.png)

### Illustrated Tricks & Dock Download-Digging
![Petting, Digging Downloads, Give Paw, Sit Pretty, and Play Dead](docs/tricks_and_dig_grid.png)

## What the Generated Mac App Does
- **Lives quietly at the bottom of your screen** above other apps without ever stealing keyboard focus; clicks on transparent space pass straight through (pixel-accurate alpha-mask hit-testing).
- **Calm, natural rhythm:** Faces inward toward your work, breathes/blinks while sitting, naps when you step away, greets you when you return, and auto-hides during full-screen apps (including notched MacBooks).
- **Interactive:** Click to pet (happy hop + hearts), drag & drop onto any display, right-click or use the menu bar icon for **Tricks** (`Give Paw`, `Sit Pretty`, `Play Dead`, `Play Bow`, `Speak`), **Quiet Mode**, sizing, rename, **Open at Login**, and **`⌃⌥P`** global hide/show.
- **Useful Downloads Companion:**
  - **Press & hold (0.35 s)** on your pet to fan out your 6 newest Downloads with `QuickLookThumbnailing` previews, Space Quick Look, and read-only (`.copy`) drag-and-drop into any app.
  - **Fetches new downloads:** When a download finishes, your pet sprints to your macOS Dock's Downloads stack, digs it out, and trots over beside your cursor holding the preview in its mouth.
- **100% Private:** Zero network calls, zero keylogging, never logs or modifies your files.

## Repo Layout
```text
skills/mac-desktop-pet/
├── SKILL.md                    # Agent workflow instructions
├── references/
│   └── pose-prompts.md         # Chroma-green (#00FF00) prompts for all 14 poses
├── scripts/
│   └── chroma_to_png.swift     # Zero-dependency Swift chroma-key + despill PNG converter
└── resources/
    └── app-template/           # Complete, tested macOS 13+ Swift/AppKit app + 42 tests
```

## Installing the Skill

### Antigravity (Global)
```bash
mkdir -p ~/.gemini/config/skills
cp -R skills/mac-desktop-pet ~/.gemini/config/skills/mac-desktop-pet
```

### Antigravity (Workspace / Project)
```bash
mkdir -p .agents/skills
cp -R skills/mac-desktop-pet .agents/skills/mac-desktop-pet
```

### Claude Code / Cursor / Codex
Copy `skills/mac-desktop-pet/` into your agent's skills directory (e.g. `~/.claude/skills/mac-desktop-pet` or `.claude/skills/mac-desktop-pet`).

## Usage
Upload a photo of your pet to your agent and say:
> *"Turn my pet in this photo into a Mac desktop pet named Mochi."*

The agent will generate a 3-pose preview sheet for approval, produce all 14 halo-free transparent PNGs, customize and verify the Swift/AppKit app, and give you a one-line `bash build.sh` to install and launch it.

## Requirements
- macOS 13+ with Xcode Command Line Tools (`xcode-select --install`)
- An agent with an image-generation tool (e.g. Nano Banana / Gemini / GPT Image)
