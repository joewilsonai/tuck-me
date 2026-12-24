# AGENTS.md — Coding Agent Guide for Tuck Me

Read this file first before modifying **Tuck Me**. It gives AI coding agents (Antigravity, Claude Code, Codex, Cursor, Windsurf, Copilot, Cline) the exact architecture map, hard-won macOS 26/27 Liquid Glass traps, App Store sandbox boundaries, and verification commands needed to make safe, high-craft changes.

---

## 1. What Tuck Me Is

**Tuck Me** is a pure-native **Swift 5.10 / SwiftUI / AppKit** clipboard manager, file shelf, and `ScreenCaptureKit` screenshot + live 2D scrolling capture + Apple Vision OCR studio for **macOS 26.0 / 27.x**.

- **Zero external dependencies:** Apple system frameworks + `libsqlite3` only. Do not add third-party Swift packages unless the user explicitly asks to fork with one.
- **100% local & offline:** Zero network calls, zero telemetry, zero analytics SDKs. Keep it that way.
- **Dual-flavor single codebase:**
  - **Direct flavor (default):** Full OS power (`⇧⌘4` capture takeover, Accessibility 1-click auto-paste, Selection-Wiggle action pill, optional Auto-Scroll).
  - **Mac App Store flavor (`-DMAC_APP_STORE`):** 100% App Sandbox (`Packaging/TuckMe-AppStore.entitlements`), zero private APIs, zero Accessibility/CGEvent calls.

---

## 2. File & Extension Map ("Change X → Edit File Y")

| If the user wants to change... | Edit these files | Key types / entry points |
|---|---|---|
| **Clip types, classification, Secret Shield rules, or 1-click transforms** | `Sources/TuckMeCore/CoreModels.swift` | `ClipKind`, `FilterLens`, `ClipItem`, `SecretDetector`, `SmartClassifier`, `SmartTransforms`, `TuckPaths` |
| **SQLite history storage, retention (30d), 500 MB cap, or search** | `Sources/TuckMeCore/CoreModels.swift`, `Sources/TuckMe/StoreAndPrefs.swift` | `ClipDatabase`, `ClipStore` |
| **Live 2D scrolling screenshot stitching or sticky header/footer removal** | `Sources/TuckMeCore/ScrollingStitcher.swift` | `LiveVerticalStitcher` |
| **Mouse wiggle gesture sensitivity or false-positive thresholds** | `Sources/TuckMeCore/WiggleAnalyzer.swift`, `Sources/TuckMe/ClipboardAndWiggle.swift` | `WiggleAnalyzer`, `WiggleDetector` |
| **Glass themes, Auto-Blend wallpaper tinting, swatches, haptics, prefs, Launch at Login** | `Sources/TuckMe/StoreAndPrefs.swift` | `GlassTheme`, `GlassTintMode`, `AmbientChromaSampler`, `EdgeSide`, `TuckPrefs`, `ThumbnailCache`, `LaunchAtLoginManager`, `SystemHotkeyManager` |
| **Spatial Liquid Glass deck UI, Peek card, Artifact cards, Wiggle pill, Onboarding, Settings** | `Sources/TuckMe/LivingDeskView.swift` | `EdgeRootView`, `LivingEdgeSliver`, `PeekArtifactView`, `SpatialDeckView`, `SpatialArtifactCard`, `FloatingQueueCapsule`, `WigglePillView`, `GlassTintControlView`, `OnboardingSheetView`, `TuckSettingsView` |
| **Native drag-and-drop out of Tuck Me (`.png`, files, URLs, text)** | `Sources/TuckMe/NativeDragHost.swift` | `NativeDragTouchOverlay`, `ClipDragOverlayView` (`NSDraggingSource`) |
| **Edge-hover panel behavior, Peek timing, hotkeys, panel sizing/animation** | `Sources/TuckMe/EdgePanelController.swift`, `Sources/TuckMe/App.swift` | `EdgeMode`, `TuckEdgePanel`, `WiggleCursorPanel`, `EdgePanelController`, `TuckMeApp` |
| **Clipboard polling, Vision OCR, auto-paste, or app ignore rules** | `Sources/TuckMe/ClipboardAndWiggle.swift` | `VisionOCR`, `ClipboardWatcher`, `PasteController`, `WiggleDetector` |
| **Viewfinder HUD (`⇧⌘4` / `⇧⌥4`), Region/Window capture, Live Scroll UI** | `Sources/TuckMe/CaptureEngine.swift` | `CaptureEngine`, `UnifiedViewfinderWindow`, `ScrollFrameBorderWindow`, `ViewfinderActionBarView`, `LiveScrollHUDView` |
| **Inline Markup Studio (arrows, boxes, crop, pixelate redaction)** | `Sources/TuckMe/MarkupStudio.swift` | `MarkupTool`, `MarkupAnnotation`, `MarkupWindowController`, `MarkupStudioView` |
| **App Icon artwork or squircle rendering** | `Packaging/AppIconMaster.jpg`, `scripts/make-icon.swift` | `renderIcon(px:)` -> generates all 10 Retina `.iconset` PNGs |
| **Direct DMG or Mac App Store Xcode Archive / Cloud Signing** | `scripts/install-app.sh`, `scripts/build-dmg.sh`, `scripts/build-appstore-pkg.sh`, `Packaging/AppStoreProject/project.yml` | Build scripts & XcodeGen project spec |
| **Unit, 2D stitcher, wiggle, and 1,000-clip SQLite stress tests** | `Tests/TuckMeCoreTests/TuckMeCoreTests.swift` | `TuckMeCoreTests` |

---

## 3. Hard-Won macOS 26 / 27 Liquid Glass & AppKit Traps (DO NOT REGRESS)

These were discovered and fixed through live profiling on macOS 27. Breaking any of these will introduce subtle bugs:

1. **NEVER wrap a `ScrollView` inside `GlassEffectContainer`.**
   Wrapping a `ScrollView` in `GlassEffectContainer` breaks clipping bounds and eats scroll-wheel routing on macOS 26/27. Keep `GlassEffectContainer` on individual floating chrome groups or cards — never around the scrollable card list.
2. **NEVER nest a second `NSHostingController` inside `NSViewRepresentable` for card text.**
   Nested hosting controllers break multi-line SwiftUI text wrapping and vertical sizing. Keep card layout in pure SwiftUI and use the transparent `NativeDragTouchOverlay` (`NSViewRepresentable` + `acceptsFirstMouse -> true`) on top, forwarding scroll events directly to `enclosingScrollView`.
3. **Keep `host.sizingOptions = []` and explicit `panelSize` on `TuckEdgePanel`.**
   Letting `NSHostingView` auto-resize a borderless floating `NSPanel` during edge-sliver → peek → full-deck transitions causes layout jumps and glass clipping.
4. **Keep card hover header rows a fixed height (`24pt`).**
   Dynamically inserting/removing hover headers shifts every card below and causes scroll jitter during 120Hz trackpad scrolling.
5. **Preserve scroll-capture hit-testing on ultra-airy glass.**
   Because tiles float detached with transparent desktop gaps between them, keep the low-alpha (`0.01`) invisible scroll-capture backing in the scroll container so trackpad scrolling works smoothly between cards too.
6. **Keep keyboard-triggered summons instantaneous.**
   `⌥V` and keyboard navigation should never feel sluggish behind long animations. Pointer/edge transitions use interruptible springs and must respect `accessibilityReduceMotion`.
7. **Keep all heavy work off the main thread.**
   - Image decoding & downsampling goes through `ThumbnailCache` (`ImageIO`, 24 MB `NSCache` + memory-pressure eviction).
   - `VisionOCR`, SQLite WAL writes, and `AmbientChromaSampler` wallpaper sampling stay off `@MainActor`.
   - Clipboard polling must stay paused on display sleep, and the 60s Secret Shield timer should only tick when an active secret exists.
8. **Never commit literal API-key-shaped strings in `Tests/`.**
   GitHub Push Protection will reject commits containing strings that match real Slack/OpenAI/GitHub/AWS token prefixes (`xoxb-...`, `sk-...`, `ghp_...`). Build synthetic test tokens dynamically via string concatenation (e.g. `"xox" + "b-..."`) in `TuckMeCoreTests.swift`.

---

## 4. Dual-Flavor (`Direct` vs. `MAC_APP_STORE`) Rules

Any code touching Accessibility, synthetic input events, macOS symbolic hotkey plists, or external processes **must** be wrapped in `#if !MAC_APP_STORE`.

`scripts/build-appstore-pkg.sh` scans the compiled `-DMAC_APP_STORE` binary and **fails the build** if any of these strings/symbols appear:
- `activateSettings`
- `symbolichotkeys`
- `/usr/sbin/screencapture`
- `PlistBuddy`
- `AXIsProcessTrusted`
- `CGEventPost`
- `com.joewilson.tuckme.qa`

Pure core logic belongs in `Sources/TuckMeCore/` so `swift test` can cover it directly without launching AppKit windows.

---

## 5. Working With Beginners vs. Advanced Users

- **If the user is new to coding / customizing Tuck Me for their own Mac:**
  1. Explain what you're about to change in plain English (1–2 sentences) before editing.
  2. Make the change cleanly, add/update a unit test if touching `TuckMeCore`, and verify both builds.
  3. **Automatically build, install, and relaunch `~/Applications/Tuck Me.app`** using `./scripts/install-app.sh --flavor direct && open -a "$HOME/Applications/Tuck Me.app"` so the user immediately sees their customized app running live — do not make them copy-paste terminal commands!
- **If the user is preparing an upstream PR:**
  - Keep changes minimal, idiomatic Swift, zero third-party deps, and passing all checks in Section 6.

---

## 6. Mandatory Verification Loop

Run these before finishing any code change:

```bash
# 1. Unit, stitcher, wiggle, and 1,000-clip SQLite WAL tests
swift test

# 2. Both release flavors compile cleanly
swift build -c release
swift build -c release -Xswiftc -DMAC_APP_STORE

# 3. App Store binary sandbox & 0-private-API audit (if you touched Sources/)
./scripts/build-appstore-pkg.sh

# 4. Install & launch updated Direct app locally (when customizing for the user's Mac)
./scripts/install-app.sh --flavor direct
open -a "$HOME/Applications/Tuck Me.app"
```

If you changed `Packaging/AppIconMaster.jpg` or `scripts/make-icon.swift`, also regenerate the Xcode asset catalog iconset:

```bash
swift scripts/make-icon.swift Packaging/AppStoreProject/Assets.xcassets/AppIcon.appiconset
```
