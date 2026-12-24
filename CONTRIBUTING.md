# Contributing to Tuck Me

Contributions, bug reports, and ideas are welcome.

> **Using an AI coding agent?** Point it to [`AGENTS.md`](AGENTS.md) first — it holds the full file map, macOS 26/27 Liquid Glass invariants, dual-flavor (`#if !MAC_APP_STORE`) guardrails, and exact test/audit commands.

## Development Workflow

1. Fork the repository and create a feature branch.
2. Run the full test suite before opening a PR:
   ```bash
   swift test
   ```
3. Verify both flavors compile cleanly with zero warnings:
   ```bash
   swift build -c release
   swift build -c release -Xswiftc -DMAC_APP_STORE
   ```
4. If touching the App Store flavor, run the automated binary audit:
   ```bash
   ./scripts/build-appstore-pkg.sh
   ```

## Design & Engineering Guidelines

- **Zero external dependencies:** Tuck Me stays lean by using Apple's native frameworks (`AppKit`, `SwiftUI`, `ScreenCaptureKit`, `Vision`, `CoreImage`, `SQLite3`, `ServiceManagement`).
- **Dual-flavor cleanliness:** Any Accessibility, `CGEvent`, or system-hotkey feature must remain guarded behind `#if !MAC_APP_STORE` so the App Store build stays 100% App Sandbox compliant.
- **Motion discipline:** Keyboard-initiated actions (`⌥V`) remain instantaneous; pointer/gesture transitions use interruptible springs and respect `accessibilityReduceMotion`.
- **No main-thread I/O:** Image decoding, Vision OCR, wallpaper chroma sampling, and SQLite writes must stay off the main thread.
