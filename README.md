<div align="center">

<img src="docs/screenshots/hero-banner.png" alt="Tuck Me — Spatial Liquid Glass Clipboard Desk & Capture Studio for macOS" width="100%" />

# Tuck Me

**A clipboard you actually remember to use.**  
*A Spatial Liquid Glass clipboard desk, unified capture & 2D scrolling studio, and file ledge for macOS 26 / 27.*

[![macOS 26+](https://img.shields.io/badge/macOS-26%20%2F%2027%20Liquid%20Glass-0A84FF?style=flat-square&logo=apple&logoColor=white)](https://github.com/joewilsonai/tuck-me/releases/latest)
[![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?style=flat-square&logo=swift&logoColor=white)](https://swift.org)
[![Footprint](https://img.shields.io/badge/RAM-18.1%20MB%20%C2%B7%200%20Leaks-34D399?style=flat-square)](#performance--privacy)
[![License: MIT](https://img.shields.io/badge/License-MIT-A855F7?style=flat-square)](LICENSE)

[**Website (tuckme.joewilson.ai)**](https://tuckme.joewilson.ai) · [**Download DMG (Direct)**](https://github.com/joewilsonai/tuck-me/releases/latest) · [**Customize with AI**](docs/CUSTOMIZE_WITH_AI.md) · [**AGENTS.md**](AGENTS.md) · [**Direct vs. App Store**](#direct-vs-mac-app-store-flavors) · [**Security**](SECURITY.md)

</div>

---

## Why Tuck Me Exists

Most clipboard managers fail the exact same way: they hide behind a menu bar icon or a shortcut you forget when you're in flow, so you end up dumping snippets into a scratch note anyway.

**Tuck Me** sits as a whisper-thin optical light sliver along your screen edge. Bump the edge, drag a file onto it, copy twice in a row, wiggle your mouse over a selection, or tap `⌥V` — and your recent work fans out as **independent floating Liquid Glass tiles** with your live desktop refracting cleanly between every card.

Pure native **Swift, SwiftUI, AppKit, `ScreenCaptureKit`, `Vision`, `CoreImage`, and SQLite WAL**.  
**Zero external dependencies. Zero network requests. Zero telemetry.**

---

## Copy Once to Peek. Wiggle to Grab.

<img src="docs/screenshots/wiggle-peek.png" alt="Stage-1 Smart Confirmation Peek and FilePane-style Wiggle Cursor Action Pill" width="100%" />

- **Stage-1 Smart Confirmation Peek:** Single `⌘C` slides a compact floating Liquid Glass card out of your edge sliver for `2.8s` with source app icon + 1-tap `Pin` · `Edit` · `Markup` · `Paste OCR` · `Clean URL` · `Plain` · `Queue`.
- **Gather Burst → Deal & Merge Queue:** Copy 2+ items within 10 seconds and the Spatial Deck blooms automatically with them staged — hit **Deal Next (`#1`)** to paste `1 → 2 → 3` in sequence, or **Merge All** to drop them as one block.
- **FilePane-Style Wiggle Triggers:**
  - **Drag-Wiggle:** Shake your mouse while dragging a file, screenshot, or text → blooms a *"Drop to Tuck Me"* pill right beside your cursor and opens the edge strip.
  - **Selection-Wiggle:** Highlight text or select a file and wiggle horizontally → pops a floating cursor action strip (`Pin · Plain / Clean URL / Pretty JSON / Markup · Queue · Share · Desk`).
- **True Native Drag-Out (`NSDraggingSource`):** Drag screenshots (`.png` file URL + raw PNG/TIFF), Finder files, URLs, color swatches, or text straight out of Tuck Me into Chrome, Slack, Finder, Messages, Mail, or Notes.

---

## Auto-Blends With Your Wallpaper

<img src="docs/screenshots/glass-studio.png" alt="Glass Appearance Studio with Ultra-Airy, Obsidian Prismatic, and Auto-Blend Wallpaper Tinting" width="100%" />

- **Three Sculpted Glass Materials:** **Ultra-Airy** (`Glass.clear` spatial lensing + Fresnel rims), **Smoked Obsidian** (deep dark glass + prismatic angular rim), and **System** (native macOS 27 adaptive glass).
- **Auto-Blend Wallpaper Tinting:** Samples your active desktop wallpaper's dominant vibrant hue (100% App-Store-safe via `NSWorkspace.desktopImageURL`, automatically updating as you switch Spaces or monitors) — or pick from 6 jewel swatches, a full macOS Color Picker, and a live Tint Strength slider.
- **Artifact-Specific Cards:** Edge-to-edge full-bleed photographic plates, luminous full-card **Color Jewels**, smoked **Obsidian Code Slabs**, **Editorial Links** with 1-click `?utm_*` / `fbclid` / `gclid` tracker stripping, inline **Quick Notes**, and an animated radial-ring **60s Auto-Secret Shield**.

---

## Unified `⇧⌘4` Viewfinder, Live 2D Scrolling Stitch & Vision OCR

- **One Shortcut (`⇧⌘4` Direct / `⇧⌥4` App Store):** Drag any region with precision rule-of-thirds guides and 8 adjustable pearl handles → floating Liquid Glass action bar gives you **`Snap ↵`** · **`Scroll`** · **`OCR`** · **`Markup`**.
- **CleanShot-Grade Click-Through Scrolling Capture:** Click **`Scroll`** and scroll naturally with your trackpad or mouse inside the click-through glowing frame (or tap **`Auto`** on Direct builds). Powered by **2D normalized grayscale strip correlation**, **automatic sticky-header & sticky-footer stripping**, and a **live growing stitched mini-preview**.
- **On-Device Apple Vision OCR:** Every screenshot is automatically indexed locally so you can search text *inside* screenshots or paste extracted text in one click.
- **Inline Markup Studio:** Vector arrows, boxes, irreversible `CoreImage` `CIPixellate` privacy redaction, and full-Retina crop.

---

## Performance & Privacy

Verified with `swift test`, `/usr/bin/leaks`, and automated App Store binary audits on macOS 27:

- **`18.1 MB`** physical memory footprint (`18.6 MB` peak) · **`0` leaked bytes**
- **Event-driven edge tracking:** zero 10Hz polling wakeups when your pointer is still; clipboard polling pauses automatically on display sleep; secret countdown timer only runs when an active 60s secret exists
- **Off-main-thread `ImageIO` thumbnail cache** (24 MB bounded `NSCache` + memory-pressure eviction) for locked 120Hz scrolling even with 6,000px+ scrolling captures
- **1,000-clip SQLite WAL benchmark:** batched insert, reload, text & OCR search, and batch eviction complete in **`0.216s`**
- **60-Second Auto-Secret Shield:** automatically detects API keys (`sk-`, `AIza`, `ghp_`, `xoxb-`, `AKIA`), PEM private keys, JWTs, Luhn-valid payment cards, and concealed password-manager copies — visually masked and auto-shredded after 60s
- **30-day rolling unpinned history** · **pinned staples forever** · **automatic 500 MB media cap** · **100% local in `~/Library/Application Support/TuckMe`**

---

## Direct vs. Mac App Store Flavors

One clean open-source codebase builds both a full-power Direct release and a 100% App Sandbox-compliant Mac App Store binary (`-DMAC_APP_STORE`, audited for zero private APIs and zero forbidden subprocesses):

| Feature | Direct (Website / GitHub DMG) | Mac App Store (App Sandbox) |
| --- | :---: | :---: |
| Spatial Liquid Glass Deck & Auto-Blend Wallpaper Tint | ✓ | ✓ |
| Unified Viewfinder (`Snap`, `Scroll`, `OCR`, `Markup`) | ✓ (optional `⇧⌘4` takeover) | ✓ (`⇧⌥4`) |
| Live 2D Scrolling Capture (Manual Trackpad/Wheel) | ✓ | ✓ |
| Optional Hands-Free Auto-Scroll | ✓ | — |
| Native Multi-Format Drag-Out to Any App | ✓ | ✓ |
| 1-Click Auto-Paste (via Accessibility) | ✓ | Copy on click (`⌘V`) |
| Drag-Wiggle Drop Pill | ✓ | ✓ |
| Selection-Wiggle Action Pill | ✓ | Quick-Summon Wiggle Pill |
| On-Device Vision OCR & 60s Auto-Secret Shield | ✓ | ✓ |
| Native `SMAppService` Launch at Login | ✓ | ✓ |

---

## Customize Tuck Me With Any AI Coding Agent

Tuck Me is **Agent-Ready** out of the box. It ships with [`AGENTS.md`](AGENTS.md) (plus a [`CLAUDE.md`](CLAUDE.md) bridge) containing the exact file-to-feature map, hard-won macOS 26/27 Liquid Glass invariants, App Store sandbox boundaries, and build/test checks — so **Antigravity, Claude Code, Codex, Cursor, Windsurf, or Copilot** can safely modify Tuck Me for you even if you've never written Swift.

**Paste this starter prompt into your coding agent:**

> Clone `https://github.com/joewilsonai/tuck-me` into `~/CodingProjects/tuck-me`, read `AGENTS.md`, verify `swift test` passes, and then ask me what I want to customize about Tuck Me. After every change, rebuild and relaunch `~/Applications/Tuck Me.app` for me automatically.

Browse **11 ready-to-paste beginner-to-advanced recipes** (custom glass themes, custom app icons, new 1-click transform pills, app blocklists, custom Secret Shield rules, new artifact cards, and PR verification) in [**`docs/CUSTOMIZE_WITH_AI.md`**](docs/CUSTOMIZE_WITH_AI.md).

---

## Building from Source

Requires **macOS 26.0+** and **Xcode / Swift 5.10+**.

```bash
git clone https://github.com/joewilsonai/tuck-me.git
cd tuck-me

# Run the full XCTest suite (secrets, transforms, 1,000-clip SQLite benchmark, 2D stitcher, wiggle)
swift test

# Build & install Direct flavor to ~/Applications/Tuck Me.app
./scripts/install-app.sh --flavor direct

# Package a compressed drag-to-Applications DMG
./scripts/build-dmg.sh

# Build & audit the App Sandbox Mac App Store flavor
./scripts/build-appstore-pkg.sh
```

To sign with a specific Apple Developer identity, set `TUCKME_SIGN_ID="Developer ID Application: Your Name (TEAMID)"` (defaults to your local Apple Development cert or ad-hoc `-`).

---

## Architecture

- [`Sources/TuckMeCore/`](Sources/TuckMeCore/) — Pure testable library (`CoreModels`, `SecretDetector`, `SmartClassifier`, `SmartTransforms`, `ClipDatabase`, `LiveVerticalStitcher`, `WiggleAnalyzer`)
- [`Sources/TuckMe/`](Sources/TuckMe/) — macOS 27 Liquid Glass Spatial UI, `ScreenCaptureKit` viewfinder & live scroll HUD, transparent `NSDraggingSource` overlay, `MarkupStudio`, `AmbientChromaSampler`, `SMAppService` Launch at Login
- [`Tests/TuckMeCoreTests/`](Tests/TuckMeCoreTests/) — Unit, sticky-header 2D seam stitch, wiggle false-positive, and 1,000-clip stress tests
- [`Marketing/`](Marketing/) — Ready-to-paste [App Store Connect & Website copy](Marketing/APP_STORE_COPY.md) and `2880×1800` Retina hero slides

## License

MIT — Copyright © 2026 Joe Wilson. See [`LICENSE`](LICENSE).
