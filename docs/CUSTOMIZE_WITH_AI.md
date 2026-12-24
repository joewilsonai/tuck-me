# Customize Tuck Me With Any AI Coding Agent

Tuck Me is MIT open source, pure native Swift, and **Agent-Ready** out of the box. Every major AI coding agent (**Antigravity, Claude Code, Codex, Cursor, Windsurf, Copilot, Cline**) automatically reads [`AGENTS.md`](../AGENTS.md) (and [`CLAUDE.md`](../CLAUDE.md)) to understand the codebase, avoid macOS 26/27 Liquid Glass traps, test both flavors, and rebuild the app right on your Mac.

You don't need to know Swift to make Tuck Me completely yours.

---

## Start Here (Total Beginner — 1 Copy-Paste Prompt)

Open your AI coding agent on your Mac (make sure Xcode or Xcode Command Line Tools are installed) and paste this:

> **Clone `https://github.com/joewilsonai/tuck-me` into `~/CodingProjects/tuck-me`, read `AGENTS.md`, verify `swift test` passes, and then ask me what I want to customize about Tuck Me. After every change, rebuild and relaunch `~/Applications/Tuck Me.app` for me automatically.**

That's it. Your agent will clone the repo, learn the architecture from `AGENTS.md`, and guide you in plain English.

---

## Copy-Paste Customization Recipes

### Quick Personalization (Beginner — ~2 minutes)

#### 1. Add your own signature Liquid Glass tint preset
> Read `AGENTS.md`. Add a new custom glass tint preset called "Cyber Coral" (`#FF4F7B`) to the tint swatch row in `StoreAndPrefs.swift` and `LivingDeskView.swift`, set it as my default tint at 30% strength, run `swift test`, and reinstall `~/Applications/Tuck Me.app`.

#### 2. Swap in your own app icon
> Read `AGENTS.md`. Replace `Packaging/AppIconMaster.jpg` with the image at `~/Downloads/my-icon.png`, regenerate the `.iconset` and Xcode `Assets.xcassets` icons with `scripts/make-icon.swift`, rebuild `~/Applications/Tuck Me.app`, and relaunch it so I can see the new icon live.

#### 3. Make the Stage-1 Peek card linger longer (or move Tuck Me to the left screen edge)
> Read `AGENTS.md`. Increase the Stage-1 confirmation Peek auto-dismiss timeout from 2.8 seconds to 5.0 seconds, make it configurable in `TuckSettingsView` (2s to 8s slider), default the edge trigger to the left side of the screen, test, and reinstall `~/Applications/Tuck Me.app`.

#### 4. Add custom Secret Shield patterns for your company's internal tokens
> Read `AGENTS.md`. In `SecretDetector` (`Sources/TuckMeCore/CoreModels.swift`), add detection for tokens starting with `acme_live_` or `internal_pat_` so Tuck Me masks them and auto-shreds them after 60 seconds. Add unit tests using dynamically concatenated test strings (so GitHub push protection stays happy), run `swift test`, and reinstall.

---

### Power-User Workflows (Intermediate — ~5 minutes)

#### 5. Add a new one-click transform pill (e.g., Base64 Decode, Unix Timestamp, or Markdown → Plain Text)
> Read `AGENTS.md`. Add a smart transform in `SmartTransforms` (`CoreModels.swift`) that detects 10-digit or 13-digit Unix epoch timestamps and offers a 1-click "Human Date" pill on the Peek card and Spatial Deck card (copying an ISO-8601 + local readable date). Add unit tests in `TuckMeCoreTests.swift`, verify both Direct and App Store builds compile, and reinstall.

#### 6. Ignore copies from specific apps (app blocklist)
> Read `AGENTS.md`. Add an "Ignored Apps" list to `TuckPrefs` (`StoreAndPrefs.swift`) and check the frontmost app bundle ID inside `ClipboardWatcher` (`ClipboardAndWiggle.swift`) so copies from apps I add (like `com.1password.1password` or `com.bitwarden.desktop`) are never recorded. Add a clean section in `TuckSettingsView`, test both flavors, and reinstall.

#### 7. Customize Deal & Merge formatting
> Read `AGENTS.md`. Add a Merge Separator picker in `TuckSettingsView` (`Newline`, `Blank Line`, `Comma`, or `Markdown Bullets`) used when clicking "Merge All" on the Deal & Merge Queue. Keep the UI clean and compact, run `swift test`, and reinstall.

#### 8. Tune Wiggle gesture sensitivity
> Read `AGENTS.md`. Expose a Wiggle Sensitivity selector (`Gentle`, `Balanced`, `Firm`) in `TuckSettingsView` wired to `WiggleAnalyzer` thresholds in `Sources/TuckMeCore/WiggleAnalyzer.swift`, add unit tests for all three presets, run `swift test`, and reinstall.

---

### Deep Engineering & Upstream Contributions (Advanced)

#### 9. Build a brand-new Artifact Card type (e.g., Diff or SVG Preview card)
> Read `AGENTS.md`. Add a new `ClipKind` case for unified git diffs (`diff --git` / `@@ ... @@`) in `SmartClassifier` and render a dedicated compact syntax-tinted diff card inside `SpatialArtifactCard` (`LivingDeskView.swift`) without breaking 120Hz scrolling or `NativeDragTouchOverlay` drag-out. Add classification tests, verify `swift test` and `./scripts/build-appstore-pkg.sh`, and reinstall.

#### 10. Add a new tool to the Inline Markup Studio (e.g., Numbered Step Badges)
> Read `AGENTS.md`. Add a `stepNumber` tool to `MarkupTool` (`Sources/TuckMe/MarkupStudio.swift`) that places auto-incrementing circled badges (`1`, `2`, `3`...) on screenshots and bakes them crisply at full Retina resolution on export. Verify both Direct and `-DMAC_APP_STORE` builds pass and reinstall.

#### 11. Ship your own signed DMG or Mac App Store fork
> Read `AGENTS.md`. Update the bundle ID in `scripts/install-app.sh` and `Packaging/AppStoreProject/project.yml` to `com.myname.tuckme`, run `./scripts/build-dmg.sh` to create my standalone DMG, and verify `./scripts/build-appstore-pkg.sh` passes the App Sandbox audit cleanly.

---

## Submitting a Clean PR Back to Tuck Me

Built something everyone would love? Paste this into your agent before opening a pull request:

> Read `AGENTS.md` and `CONTRIBUTING.md`. Audit my branch to ensure: (1) zero external dependencies were added, (2) all Accessibility/CGEvent code is inside `#if !MAC_APP_STORE`, (3) no Liquid Glass scrolling/wrapping invariants were broken, (4) `swift test`, `swift build -c release`, `swift build -c release -Xswiftc -DMAC_APP_STORE`, and `./scripts/build-appstore-pkg.sh` all pass with zero warnings. Then summarize the PR cleanly.
