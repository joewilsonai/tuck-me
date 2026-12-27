import SwiftUI
import AppKit
import UniformTypeIdentifiers
import TuckMeCore

// MARK: - Spatial Optical Root (Zero Box-in-a-Box — Pure Detached macOS 27 Liquid Glass!)

struct EdgeRootView: View {
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @Namespace private var morphNS

    var body: some View {
        // CRITICAL macOS 27 rule: NEVER wrap a ScrollView inside GlassEffectContainer!
        // Use GlassEffectContainer only for non-scrolling chrome/morph surfaces; keep SpatialDeckView's ScrollView native!
        ZStack(alignment: prefs.edgeSide == .right ? .trailing : .leading) {
            switch edge.mode {
            case .handle:
                GlassEffectContainer(spacing: 14) {
                    LivingEdgeSliver(morphNS: morphNS)
                }
            case .peek:
                GlassEffectContainer(spacing: 14) {
                    PeekArtifactView(morphNS: morphNS)
                }
            case .desk:
                SpatialDeckView(morphNS: morphNS)
            }
        }
        .frame(width: edge.panelSize.width, height: edge.panelSize.height, alignment: prefs.edgeSide == .right ? .trailing : .leading)
        .onHover { hovering in
            edge.panelHoverChanged(hovering)
        }
        .onDrop(of: [.fileURL, .image, .png, .utf8PlainText, .url], isTargeted: $edge.isDropTargeted) { providers in
            let ok = ClipboardWatcher.shared.ingestDroppedProviders(providers, triggerPeek: false)
            if ok {
                TuckHaptics.tap(.generic)
                store.flashStatus("Tucked into Spatial Deck")
                edge.showDesk(animated: true)
            }
            return ok
        }
    }
}

// MARK: - Stage 0: Living Optical Edge Sliver (Magnetic Anticipation + Content Chroma Reflection)

private struct LivingEdgeSliver: View {
    let morphNS: Namespace.ID
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ambientChroma: Color {
        if edge.isDropTargeted { return .accentColor }
        if let latest = store.items.first {
            if latest.isSecret { return .orange }
            if latest.kind == .color, let hex = latest.colorHex { return Color(hex: hex) }
        }
        if !store.queueIDs.isEmpty { return .accentColor }
        return prefs.glassTheme.activeTintColor ?? Color.white
    }

    var body: some View {
        let prox = reduceMotion ? 0 : edge.edgeProximity
        let w: CGFloat = 10 + prox * 3.5
        let h: CGFloat = 88 + prox * 16

        VStack(spacing: 5) {
            if !store.queueIDs.isEmpty {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 4.5, height: 4.5)
                    .shadow(color: Color.accentColor.opacity(0.8), radius: 3)
            }
            Capsule(style: .continuous)
                .fill(ambientChroma.opacity(0.55 + prox * 0.35))
                .frame(width: 3, height: 30 + prox * 12)
                .shadow(color: ambientChroma.opacity(0.55), radius: 4)
        }
        .frame(width: w, height: h)
        .glassEffect(prefs.glassTheme.cardGlass, in: Capsule())
        .glassEffectID("morphSurface", in: morphNS)
        .overlay(
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), ambientChroma.opacity(0.30)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .padding(.horizontal, 4)
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: prox)
        .contentShape(Rectangle())
        .onTapGesture {
            TuckHaptics.tap(.alignment)
            edge.showDesk(animated: true)
        }
        .help("Hover edge, drop anything, wiggle over text, or press ⌥V")
    }
}

// MARK: - Stage 1: Liquid-Morphing Confirmation Peek Artifact

private struct PeekArtifactView: View {
    let morphNS: Namespace.ID
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var prefs = TuckPrefs.shared

    var body: some View {
        if let item = store.latestPeekItem ?? store.items.first {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    peekHeroVisual(for: item)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            if item.isSecret {
                                Label("Shreds in \(item.secretSecondsRemaining ?? 60)s", systemImage: "lock.shield.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.orange)
                            } else {
                                Text("Tucked")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                if let app = item.sourceAppName, !app.isEmpty {
                                    Text(app)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button {
                                TuckHaptics.tap(.alignment)
                                edge.showDesk(animated: true)
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(TuckPressButtonStyle())
                            .glassEffect(prefs.glassTheme.chromeGlass, in: Circle())
                            .help("Open Spatial Deck")
                        }

                        Text(item.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                            .font(item.kind == .code ? .system(size: 12, design: .monospaced) : .system(size: 13, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }

                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        if !item.isSecret {
                            SpatialChip(title: item.isPinned ? "Pinned" : "Pin", symbol: item.isPinned ? "pin.fill" : "pin", active: item.isPinned) {
                                TuckHaptics.tap(.alignment)
                                store.togglePin(id: item.id)
                            }
                        }

                        if item.kind == .image {
                            SpatialChip(title: "Markup", symbol: "pencil.tip.crop.circle") {
                                edge.collapseToHandle(animated: true)
                                MarkupWindowController.shared.open(for: item)
                            }
                            if let ocr = item.ocrText, !ocr.isEmpty {
                                SpatialChip(title: "Paste OCR", symbol: "text.viewfinder") {
                                    PasteController.shared.pasteString(ocr, label: "OCR text")
                                }
                            }
                        } else if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                            SpatialChip(title: "Clean URL", symbol: "sparkles") {
                                PasteController.shared.pasteString(clean, label: "Clean URL")
                            }
                        } else if !item.isSecret {
                            SpatialChip(title: "Edit", symbol: "pencil") {
                                edge.showDesk(animated: true)
                                store.editingID = item.id
                                edge.enableKeyFocusForTyping()
                            }
                            SpatialChip(title: "Plain", symbol: "textformat") {
                                PasteController.shared.pasteItem(item, plainTextOnly: true)
                            }
                        }

                        Spacer(minLength: 2)

                        if !item.isSecret {
                            let q = store.queueIDs.contains(item.id)
                            SpatialChip(title: q ? "Queued" : "Queue", symbol: q ? "rectangle.stack.fill" : "rectangle.stack.badge.plus", active: q) {
                                TuckHaptics.tap(.alignment)
                                store.toggleQueue(id: item.id)
                            }
                        }
                    }
                }
            }
            .padding(15)
            .glassEffect(peekGlass(for: item), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .glassEffectID("morphSurface", in: morphNS)
            .glassEffectTransition(.matchedGeometry)
            .overlay(opticalRim(cornerRadius: 22, accent: item.kind == .color ? item.colorHex.map(Color.init(hex:)) : nil))
            .shadow(color: .black.opacity(0.14), radius: 18, y: 8)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private func peekGlass(for item: ClipItem) -> Glass {
        if item.isSecret {
            return .regular.tint(Color.orange.opacity(0.24)).interactive()
        }
        if item.kind == .color, let hex = item.colorHex {
            return .clear.tint(Color(hex: hex).opacity(0.32)).interactive()
        }
        return prefs.glassTheme.cardGlass
    }

    @ViewBuilder
    private func peekHeroVisual(for item: ClipItem) -> some View {
        if item.kind == .image, let url = item.imageURL, let img = NSImage(contentsOf: url) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.25), lineWidth: 0.75))
        } else if item.kind == .color, let hex = item.colorHex {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(Color.white.opacity(0.55), lineWidth: 1.5))
                .shadow(color: Color(hex: hex).opacity(0.45), radius: 8)
        } else if let appIcon = store.iconForBundle(item.sourceBundleID) {
            Image(nsImage: appIcon)
                .resizable()
                .frame(width: 34, height: 34)
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.06)))
        } else {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.accentColor.opacity(0.14)))
        }
    }

    private func opticalRim(cornerRadius: CGFloat, accent: Color? = nil) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(
                LinearGradient(
                    colors: [
                        (accent ?? Color.white).opacity(prefs.glassTheme.rimOpacity + 0.14),
                        Color.white.opacity(0.06)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.85
            )
    }
}

// MARK: - Stage 2: Weightless Spatial Deck (Detached Floating Liquid Glass Artifacts!)

private struct SpatialDeckView: View {
    let morphNS: Namespace.ID
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    @ObservedObject var capture = CaptureEngine.shared
    @ObservedObject var cloudSync = CloudSyncEngine.shared
    @Namespace private var cmdNS
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 9) {
            // 1. Dynamic-Island Morphing Optical Command Capsule
            morphingCommandCapsule
                .padding(.horizontal, 10)
                .padding(.top, 6)

            // Optional morphing Capture Instruments Ribbon (unfolds smoothly when tapped!)
            if edge.isCaptureBarExpanded {
                captureInstrumentsRibbon
                    .padding(.horizontal, 10)
                    .transition(.asymmetric(
                        insertion: .scale(scale: 0.94, anchor: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.96, anchor: .top).combined(with: .opacity)
                    ))
            }

            // Gentle floating Accessibility Pill ONLY in Direct build if missing
            if !AppDistribution.isAppStore && !PasteController.hasAccessibilityPermission {
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("Enable Accessibility for 1-click paste & wiggle")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                    Button("Grant") {
                        PasteController.requestAccessibilityPrompt()
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .foregroundStyle(.white)
                    .glassEffect(.regular.tint(Color.orange.opacity(0.80)).interactive(), in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(prefs.glassTheme.cardGlass, in: Capsule())
                .overlay(Capsule().stroke(Color.orange.opacity(0.32), lineWidth: 0.8))
                .padding(.horizontal, 10)
            }

            // 2. Weightless Floating Filter Capsules with Liquid Sliding Active Pill
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: 5) {
                        ForEach(FilterLens.allCases) { lens in
                            let selected = store.activeLens == lens
                            Button {
                                TuckHaptics.tap(.alignment)
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                    store.activeLens = lens
                                }
                            } label: {
                                Text(lens.rawValue)
                                    .font(.system(size: 11.5, weight: selected ? .bold : .medium))
                                    .padding(.horizontal, 11.5)
                                    .padding(.vertical, 5.5)
                                    .foregroundStyle(selected ? Color.white : Color.secondary)
                            }
                            .buttonStyle(TuckPressButtonStyle())
                            .glassEffect(
                                selected ? .regular.tint(Color.accentColor.opacity(0.68)).interactive() : prefs.glassTheme.chromeGlass,
                                in: Capsule()
                            )
                            .glassEffectID(selected ? "activeLens" : "lens-\(lens.rawValue)", in: cmdNS)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 2)
                }
            }

            // Live status pill (floating cleanly when active)
            if let status = store.statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)
                    Text(status)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.22)), in: Capsule())
                .padding(.horizontal, 10)
                .transition(.scale(scale: 0.94).combined(with: .opacity))
            }

            // 3. Detached Floating Liquid Glass Clip Artifacts (Pure Native NSScrollView — Clipped Cleanly Above Queue!)
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    let pinned = store.pinnedItems
                    let live = store.liveItems

                    if !pinned.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text("Pinned")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 6)

                        ForEach(Array(pinned.enumerated()), id: \.element.id) { idx, item in
                            SpatialArtifactCard(item: item, shortcutIndex: idx < 9 ? idx + 1 : nil)
                                .staggeredEntrance(index: idx, appeared: appeared, instant: edge.lastTransitionWasKeyboard || reduceMotion)
                        }
                    }

                    if !live.isEmpty {
                        let offset = pinned.count
                        ForEach(Array(live.enumerated()), id: \.element.id) { idx, item in
                            let num = offset + idx + 1
                            SpatialArtifactCard(item: item, shortcutIndex: num <= 9 ? num : nil)
                                .staggeredEntrance(index: offset + idx, appeared: appeared, instant: edge.lastTransitionWasKeyboard || reduceMotion)
                        }
                    }

                    if pinned.isEmpty && live.isEmpty {
                        EmptySpatialPlaceholder(hasSearch: !store.searchText.isEmpty)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 16)
                // Invisible hit-catcher inside scrollable content so 100% of gaps catch scroll events!
                .background(Color.black.opacity(0.01))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.01))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            // 4. Floating Deal & Merge Queue Capsule (Materializes Only When Queued!)
            if !store.queueIDs.isEmpty {
                FloatingQueueCapsule()
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
                    .transition(.scale(scale: 0.94, anchor: .bottom).combined(with: .opacity))
            }
        }
        .onAppear {
            if edge.lastTransitionWasKeyboard || reduceMotion {
                appeared = true
            } else {
                appeared = false
                withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                    appeared = true
                }
            }
        }
        .onChange(of: edge.revealToken) { _, _ in
            guard !edge.lastTransitionWasKeyboard && !reduceMotion else {
                appeared = true
                return
            }
            appeared = false
            withAnimation(.spring(response: 0.42, dampingFraction: 0.84)) {
                appeared = true
            }
        }
    }

    // MARK: - Dynamic-Island Morphing Optical Command Capsule

    private var morphingCommandCapsule: some View {
        GlassEffectContainer(spacing: 7) {
            HStack(spacing: 6) {
                if edge.isSearchExpanded {
                    // Morphed Wide Liquid Glass Search Lens
                    HStack(spacing: 7) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        TextField("Search clips & screenshot OCR…", text: $store.searchText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .onTapGesture {
                                edge.isSearchFocused = true
                                edge.enableKeyFocusForTyping()
                            }
                        Button {
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                store.searchText = ""
                                edge.isSearchExpanded = false
                                edge.isSearchFocused = false
                            }
                            edge.releaseKeyFocus()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                    .glassEffectID("morphSurface", in: morphNS)
                    .glassEffectTransition(.matchedGeometry)
                    .overlay(Capsule().stroke(Color.white.opacity(prefs.glassTheme.rimOpacity), lineWidth: 0.8))
                } else {
                    // Main Sculpted Optical Capsule
                    Button {
                        TuckHaptics.tap(.alignment)
                        Task { @MainActor in
                            await cloudSync.fetchChangesNow()
                            store.flashStatus(cloudSync.status.label)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "paperclip")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(Color.accentColor)
                            Text("Tuck Me")
                                .font(.system(size: 13.5, weight: .semibold))
                                .tracking(-0.2)
                            if prefs.isPaused {
                                Circle().fill(Color.orange).frame(width: 6, height: 6)
                            } else if cloudSync.isSyncEnabled && CloudEntitlementCheck.hasCloudKitEntitlement {
                                Image(systemName: cloudSync.status.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(cloudSync.status.isHealthy ? Color.accentColor.opacity(0.85) : Color.orange)
                                    .symbolEffect(.pulse, isActive: cloudSync.status == .syncing)
                            }
                        }
                        .padding(.leading, 13)
                        .padding(.trailing, 11)
                        .padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                    .glassEffectID("morphSurface", in: morphNS)
                    .overlay(Capsule().stroke(Color.white.opacity(prefs.glassTheme.rimOpacity), lineWidth: 0.8))
                    .help("iCloud Sync: \(cloudSync.status.label) — Click to sync Macs & iPhone now")

                    // Unified Capture Viewfinder Pill (Tap for ⇧⌘4 Viewfinder, Chevron morphs Capture Instruments!)
                    HStack(spacing: 0) {
                        Button {
                            CaptureEngine.shared.openUnifiedViewfinder(immediateMode: .none)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: capture.isCapturingScroll ? "record.circle" : "viewfinder")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(capture.isCapturingScroll ? Color.green : .primary)
                                Text(AppDistribution.isAppStore ? "⇧⌥4" : (prefs.takeOverShiftCmd4 ? "⇧⌘4" : "Shot"))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 10)
                            .padding(.trailing, 6)
                            .padding(.vertical, 8.5)
                        }
                        .buttonStyle(TuckPressButtonStyle())
                        .help("Unified Viewfinder: Snap, Scroll, OCR, or Markup")

                        Button {
                            TuckHaptics.tap(.alignment)
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                edge.isCaptureBarExpanded.toggle()
                            }
                        } label: {
                            Image(systemName: edge.isCaptureBarExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                                .padding(.trailing, 9)
                                .padding(.leading, 2)
                                .padding(.vertical, 8.5)
                        }
                        .buttonStyle(.plain)
                        .help("All Capture Instruments")
                    }
                    .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(prefs.glassTheme.rimOpacity), lineWidth: 0.8))

                    Spacer(minLength: 0)

                    // Quick Note Orb
                    CircleGlassOrb(symbol: "plus", help: "New Quick Note") {
                        TuckHaptics.tap(.alignment)
                        _ = store.createQuickNote()
                        edge.enableKeyFocusForTyping()
                    }

                    // Search Lens Orb (morphs capsule!)
                    CircleGlassOrb(symbol: "magnifyingglass", help: "Search Clips & OCR (/)") {
                        TuckHaptics.tap(.alignment)
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            edge.isSearchExpanded = true
                            edge.isSearchFocused = true
                        }
                        edge.enableKeyFocusForTyping()
                    }

                    // Pin Open Orb
                    CircleGlassOrb(symbol: prefs.isDeskPinnedOpen ? "pin.fill" : "pin", active: prefs.isDeskPinnedOpen, help: prefs.isDeskPinnedOpen ? "Unpin Deck" : "Pin Deck Open") {
                        edge.togglePinDeskOpen()
                    }

                    // Settings & Themes Orb
                    CircleGlassOrb(symbol: "slider.horizontal.3", active: edge.isSettingsPresented, help: "Themes, ⇧⌘4 & Preferences") {
                        TuckHaptics.tap(.alignment)
                        edge.isSettingsPresented.toggle()
                    }
                    .popover(isPresented: $edge.isSettingsPresented, arrowEdge: prefs.edgeSide == .right ? .leading : .trailing) {
                        TuckSettingsView()
                    }
                }
            }
        }
    }

    private var captureInstrumentsRibbon: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                SpatialChip(title: "Region", symbol: "viewfinder") {
                    edge.isCaptureBarExpanded = false
                    CaptureEngine.shared.openUnifiedViewfinder(immediateMode: .none)
                }
                SpatialChip(title: "Scroll", symbol: "arrow.up.and.down.text.horizontal", active: capture.isCapturingScroll) {
                    edge.isCaptureBarExpanded = false
                    CaptureEngine.shared.startScrollingCapture()
                }
                SpatialChip(title: "Window", symbol: "macwindow") {
                    edge.isCaptureBarExpanded = false
                    CaptureEngine.shared.captureWindow()
                }
                SpatialChip(title: "OCR", symbol: "text.viewfinder") {
                    edge.isCaptureBarExpanded = false
                    CaptureEngine.shared.captureOCRText()
                }
                SpatialChip(title: "Color", symbol: "eyedropper") {
                    edge.isCaptureBarExpanded = false
                    CaptureEngine.shared.captureColor()
                }
            }
            .padding(.vertical, 2)
        }
    }
}

private struct CircleGlassOrb: View {
    @ObservedObject var prefs = TuckPrefs.shared
    let symbol: String
    var active: Bool = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? Color.accentColor : .primary)
                .frame(width: 32, height: 32)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(
            active ? .regular.tint(Color.accentColor.opacity(0.24)).interactive() : prefs.glassTheme.chromeGlass,
            in: Circle()
        )
        .overlay(Circle().stroke(Color.white.opacity(prefs.glassTheme.rimOpacity), lineWidth: 0.75))
        .help(help)
    }
}

// MARK: - Artifact-Specific Floating Liquid Glass Cards (Zero Cloned Boxes!)

private struct SpatialArtifactCard: View {
    let item: ClipItem
    let shortcutIndex: Int?

    @ObservedObject var store = ClipStore.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    @ObservedObject var thumbCache = ThumbnailCache.shared
    @State private var isHovered = false
    @State private var pastePulse = false
    @State private var draftText = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var queuePosition: Int? {
        store.queueIDs.firstIndex(of: item.id).map { $0 + 1 }
    }

    private var isEditing: Bool {
        store.editingID == item.id
    }

    private var cardGlassStyle: Glass {
        if item.isSecret {
            return .regular.tint(Color.orange.opacity(0.20)).interactive()
        }
        if item.kind == .color, let hex = item.colorHex {
            // Optical Color Jewel — the entire card glass glows with the picked swatch!
            return .clear.tint(Color(hex: hex).opacity(0.46)).interactive()
        }
        if item.kind == .code {
            return .regular.tint(Color(red: 0.05, green: 0.07, blue: 0.12).opacity(prefs.glassTheme == .airy ? 0.56 : 0.74)).interactive()
        }
        return prefs.glassTheme.cardGlass
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isEditing {
                inlineEditorBody
            } else {
                // Fixed-height Header Row (zero layout shift on hover! Right side cross-fades between timestamp and action orbs!)
                fixedCardHeaderRow

                // Pure SwiftUI Preview Body + Transparent Native AppKit NSDraggingSource Overlay (Perfect Text Wrap + Native Drag Out!)
                Group {
                    switch item.kind {
                    case .image:
                        fullBleedImagePlate
                    case .color:
                        colorJewelTile
                    case .code:
                        codeObsidianSlab
                    default:
                        editorialArtifactTile
                    }
                }
                .overlay {
                    NativeDragTouchOverlay(
                        item: item,
                        onTap: {
                            TuckHaptics.tap(.generic)
                            pastePulse = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                                pastePulse = false
                                PasteController.shared.pasteItem(item)
                            }
                        },
                        onEdit: {
                            draftText = item.text ?? ""
                            store.editingID = item.id
                            EdgePanelController.shared.enableKeyFocusForTyping()
                        }
                    )
                }

                // Dedicated interactive footer bar for image OCR/Markup & color/link quick pills (zero overlap with drag host!)
                cardDedicatedActionBar
            }
        }
        .glassEffect(cardGlassStyle, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(cardOpticalRim)
        .shadow(color: .black.opacity(isHovered ? 0.24 : 0.14), radius: isHovered ? 18 : 10, y: isHovered ? 8 : 4)
        .scaleEffect(pastePulse ? 0.97 : 1.0)
        .animation(.easeOut(duration: 0.11), value: pastePulse)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }

    // Fixed 24pt header row: ZERO height change on hover, zero button overlap with NativeClipDragHost!
    private var fixedCardHeaderRow: some View {
        HStack(spacing: 6) {
            if let icon = store.iconForBundle(item.sourceBundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            Text(item.isSecret ? "Secret Shield" : (item.kind == .note ? "Note" : (item.sourceAppName ?? item.kind.label)))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(item.kind == .code ? Color.white.opacity(0.68) : Color.secondary)
                .lineLimit(1)

            if item.isFromOtherDevice, let sym = item.originSymbol {
                HStack(spacing: 3) {
                    Image(systemName: sym)
                        .font(.system(size: 9.5, weight: .semibold))
                    if let dev = item.originDeviceName, !dev.isEmpty {
                        Text(dev)
                            .font(.system(size: 9.5, weight: .medium))
                            .lineLimit(1)
                    }
                }
                .foregroundStyle(Color.accentColor.opacity(0.9))
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            }

            Spacer(minLength: 4)

            if isHovered {
                inlineHeaderActions
                    .transition(.opacity)
            } else {
                metaRightBadges
                    .transition(.opacity)
            }
        }
        .frame(height: 24)
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, item.kind == .image ? 4 : 2)
    }

    private var inlineHeaderActions: some View {
        HStack(spacing: 3) {
            if !item.isSecret {
                MiniOrbButton(symbol: item.isPinned ? "pin.fill" : "pin", active: item.isPinned, help: item.isPinned ? "Unpin" : "Pin") {
                    TuckHaptics.tap(.alignment)
                    store.togglePin(id: item.id)
                }
                MiniOrbButton(symbol: queuePosition != nil ? "rectangle.stack.fill" : "rectangle.stack.badge.plus", active: queuePosition != nil, help: "Deal/Merge Queue") {
                    TuckHaptics.tap(.alignment)
                    store.toggleQueue(id: item.id)
                }
            }
            if item.kind == .link, let raw = item.text {
                MiniOrbButton(symbol: "arrow.up.right.square", help: "Open Link") {
                    if let u = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(u) }
                }
            } else if item.kind == .file, let first = item.fileURLs.first {
                MiniOrbButton(symbol: "folder", help: "Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([first])
                }
            } else if item.kind == .code, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
                MiniOrbButton(symbol: "curlybraces", help: "Paste Pretty JSON") {
                    PasteController.shared.pasteString(pretty, label: "Pretty JSON")
                }
            } else if !item.isSecret && item.kind != .image && item.kind != .color {
                MiniOrbButton(symbol: "pencil", help: "Edit Inline") {
                    draftText = item.text ?? ""
                    store.editingID = item.id
                    EdgePanelController.shared.enableKeyFocusForTyping()
                }
                MiniOrbButton(symbol: "textformat", help: "Paste Plain Text") {
                    PasteController.shared.pasteItem(item, plainTextOnly: true)
                }
            }
            MiniOrbButton(symbol: "trash", destructive: true, help: "Delete") {
                TuckHaptics.tap(.alignment)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                    store.delete(id: item.id)
                }
            }
        }
    }

    @ViewBuilder
    private var cardOpticalRim: some View {
        let lw: CGFloat = queuePosition != nil ? 1.6 : (isHovered ? 1.25 : 0.9)
        if prefs.glassTheme == .obsidian && queuePosition == nil && !item.isSecret && item.kind != .color {
            // Signature Obsidian Prismatic Specular Rim (cyan -> indigo -> lavender -> sapphire)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    AngularGradient(
                        colors: [
                            Color.cyan.opacity(isHovered ? 0.85 : 0.52),
                            Color.indigo.opacity(isHovered ? 0.65 : 0.32),
                            Color.purple.opacity(isHovered ? 0.58 : 0.26),
                            Color.white.opacity(isHovered ? 0.60 : 0.28),
                            Color.cyan.opacity(isHovered ? 0.85 : 0.52)
                        ],
                        center: .center
                    ),
                    lineWidth: lw
                )
        } else {
            // Ultra-Airy Fresnel Crystal Specular Rim (blends subtly with active Auto-Blend / Custom tint!)
            let tintEdge = prefs.glassTheme.activeTintColor ?? Color.cyan
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            rimTopColor,
                            prefs.glassTheme == .airy ? tintEdge.opacity(isHovered ? 0.42 : 0.24) : tintEdge.opacity(0.16),
                            Color.white.opacity(isHovered ? 0.16 : 0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: lw
                )
        }
    }

    private var rimTopColor: Color {
        if queuePosition != nil { return Color.accentColor.opacity(0.92) }
        if item.isSecret { return Color.orange.opacity(0.75) }
        if item.kind == .color, let hex = item.colorHex { return Color(hex: hex).opacity(0.90) }
        if item.isPinned { return Color.accentColor.opacity(0.55) }
        return Color.white.opacity(prefs.glassTheme == .airy ? (isHovered ? 0.78 : 0.56) : (isHovered ? 0.50 : 0.30))
    }

    // 1. Full-Bleed Photographic Plate (Off-Main-Thread ImageIO Cached Thumbnail — 120Hz Silky Scroll!)
    private var fullBleedImagePlate: some View {
        ZStack(alignment: .topTrailing) {
            if let url = item.imageURL {
                let _ = thumbCache.revision
                if let entry = thumbCache.entry(for: url) {
                    let isTallScroll = entry.originalSize.height > entry.originalSize.width * 1.65
                    GeometryReader { geo in
                        Image(nsImage: entry.thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height, alignment: isTallScroll ? .top : .center)
                            .clipped()
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 146)
                    .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .padding(.top, 5)
                    .padding(.horizontal, 5)

                    if isTallScroll && !isHovered {
                        Label("Scroll · \(Int(entry.originalSize.height))px", systemImage: "arrow.up.and.down")
                            .font(.system(size: 9.5, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .glassEffect(.regular.tint(Color.black.opacity(0.56)), in: Capsule())
                            .padding(11)
                    }
                } else {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(maxWidth: .infinity)
                        .frame(height: 146)
                        .overlay(ProgressView().controlSize(.small))
                        .padding(.top, 5)
                        .padding(.horizontal, 5)
                }
            }
        }
    }

    // Dedicated zero-overlap footer strip for image/color/link quick buttons (sits cleanly outside NativeClipDragHost!)
    @ViewBuilder
    private var cardDedicatedActionBar: some View {
        if item.kind == .image {
            HStack(spacing: 6) {
                if let q = queuePosition {
                    queuePill(q)
                }
                if item.ocrWordCount > 0 {
                    Button {
                        if let ocr = item.ocrText { PasteController.shared.pasteString(ocr, label: "OCR text") }
                    } label: {
                        Label("OCR · \(item.ocrWordCount)w", systemImage: "text.viewfinder")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8.5)
                            .padding(.vertical, 4)
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                } else {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    MarkupWindowController.shared.open(for: item)
                } label: {
                    Label("Markup", systemImage: "pencil.tip.crop.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
        } else if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
            HStack(spacing: 6) {
                Button {
                    TuckHaptics.tap(.alignment)
                    PasteController.shared.pasteString(clean, label: "Clean URL")
                } label: {
                    Label("Strip Trackers", systemImage: "sparkles")
                        .font(.system(size: 10.5, weight: .bold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 4)
                        .foregroundStyle(Color.green)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.tint(Color.green.opacity(0.18)).interactive(), in: Capsule())
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 9)
        } else if item.kind == .color, let hex = item.colorHex {
            HStack(spacing: 6) {
                if let rgb = SmartTransforms.rgbString(from: hex) {
                    Button(rgb) { PasteController.shared.pasteString(rgb, label: rgb) }
                        .buttonStyle(TuckPressButtonStyle())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                }
                if let hsl = SmartTransforms.hslString(from: hex) {
                    Button("HSL") { PasteController.shared.pasteString(hsl, label: hsl) }
                        .buttonStyle(TuckPressButtonStyle())
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 9)
        }
    }

    // 2. Optical Color Jewel Tile
    private var colorJewelTile: some View {
        let hex = item.colorHex ?? "#38BDF8"
        return HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1.5))
                .shadow(color: Color(hex: hex).opacity(0.55), radius: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(hex)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)
                Text("Click to paste · Drag out anywhere")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    // 3. Smoked Obsidian Code Slab
    private var codeObsidianSlab: some View {
        HStack(spacing: 10) {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.cyan, Color.accentColor],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3)

            Text(item.displayPreviewText)
                .font(.system(size: 11.8, weight: .medium, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(2.5)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    // 4. Editorial Vellum Text / Link / File / Secret Tile
    private var editorialArtifactTile: some View {
        VStack(alignment: .leading, spacing: 5) {
            if item.isSecret {
                HStack(spacing: 10) {
                    // Live radial 60s countdown ring!
                    let rem = Double(item.secretSecondsRemaining ?? 60)
                    ZStack {
                        Circle()
                            .stroke(Color.orange.opacity(0.24), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: max(0, min(1, rem / 60.0)))
                            .stroke(Color.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 1.0), value: rem)
                        Text("\(Int(rem))")
                            .font(.system(size: 10, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.orange)
                    }
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.displayPreviewText)
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.orange)
                        Text("Auto-shreds cleanly when ring finishes")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
            } else if item.kind == .file {
                HStack(spacing: 10) {
                    if let first = item.fileURLs.first {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                            .resizable()
                            .frame(width: 32, height: 32)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if let firstPath = item.filePaths.first {
                            Text(URL(fileURLWithPath: firstPath).deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            } else if item.kind == .link {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(-0.15)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.text ?? "")
                        .font(.system(size: 11.2))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            } else {
                Text(item.displayPreviewText)
                    .font(.system(size: 13.5, weight: .regular))
                    .lineSpacing(2.5)
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 12)
    }

    private var metaRightBadges: some View {
        HStack(spacing: 6) {
            if let q = queuePosition {
                queuePill(q)
            }
            if let num = shortcutIndex, !isHovered {
                Text("\(num)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(item.kind == .code ? Color.white.opacity(0.52) : Color.secondary.opacity(0.75))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            Text(item.relativeTime)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(item.kind == .code ? Color.white.opacity(0.52) : Color.secondary.opacity(0.75))
        }
    }

    private func queuePill(_ q: Int) -> some View {
        Text("#\(q)")
            .font(.system(size: 10, weight: .bold))
            .monospacedDigit()
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Color.accentColor))
            .foregroundStyle(.white)
    }

    private var inlineEditorBody: some View {
        VStack(alignment: .trailing, spacing: 8) {
            TextEditor(text: $draftText)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 82, maxHeight: 164)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                .onAppear { draftText = item.text ?? "" }

            HStack(spacing: 6) {
                Button("Cancel") {
                    store.editingID = nil
                    EdgePanelController.shared.releaseKeyFocus()
                }
                .buttonStyle(TuckPressButtonStyle())
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())

                Button("Save") {
                    TuckHaptics.tap(.generic)
                    store.updateText(id: item.id, newText: draftText)
                    store.editingID = nil
                    EdgePanelController.shared.releaseKeyFocus()
                }
                .buttonStyle(TuckPressButtonStyle())
                .font(.system(size: 11.5, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .foregroundStyle(.white)
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.85)).interactive(), in: Capsule())
            }
        }
        .padding(12)
    }
}

private struct MiniOrbButton: View {
    @ObservedObject var prefs = TuckPrefs.shared
    let symbol: String
    var active: Bool = false
    var destructive: Bool = false
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(destructive ? Color.red.opacity(0.9) : (active ? Color.accentColor : .primary))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(prefs.glassTheme.chromeGlass, in: Circle())
        .help(help)
    }
}

private struct SpatialChip: View {
    @ObservedObject var prefs = TuckPrefs.shared
    let title: String
    let symbol: String
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 5.5)
            .foregroundStyle(active ? Color.accentColor : .primary)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(
            active ? .regular.tint(Color.accentColor.opacity(0.24)).interactive() : prefs.glassTheme.chromeGlass,
            in: Capsule()
        )
    }
}

private struct EmptySpatialPlaceholder: View {
    @ObservedObject var prefs = TuckPrefs.shared
    let hasSearch: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: hasSearch ? "magnifyingglass" : "sparkles")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            Text(hasSearch ? "No matching clips" : "Spatial Deck Ready")
                .font(.system(size: 14, weight: .semibold))
            Text(hasSearch ? "Screenshot OCR text is searchable too." : "Copy with ⌘C, capture with ⇧⌘4, wiggle over selected text, or drag files right to the edge.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 14)
        .glassEffect(prefs.glassTheme.cardGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

// MARK: - Floating Deal & Merge Queue Capsule

private struct FloatingQueueCapsule: View {
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var prefs = TuckPrefs.shared

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("\(store.queueIDs.count) staged in Queue")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Button("Clear") {
                    TuckHaptics.tap(.alignment)
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                        store.clearQueue()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            GlassEffectContainer(spacing: 7) {
                HStack(spacing: 7) {
                    Button {
                        TuckHaptics.tap(.generic)
                        PasteController.shared.dealNextFromQueue()
                    } label: {
                        Label("Deal Next (#1)", systemImage: "arrow.right.doc.on.clipboard")
                            .font(.system(size: 11.5, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .glassEffect(.regular.tint(Color.accentColor.opacity(0.84)).interactive(), in: Capsule())

                    Button {
                        TuckHaptics.tap(.generic)
                        PasteController.shared.mergeAndPasteQueue()
                    } label: {
                        Label("Merge All", systemImage: "text.append")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                }
            }
        }
        .padding(12)
        .glassEffect(prefs.glassTheme.cardGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.accentColor.opacity(0.36), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }
}

// MARK: - FilePane-Style Liquid Glass Cursor Wiggle Pill + Recent Clipboard Shelf

struct WigglePillView: View {
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @State private var dropActive = false
    @State private var copiedTileID: UUID? = nil

    var body: some View {
        Group {
            switch edge.wiggleMode {
            case .hidden:
                EmptyView()

            case .dragDrop:
                HStack(spacing: 11) {
                    Image(systemName: dropActive ? "arrow.down.circle.fill" : "tray.and.arrow.down.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Drop to Tuck Me")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text("Release here or flick right")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .glassEffect(prefs.glassTheme.cardGlass, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(dropActive ? Color.accentColor : Color.white.opacity(prefs.glassTheme.rimOpacity + 0.12), lineWidth: dropActive ? 2.2 : 0.9)
                )
                .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
                .onDrop(of: [.fileURL, .image, .png, .utf8PlainText, .url], isTargeted: $dropActive) { providers in
                    let ok = ClipboardWatcher.shared.ingestDroppedProviders(providers, triggerPeek: false)
                    if ok {
                        TuckHaptics.tap(.generic)
                        store.flashStatus("Tucked via Wiggle Drop")
                        edge.hideWigglePill()
                        edge.showDesk(animated: true)
                    }
                    return ok
                }

            case .selectionActions(let item):
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 7) {
                        Image(systemName: item.kind.symbol)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                        Text(item.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button { edge.hideWigglePill() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            SpatialChip(title: item.isPinned ? "Pinned" : "Pin", symbol: item.isPinned ? "pin.fill" : "pin", active: item.isPinned) {
                                TuckHaptics.tap(.alignment)
                                store.togglePin(id: item.id)
                                edge.hideWigglePill()
                            }

                            if item.kind == .image {
                                SpatialChip(title: "Markup", symbol: "pencil.tip.crop.circle") {
                                    edge.hideWigglePill()
                                    MarkupWindowController.shared.open(for: item)
                                }
                            } else if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                                SpatialChip(title: "Clean URL", symbol: "sparkles") {
                                    PasteController.shared.pasteString(clean, label: "Clean URL")
                                }
                            } else if item.kind == .code, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
                                SpatialChip(title: "Pretty JSON", symbol: "curlybraces") {
                                    PasteController.shared.pasteString(pretty, label: "Pretty JSON")
                                }
                            } else {
                                SpatialChip(title: "Plain", symbol: "textformat") {
                                    PasteController.shared.pasteItem(item, plainTextOnly: true)
                                }
                            }

                            SpatialChip(title: "Queue", symbol: "rectangle.stack.badge.plus") {
                                TuckHaptics.tap(.alignment)
                                store.toggleQueue(id: item.id)
                                store.flashStatus("Added to Deal Queue")
                                edge.hideWigglePill()
                            }

                            SpatialChip(title: "Share", symbol: "square.and.arrow.up") {
                                shareItemFromCursor(item)
                            }

                            SpatialChip(title: "Desk", symbol: "sidebar.right") {
                                edge.hideWigglePill()
                                edge.showDesk(animated: true)
                            }
                        }
                    }

                    wiggleRecentShelf
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .glassEffect(prefs.glassTheme.cardGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(prefs.glassTheme.rimOpacity + 0.10), lineWidth: 0.85)
                )
                .shadow(color: .black.opacity(0.20), radius: 18, y: 8)
                .padding(6)

            case .quickSummon:
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Label("Tuck Me", systemImage: "paperclip")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button { edge.hideWigglePill() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            SpatialChip(title: "Capture", symbol: "viewfinder") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.openUnifiedViewfinder(immediateMode: .none)
                            }
                            SpatialChip(title: "Scroll", symbol: "arrow.up.and.down.text.horizontal") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.startScrollingCapture()
                            }
                            SpatialChip(title: "OCR", symbol: "text.viewfinder") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.captureOCRText()
                            }
                            SpatialChip(title: "Note", symbol: "plus") {
                                edge.hideWigglePill()
                                _ = store.createQuickNote()
                                edge.showDesk(animated: true)
                                edge.enableKeyFocusForTyping()
                            }
                            SpatialChip(title: "Desk", symbol: "sidebar.right") {
                                edge.hideWigglePill()
                                edge.showDesk(animated: true)
                            }
                        }
                    }

                    wiggleRecentShelf
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .glassEffect(prefs.glassTheme.cardGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(prefs.glassTheme.rimOpacity + 0.10), lineWidth: 0.85)
                )
                .shadow(color: .black.opacity(0.20), radius: 18, y: 8)
                .padding(6)
            }
        }
        .onHover { hovering in
            edge.pauseWiggleDismiss(hovering)
        }
    }

    @ViewBuilder
    private var wiggleRecentShelf: some View {
        let recent = Array(store.items.prefix(5))
        VStack(alignment: .leading, spacing: 6) {
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.75)

            HStack(spacing: 6) {
                Text("CLIPBOARD SHELF")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                if copiedTileID != nil {
                    Label("On clipboard", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.green)
                } else {
                    Text(recent.isEmpty ? "Copy anything with ⌘C" : "Click to copy · Drag out")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }

            if recent.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Recent clips, screenshots, and files will appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
            } else {
                HStack(spacing: 6) {
                    ForEach(recent) { clip in
                        WiggleShelfTileView(
                            item: clip,
                            isCopied: copiedTileID == clip.id,
                            onCopyToClipboard: { copyItemFromWiggleShelf(clip) },
                            onEdit: {
                                edge.hideWigglePill()
                                store.editingID = clip.id
                                edge.showDesk(animated: true)
                                edge.enableKeyFocusForTyping()
                            }
                        )
                    }
                }
                .frame(height: 76)
            }
        }
    }

    private func copyItemFromWiggleShelf(_ item: ClipItem) {
        PasteController.shared.copyToPasteboard(item)
        TuckHaptics.tap(.alignment)
        withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
            copiedTileID = item.id
        }
        store.flashStatus("Copied to clipboard")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) {
            copiedTileID = nil
            edge.hideWigglePill()
        }
    }

    private func shareItemFromCursor(_ item: ClipItem) {
        var shareObjects: [Any] = []
        if item.kind == .image, let url = item.imageURL { shareObjects = [url] }
        else if item.kind == .file { shareObjects = item.fileURLs }
        else if let text = item.text { shareObjects = [text] }
        guard !shareObjects.isEmpty else { return }
        if let win = NSApp.windows.first(where: { $0 is WiggleCursorPanel }), let v = win.contentView {
            let picker = NSSharingServicePicker(items: shareObjects)
            picker.show(relativeTo: NSRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1), of: v, preferredEdge: .minY)
        }
    }
}

private struct WiggleShelfTileView: View {
    let item: ClipItem
    let isCopied: Bool
    let onCopyToClipboard: () -> Void
    let onEdit: () -> Void

    @ObservedObject private var thumbCache = ThumbnailCache.shared
    @State private var isHovered = false

    var body: some View {
        ZStack {
            tileContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(tileBackground)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(
                            isCopied ? Color.green.opacity(0.90) : (isHovered ? Color.accentColor.opacity(0.75) : Color.white.opacity(0.18)),
                            lineWidth: (isCopied || isHovered) ? 1.4 : 0.75
                        )
                )

            if isCopied {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color.black.opacity(0.56))
                    .overlay(
                        VStack(spacing: 3) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.green)
                            Text("Copied")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .overlay {
            NativeDragTouchOverlay(
                item: item,
                onTap: onCopyToClipboard,
                onEdit: onEdit
            )
        }
        .scaleEffect(isCopied ? 0.96 : (isHovered ? 1.02 : 1.0))
        .animation(.spring(response: 0.22, dampingFraction: 0.84), value: isHovered)
        .animation(.spring(response: 0.22, dampingFraction: 0.84), value: isCopied)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(item.isSecret ? "Secret Shield clip — click to copy" : "Click to copy to clipboard · Drag to drop")
    }

    @ViewBuilder
    private var tileBackground: some View {
        if item.isSecret {
            Color.orange.opacity(0.16)
        } else if item.kind == .color, let hex = item.colorHex {
            Color(hex: hex).opacity(0.32)
        } else if item.kind == .code {
            Color(red: 0.06, green: 0.08, blue: 0.14).opacity(0.68)
        } else {
            Color.primary.opacity(isHovered ? 0.11 : 0.065)
        }
    }

    @ViewBuilder
    private var tileContent: some View {
        if item.isSecret {
            VStack(spacing: 4) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Secret")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("••••••")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            .padding(6)
        } else if item.kind == .image, let url = item.imageURL {
            let _ = thumbCache.revision
            ZStack(alignment: .bottomLeading) {
                if let entry = thumbCache.entry(for: url) {
                    GeometryReader { geo in
                        Image(nsImage: entry.thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                } else {
                    Color.primary.opacity(0.06)
                        .overlay(Image(systemName: "photo").font(.system(size: 15)).foregroundStyle(.secondary))
                }
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                        .padding(4)
                }
            }
        } else if item.kind == .color, let hex = item.colorHex {
            VStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 24, height: 24)
                    .overlay(Circle().stroke(Color.white.opacity(0.55), lineWidth: 1))
                Text(hex)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            .padding(6)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: item.kind.symbol)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(item.kind == .code ? Color.cyan : Color.accentColor)
                    Spacer(minLength: 0)
                    if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }

                Text(tileSnippet)
                    .font(item.kind == .code
                          ? .system(size: 9.5, weight: .medium, design: .monospaced)
                          : .system(size: 10.5, weight: .medium))
                    .foregroundStyle(item.kind == .code ? Color.white.opacity(0.92) : (item.kind == .link ? Color.accentColor : Color.primary))
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(7)
        }
    }

    private var tileSnippet: String {
        if item.kind == .file, let first = item.fileURLs.first {
            let count = item.fileURLs.count
            return count > 1 ? "\(first.lastPathComponent) +\(count - 1)" : first.lastPathComponent
        }
        return item.displayPreviewText
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Glass Tint & Auto-Blend Wallpaper Swatch Strip (Shared by Onboarding & Settings)

private struct GlassTintControlView: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    var compact: Bool = false

    private let presets = ["#38BDF8", "#A855F7", "#F472B6", "#34D399", "#F59E0B", "#FB7185"]

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            HStack(spacing: 6) {
                Text("Glass Tint")
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if prefs.glassTintMode == .auto {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(ambient.ambientColor)
                            .frame(width: 8, height: 8)
                            .shadow(color: ambient.ambientColor.opacity(0.7), radius: 3)
                        Text("Blending with wallpaper")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else if prefs.glassTintMode == .custom {
                    Text(prefs.glassTintHex)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                } else {
                    Text("Pure clear")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: compact ? 6 : 8) {
                // Auto-Blend Wallpaper Pill
                Button {
                    TuckHaptics.tap(.alignment)
                    AmbientChromaSampler.shared.refresh()
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        prefs.glassTintMode = .auto
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(
                                AngularGradient(
                                    colors: [.cyan, .purple, .pink, .orange, .mint, .cyan],
                                    center: .center
                                )
                            )
                            .frame(width: 12, height: 12)
                        Text("Auto")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(
                    prefs.glassTintMode == .auto ? .regular.tint(ambient.ambientColor.opacity(0.35)).interactive() : prefs.glassTheme.chromeGlass,
                    in: Capsule()
                )
                .overlay(Capsule().stroke(prefs.glassTintMode == .auto ? ambient.ambientColor : Color.white.opacity(0.18), lineWidth: prefs.glassTintMode == .auto ? 1.5 : 0.7))

                // Clear (No Tint) Pill
                Button {
                    TuckHaptics.tap(.alignment)
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                        prefs.glassTintMode = .none
                    }
                } label: {
                    Text("Clear")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(prefs.glassTheme.chromeGlass, in: Capsule())
                .overlay(Capsule().stroke(prefs.glassTintMode == .none ? Color.accentColor : Color.white.opacity(0.18), lineWidth: prefs.glassTintMode == .none ? 1.5 : 0.7))

                Spacer(minLength: 2)

                // Curated Optical Jewel Swatches
                ForEach(presets, id: \.self) { hex in
                    let isChosen = prefs.glassTintMode == .custom && prefs.glassTintHex.uppercased() == hex
                    Button {
                        TuckHaptics.tap(.alignment)
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            prefs.glassTintMode = .custom
                            prefs.glassTintHex = hex
                        }
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: compact ? 16 : 19, height: compact ? 16 : 19)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(isChosen ? 0.95 : 0.28), lineWidth: isChosen ? 2 : 0.75)
                            )
                            .scaleEffect(isChosen ? 1.15 : 1.0)
                    }
                    .buttonStyle(.plain)
                }

                // Native macOS Custom Color Picker
                ColorPicker("", selection: Binding(
                    get: { Color(hex: prefs.glassTintHex) },
                    set: { newCol in
                        if let ns = NSColor(newCol).usingColorSpace(.sRGB) {
                            prefs.glassTintMode = .custom
                            prefs.glassTintHex = ns.hexString
                        }
                    }
                ), supportsOpacity: false)
                .labelsHidden()
                .frame(width: 22, height: 22)
            }

            if prefs.glassTintMode != .none {
                HStack(spacing: 8) {
                    Text("Tint Strength")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $prefs.glassTintIntensity, in: 0.06...0.52)
                    Text("\(Int(round(prefs.glassTintIntensity * 100)))%")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .trailing)
                }
            }
        }
    }
}

// MARK: - First-Run Singularity Setup & Appearance Sheet

struct OnboardingSheetView: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    @ObservedObject var loginMgr = LaunchAtLoginManager.shared
    @ObservedObject var cloudSync = CloudSyncEngine.shared
    let onFinish: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [prefs.glassTheme.activeTintColor ?? Color.accentColor, Color.accentColor],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 50, height: 50)
                    Image(systemName: "paperclip")
                        .font(.system(size: 23, weight: .bold))
                        .foregroundStyle(.white)
                }
                .shadow(color: (prefs.glassTheme.activeTintColor ?? Color.accentColor).opacity(0.45), radius: 14, y: 4)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Tuck Me")
                        .font(.system(size: 24, weight: .bold))
                        .tracking(-0.5)
                    Text("Your Spatial Liquid Glass Desk & Capture Studio")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.interactive(), in: Circle())
            }

            // 1. Live Optical Glass Theme Picker
            VStack(alignment: .leading, spacing: 7) {
                Text("Glass Material")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(GlassTheme.allCases) { theme in
                            let selected = prefs.glassTheme == theme
                            Button {
                                TuckHaptics.tap(.alignment)
                                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                                    prefs.glassTheme = theme
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Image(systemName: theme.symbol)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    Text(theme.rawValue)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(theme.subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .topLeading)
                                .padding(10)
                            }
                            .buttonStyle(TuckPressButtonStyle())
                            .glassEffect(theme.cardGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .stroke(selected ? Color.accentColor : Color.white.opacity(0.22), lineWidth: selected ? 1.8 : 0.8)
                            )
                        }
                    }
                }
            }

            // 2. Glass Tint & Auto-Blend with Desktop Wallpaper!
            GlassTintControlView(compact: false)
                .padding(13)
                .glassEffect(prefs.glassTheme.chromeGlass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            // 3. Capture Shortcut Row (Direct: reversible ⇧⌘4 takeover; App Store: ⇧⌥4 info)
            if !AppDistribution.isAppStore {
                HStack(spacing: 12) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Color.accentColor.opacity(0.15)))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Take over macOS ⇧⌘4 Capture")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Drag any region → instant Snap, Live Scroll Stitch, OCR, or Markup. Reversibly restores stock ⇧⌘4 anytime.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { prefs.takeOverShiftCmd4 },
                        set: { edge.applyShiftCmd4Takeover($0, updateSystemPlist: true) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(12)
                .glassEffect(prefs.glassTheme.chromeGlass, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            // 4. Launch at Login + Accessibility / Haptics Row
            HStack(spacing: 9) {
                Toggle(isOn: Binding(
                    get: { loginMgr.isEnabled },
                    set: { loginMgr.setEnabled($0) }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Launch at Login")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Always ready")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .padding(11)
                .glassEffect(prefs.glassTheme.chromeGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if !AppDistribution.isAppStore {
                    HStack(spacing: 8) {
                        Image(systemName: PasteController.hasAccessibilityPermission ? "checkmark.seal.fill" : "hand.tap.fill")
                            .foregroundStyle(PasteController.hasAccessibilityPermission ? Color.green : Color.orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Accessibility")
                                .font(.system(size: 12, weight: .semibold))
                            Text(PasteController.hasAccessibilityPermission ? "1-click paste on" : "Auto-paste & wiggle")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 2)
                        if !PasteController.hasAccessibilityPermission {
                            Button("Grant") { PasteController.requestAccessibilityPrompt() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)
                        }
                    }
                    .padding(11)
                    .glassEffect(prefs.glassTheme.chromeGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Toggle(isOn: $prefs.hapticsEnabled) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Haptics")
                                .font(.system(size: 12, weight: .semibold))
                            Text("Trackpad ticks")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .padding(11)
                    .glassEffect(prefs.glassTheme.chromeGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            Spacer(minLength: 2)

            HStack {
                Text("Bump right edge · ⌥V · \(AppDistribution.defaultCaptureShortcutLabel) · Wiggle gesture")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onFinish) {
                    Label("Start Tucking", systemImage: "arrow.right")
                        .font(.system(size: 13.5, weight: .bold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .foregroundStyle(.white)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.88)).interactive(), in: Capsule())
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(
            .regular.tint((prefs.glassTheme.activeTintColor ?? Color(nsColor: .windowBackgroundColor)).opacity(prefs.glassTintMode == .none ? 0.28 : prefs.glassTintIntensity * 0.55)),
            in: RoundedRectangle(cornerRadius: 28, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [(prefs.glassTheme.activeTintColor ?? Color.white).opacity(0.55), Color.white.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
    }
}

// MARK: - Settings & Optical Appearance Popover

struct TuckSettingsView: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    @ObservedObject var loginMgr = LaunchAtLoginManager.shared
    @ObservedObject var cloudSync = CloudSyncEngine.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Tuck Me")
                    .font(.system(size: 14, weight: .semibold))
                Text(AppDistribution.flavorName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Setup Guide") {
                    edge.isSettingsPresented = false
                    edge.showOnboarding()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }

            // Glass Material Picker
            VStack(alignment: .leading, spacing: 5) {
                Text("Glass Style")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Picker("", selection: $prefs.glassTheme) {
                    ForEach(GlassTheme.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
            }

            // Glass Tint & Auto-Blend with Desktop Wallpaper!
            GlassTintControlView(compact: true)

            Divider()

            HStack {
                Text("Edge Side")
                    .font(.system(size: 12))
                Spacer()
                Picker("", selection: Binding(
                    get: { prefs.edgeSide },
                    set: { edge.setEdgeSide($0) }
                )) {
                    ForEach(EdgeSide.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
            }

            Toggle("Launch at Login", isOn: Binding(
                get: { loginMgr.isEnabled },
                set: { loginMgr.setEnabled($0) }
            ))
            .font(.system(size: 12))

            if !AppDistribution.isAppStore {
                Toggle("Take over macOS ⇧⌘4 Capture", isOn: Binding(
                    get: { prefs.takeOverShiftCmd4 },
                    set: { edge.applyShiftCmd4Takeover($0, updateSystemPlist: true) }
                ))
                .font(.system(size: 12))
            }

            Toggle("Auto-Peek confirmation on ⌘C", isOn: $prefs.autoPeekOnCopy)
                .font(.system(size: 12))

            Toggle("Trackpad haptic feedback", isOn: $prefs.hapticsEnabled)
                .font(.system(size: 12))

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: cloudSync.status.symbol)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(cloudSync.status.isHealthy ? Color.accentColor : Color.orange)
                    Text("iCloud Sync (Mac & iPhone)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(cloudSync.status.label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Toggle("Sync Clips via Private iCloud", isOn: $cloudSync.isSyncEnabled)
                    .font(.system(size: 12))

                Toggle("Sync Screenshots & Images (≤15 MB)", isOn: $cloudSync.syncImagesEnabled)
                    .font(.system(size: 12))
                    .disabled(!cloudSync.isSyncEnabled)

                HStack {
                    Text("Secrets & passwords never leave this Mac.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Sync Now") {
                        Task { @MainActor in
                            await cloudSync.fetchChangesNow()
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(!cloudSync.isSyncEnabled)
                }
            }

            Divider()

            Text("Wiggle Gesture (FilePane Style)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Toggle("Enable Wiggle Triggers", isOn: $prefs.wiggleEnabled)
                .font(.system(size: 12))
            Toggle("Drag-Wiggle (Drop Pill + Edge)", isOn: $prefs.dragWiggleEnabled)
                .font(.system(size: 12))
                .disabled(!prefs.wiggleEnabled)
            Toggle(AppDistribution.isAppStore ? "Quick-Summon Wiggle" : "Selection-Wiggle (Action Pill)", isOn: $prefs.selectionWiggleEnabled)
                .font(.system(size: 12))
                .disabled(!prefs.wiggleEnabled)

            HStack {
                Text("Sensitivity")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Slider(value: $prefs.wiggleSensitivity, in: 0.15...0.95)
            }
            .disabled(!prefs.wiggleEnabled)

            Divider()

            let mb = Double(store.totalMediaBytes) / (1024 * 1024)
            Text(String(format: "Retention: %dd · Media: %.1f / %d MB", prefs.retentionDays, mb, prefs.maxMediaMB))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if !AppDistribution.isAppStore {
                    Button(PasteController.hasAccessibilityPermission ? "Accessibility ✓" : "Grant Accessibility") {
                        PasteController.requestAccessibilityPrompt()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                Button("Clear Unpinned", role: .destructive) {
                    store.clearUnpinned()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 324)
    }
}

// MARK: - Staggered Spring Choreography & Tactile Press Style

private struct StaggeredEntranceModifier: ViewModifier {
    let index: Int
    let appeared: Bool
    let instant: Bool

    func body(content: Content) -> some View {
        let delay = instant ? 0 : Double(min(index, 8)) * 0.032
        content
            .opacity(instant || appeared ? 1 : 0)
            .offset(x: instant || appeared ? 0 : 26)
            .scaleEffect(instant || appeared ? 1.0 : 0.95, anchor: .trailing)
            .animation(
                instant ? nil : .spring(response: 0.38, dampingFraction: 0.84).delay(delay),
                value: appeared
            )
    }
}

private extension View {
    func staggeredEntrance(index: Int, appeared: Bool, instant: Bool) -> some View {
        modifier(StaggeredEntranceModifier(index: index, appeared: appeared, instant: instant))
    }
}

struct TuckPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.965 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}
