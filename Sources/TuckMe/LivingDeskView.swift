import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Root Switcher inside the Liquid Glass Edge Panel

struct EdgeRootView: View {
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var prefs = TuckPrefs.shared

    var body: some View {
        ZStack {
            switch edge.mode {
            case .handle:
                EdgeHandleView()
            case .peek:
                PeekConfirmationCard()
            case .desk:
                LivingDeskPanelView()
            }
        }
        .frame(width: edge.panelSize.width, height: edge.panelSize.height)
        .onHover { hovering in
            edge.panelHoverChanged(hovering)
        }
        .onDrop(of: [.fileURL, .image, .png, .utf8PlainText, .url], isTargeted: $edge.isDropTargeted) { providers in
            let ok = ClipboardWatcher.shared.ingestDroppedProviders(providers, triggerPeek: false)
            if ok {
                store.flashStatus("Tucked into Living Desk")
                edge.showDesk(animated: true)
            }
            return ok
        }
    }
}

// MARK: - Resting Stage: Whisper-Thin Liquid Glass Edge Handle & Drop Target

private struct EdgeHandleView: View {
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared

    var body: some View {
        VStack(spacing: 6) {
            if !store.queueIDs.isEmpty {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 5, height: 5)
            }
            Capsule(style: .continuous)
                .fill(edge.isDropTargeted ? Color.accentColor : Color.primary.opacity(0.42))
                .frame(width: 3.5, height: 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            edge.showDesk(animated: true)
        }
        .help("Hover, click, drop, or press ⌥V to open Tuck Me")
    }
}

// MARK: - Stage 1: Smart Confirmation Peek Card (Single ⌘C / Capture)

private struct PeekConfirmationCard: View {
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared

    var body: some View {
        if let item = store.latestPeekItem ?? store.items.first {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    // Leading Visual (Thumbnail, Color Swatch, or App Icon)
                    peekLeadingVisual(for: item)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            if item.isSecret {
                                Label("Secret · \(item.secretSecondsRemaining ?? 60)s", systemImage: "lock.shield.fill")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.orange)
                            } else {
                                Text("Tucked")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                if let app = item.sourceAppName, !app.isEmpty {
                                    Text("· \(app)")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            Button {
                                edge.showDesk(animated: true)
                            } label: {
                                Label("Desk", systemImage: "sidebar.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }

                        Text(item.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                            .font(item.kind == .code ? .system(size: 11.5, design: .monospaced) : .system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                    }
                }

                // 1-Tap Instant Actions Row
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 6) {
                        if !item.isSecret {
                            PeekActionChip(title: item.isPinned ? "Pinned" : "Pin", symbol: item.isPinned ? "pin.fill" : "pin") {
                                store.togglePin(id: item.id)
                            }
                        }

                        if item.kind == .image {
                            PeekActionChip(title: "Markup", symbol: "pencil.tip.crop.circle") {
                                edge.collapseToHandle(animated: true)
                                MarkupWindowController.shared.open(for: item)
                            }
                            if let ocr = item.ocrText, !ocr.isEmpty {
                                PeekActionChip(title: "Paste OCR", symbol: "text.viewfinder") {
                                    PasteController.shared.pasteString(ocr, label: "OCR text")
                                }
                            }
                        } else if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                            PeekActionChip(title: "Clean URL", symbol: "sparkles") {
                                PasteController.shared.pasteString(clean, label: "Cleaned URL")
                            }
                        } else if item.kind == .text || item.kind == .note || item.kind == .code {
                            PeekActionChip(title: "Edit", symbol: "pencil") {
                                edge.showDesk(animated: true)
                                store.editingID = item.id
                                edge.enableKeyFocusForTyping()
                            }
                            PeekActionChip(title: "Plain", symbol: "textformat") {
                                PasteController.shared.pasteItem(item, plainTextOnly: true)
                            }
                        }

                        Spacer(minLength: 2)

                        if !item.isSecret {
                            PeekActionChip(title: store.queueIDs.contains(item.id) ? "Queued" : "Queue", symbol: "rectangle.stack.badge.plus") {
                                store.toggleQueue(id: item.id)
                            }
                        }
                    }
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            Text("Tuck Me Ready")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func peekLeadingVisual(for item: ClipItem) -> some View {
        if item.kind == .image, let url = item.imageURL, let img = NSImage(contentsOf: url) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.75))
        } else if item.kind == .color, let hex = item.colorHex {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 44, height: 44)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.primary.opacity(0.18), lineWidth: 0.75))
        } else if let appIcon = store.iconForBundle(item.sourceBundleID) {
            Image(nsImage: appIcon)
                .resizable()
                .frame(width: 32, height: 32)
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
        } else {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor.opacity(0.12)))
        }
    }
}

private struct PeekActionChip: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

// MARK: - Stage 2: Full Living Desk Edge Strip

private struct LivingDeskPanelView: View {
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var capture = CaptureEngine.shared

    var body: some View {
        VStack(spacing: 0) {
            // 1. Header Bar (Title + Pin Open + Settings)
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                    Text("Tuck Me")
                        .font(.system(size: 14, weight: .semibold))
                    if prefs.isPaused {
                        Text("PAUSED")
                            .font(.system(size: 9.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.orange.opacity(0.22)))
                            .foregroundStyle(.orange)
                    }
                }

                Spacer()

                Text("⌥V")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Color.primary.opacity(0.14), lineWidth: 0.75))

                Button {
                    edge.togglePinDeskOpen()
                } label: {
                    Image(systemName: prefs.isDeskPinnedOpen ? "pin.fill" : "pin")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(prefs.isDeskPinnedOpen ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.interactive(), in: Circle())
                .help(prefs.isDeskPinnedOpen ? "Unpin Living Desk (auto-tuck)" : "Pin Living Desk Open")

                Button {
                    edge.isSettingsPresented.toggle()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(edge.isSettingsPresented ? Color.accentColor : .secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.interactive(), in: Circle())
                .popover(isPresented: $edge.isSettingsPresented, arrowEdge: .leading) {
                    TuckSettingsView()
                }
                .help("Tuck Me Preferences")
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // 2. CleanShot-Killer Built-In Capture Bar (6 One-Tap Tools)
            GlassEffectContainer(spacing: 5) {
                HStack(spacing: 5) {
                    CaptureBarButton(title: "Region", symbol: "viewfinder") {
                        CaptureEngine.shared.captureRegion()
                    }
                    CaptureBarButton(title: "Window", symbol: "macwindow") {
                        CaptureEngine.shared.captureWindow()
                    }
                    CaptureBarButton(title: capture.isCapturingScroll ? "Stop" : "Scroll", symbol: "arrow.up.and.down.text.horizontal", active: capture.isCapturingScroll) {
                        CaptureEngine.shared.startScrollingCapture()
                    }
                    CaptureBarButton(title: "OCR", symbol: "text.viewfinder") {
                        CaptureEngine.shared.captureOCRText()
                    }
                    CaptureBarButton(title: "Color", symbol: "eyedropper") {
                        CaptureEngine.shared.captureColor()
                    }
                    CaptureBarButton(title: "Note", symbol: "plus") {
                        _ = store.createQuickNote()
                        edge.enableKeyFocusForTyping()
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.bottom, 8)

            // Gentle Accessibility permission pill ONLY if missing (never blocks the app!)
            if !PasteController.hasAccessibilityPermission {
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Text("Enable Accessibility for 1-click auto-paste & wiggle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Grant") {
                        PasteController.requestAccessibilityPrompt()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.11)))
                .padding(.horizontal, 12)
                .padding(.bottom, 7)
            }

            // 3. Search Bar (Searches text + Apple Vision OCR inside screenshots!)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Search clips & screenshot text…", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onTapGesture {
                        edge.isSearchFocused = true
                        edge.enableKeyFocusForTyping()
                    }
                if !store.searchText.isEmpty {
                    Button {
                        store.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 7)

            // 4. Filter Lens Chips
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 5) {
                    HStack(spacing: 5) {
                        ForEach(FilterLens.allCases) { lens in
                            let selected = store.activeLens == lens
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) {
                                    store.activeLens = lens
                                }
                            } label: {
                                Text(lens.rawValue)
                                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                            }
                            .buttonStyle(TuckPressButtonStyle())
                            .background(
                                Capsule()
                                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.04))
                            )
                        }
                    }
                    .padding(.horizontal, 12)
                }
            }
            .padding(.bottom, 6)

            // Live status toast banner if active
            if let status = store.statusBanner {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(status)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor.opacity(0.12)))
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            Divider().opacity(0.18)

            // 5. Living Desk Content (Pinned Staples + Live Stack)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    let pinned = store.pinnedItems
                    let live = store.liveItems

                    if !pinned.isEmpty {
                        SectionHeaderRow(title: "Pinned Staples", count: pinned.count, symbol: "pin.fill")
                        ForEach(Array(pinned.enumerated()), id: \.element.id) { idx, item in
                            ClipCardView(item: item, shortcutIndex: idx < 9 ? idx + 1 : nil)
                        }
                    }

                    if !live.isEmpty {
                        SectionHeaderRow(title: "Live Desk", count: live.count, symbol: "clock")
                            .padding(.top, pinned.isEmpty ? 0 : 4)
                        let offset = pinned.count
                        ForEach(Array(live.enumerated()), id: \.element.id) { idx, item in
                            let num = offset + idx + 1
                            ClipCardView(item: item, shortcutIndex: num <= 9 ? num : nil)
                        }
                    }

                    if pinned.isEmpty && live.isEmpty {
                        EmptyDeskPlaceholder(hasSearch: !store.searchText.isEmpty)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }

            // 6. Deal & Merge Multi-Copy Queue Tray (visible whenever items are queued!)
            if !store.queueIDs.isEmpty {
                Divider().opacity(0.22)
                QueueTrayView()
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(edge.isDropTargeted ? Color.accentColor : Color.clear, lineWidth: 2.5)
                .padding(1)
        )
    }
}

private struct CaptureBarButton: View {
    let title: String
    let symbol: String
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(active ? Color.red : .primary)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

private struct SectionHeaderRow: View {
    let title: String
    let count: Int
    let symbol: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(count)")
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

private struct EmptyDeskPlaceholder: View {
    let hasSearch: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: hasSearch ? "magnifyingglass" : "sparkles.rectangle.stack")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(hasSearch ? "No matching clips" : "Your Living Desk is ready")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(hasSearch ? "Try another word — screenshot OCR is searchable too." : "Copy anything with ⌘C, wiggle over a selection, drag files here, or tap + Note.")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}

// MARK: - Rich Living Desk Clip Card (1-Click Paste, Native Drag-Out, Inline Edit, Context Menu)

private struct ClipCardView: View {
    let item: ClipItem
    let shortcutIndex: Int?

    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared
    @State private var isHovered = false
    @State private var draftText = ""

    private var queuePosition: Int? {
        store.queueIDs.firstIndex(of: item.id).map { $0 + 1 }
    }

    private var isEditing: Bool {
        store.editingID == item.id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Card Meta Header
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

                Text(item.isSecret ? "Protected Secret" : (item.sourceAppName ?? item.kind.label))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.isSecret ? .orange : .secondary)
                    .lineLimit(1)

                if item.kind == .note {
                    Text("NOTE")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .foregroundStyle(Color.accentColor)
                }

                if item.isSecret, let rem = item.secretSecondsRemaining {
                    Text("Shreds \(rem)s")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                }

                Spacer(minLength: 4)

                if let q = queuePosition {
                    Text("#\(q)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.accentColor))
                        .foregroundStyle(.white)
                }

                if let num = shortcutIndex, !isHovered {
                    Text("\(num)")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.primary.opacity(0.06)))
                }

                Text(item.relativeTime)
                    .font(.system(size: 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            // Card Main Content OR Inline Note/Text Editor
            if isEditing {
                inlineEditor
            } else {
                cardPreviewContent
            }

            // Subtle Hover Quick Action Bar
            if isHovered && !isEditing {
                HStack(spacing: 5) {
                    if !item.isSecret {
                        MiniCardButton(symbol: item.isPinned ? "pin.fill" : "pin", help: item.isPinned ? "Unpin" : "Pin to Staples", active: item.isPinned) {
                            store.togglePin(id: item.id)
                        }
                        MiniCardButton(symbol: queuePosition != nil ? "rectangle.stack.fill" : "rectangle.stack.badge.plus", help: "Add/Remove from Deal Queue", active: queuePosition != nil) {
                            store.toggleQueue(id: item.id)
                        }
                    }

                    if item.kind == .image {
                        MiniCardButton(symbol: "pencil.tip.crop.circle", help: "Markup / Redact / Crop") {
                            MarkupWindowController.shared.open(for: item)
                        }
                        if let ocr = item.ocrText, !ocr.isEmpty {
                            MiniCardButton(symbol: "text.viewfinder", help: "Paste Extracted OCR Text") {
                                PasteController.shared.pasteString(ocr, label: "OCR text")
                            }
                        }
                    } else if item.kind == .link, let raw = item.text {
                        if let clean = SmartTransforms.cleanURL(raw) {
                            MiniCardButton(symbol: "sparkles", help: "Paste Clean URL (no trackers)") {
                                PasteController.shared.pasteString(clean, label: "Cleaned URL")
                            }
                        }
                        MiniCardButton(symbol: "arrow.up.right.square", help: "Open URL") {
                            if let u = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                NSWorkspace.shared.open(u)
                            }
                        }
                    } else if item.kind == .file, let first = item.fileURLs.first {
                        MiniCardButton(symbol: "folder", help: "Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([first])
                        }
                    } else if item.kind == .color, let hex = item.colorHex {
                        if let rgb = SmartTransforms.rgbString(from: hex) {
                            MiniCardButton(symbol: "paintpalette", help: "Paste \(rgb)") {
                                PasteController.shared.pasteString(rgb, label: rgb)
                            }
                        }
                    } else if !item.isSecret {
                        MiniCardButton(symbol: "pencil", help: "Edit Inline") {
                            draftText = item.text ?? ""
                            store.editingID = item.id
                            edge.enableKeyFocusForTyping()
                        }
                        if item.kind == .code, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
                            MiniCardButton(symbol: "curlybraces", help: "Paste Pretty JSON") {
                                PasteController.shared.pasteString(pretty, label: "Pretty JSON")
                            }
                        }
                        MiniCardButton(symbol: "textformat", help: "Paste Plain Text") {
                            PasteController.shared.pasteItem(item, plainTextOnly: true)
                        }
                    }

                    Spacer()

                    MiniCardButton(symbol: "trash", help: "Delete Clip", destructive: true) {
                        withAnimation(.easeOut(duration: 0.16)) {
                            store.delete(id: item.id)
                        }
                    }
                }
                .padding(.top, 2)
                .transition(.opacity)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.085) : Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            queuePosition != nil ? Color.accentColor.opacity(0.6) :
                            (item.isPinned ? Color.accentColor.opacity(0.24) : Color.primary.opacity(0.075)),
                            lineWidth: queuePosition != nil ? 1.4 : 0.75
                        )
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            guard !isEditing else { return }
            PasteController.shared.pasteItem(item)
        }
        .onDrag {
            dragProvider(for: item)
        }
        .contextMenu {
            cardContextMenu
        }
    }

    @ViewBuilder
    private var cardPreviewContent: some View {
        switch item.kind {
        case .image:
            VStack(alignment: .leading, spacing: 5) {
                if let url = item.imageURL, let img = NSImage(contentsOf: url) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: .infinity, maxHeight: 132)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                if item.ocrWordCount > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "text.viewfinder")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.accentColor)
                        Text("OCR: \(item.ocrWordCount) words · \(item.ocrText?.replacingOccurrences(of: "\n", with: " ") ?? "")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

        case .color:
            let hex = item.colorHex ?? "#007AFF"
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(hex: hex))
                    .frame(width: 36, height: 36)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.primary.opacity(0.18), lineWidth: 0.75))
                VStack(alignment: .leading, spacing: 2) {
                    Text(hex)
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    if let rgb = SmartTransforms.rgbString(from: hex) {
                        Text(rgb)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

        case .file:
            HStack(spacing: 8) {
                if let first = item.fileURLs.first {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: first.path))
                        .resizable()
                        .frame(width: 28, height: 28)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(1)
                    if let firstPath = item.filePaths.first {
                        Text(URL(fileURLWithPath: firstPath).deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

        case .link:
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                Text(item.text ?? "")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

        case .code:
            Text(item.displayPreviewText)
                .font(.system(size: 11.2, design: .monospaced))
                .foregroundStyle(.primary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))

        case .text, .note:
            Text(item.displayPreviewText)
                .font(.system(size: 12.5))
                .foregroundStyle(item.isSecret ? .orange : .primary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var inlineEditor: some View {
        VStack(alignment: .trailing, spacing: 6) {
            TextEditor(text: $draftText)
                .font(.system(size: 12.5))
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 74, maxHeight: 150)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                .onAppear {
                    draftText = item.text ?? ""
                }
            HStack(spacing: 6) {
                Button("Cancel") {
                    store.editingID = nil
                    edge.releaseKeyFocus()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Save") {
                    store.updateText(id: item.id, newText: draftText)
                    store.editingID = nil
                    edge.releaseKeyFocus()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
            }
        }
    }

    @ViewBuilder
    private var cardContextMenu: some View {
        Button("Paste") { PasteController.shared.pasteItem(item) }
        if item.kind == .text || item.kind == .code || item.kind == .link || item.kind == .note {
            Button("Paste as Plain Text") { PasteController.shared.pasteItem(item, plainTextOnly: true) }
        }
        Button("Copy Only (Keep Desk Open)") {
            PasteController.shared.copyToPasteboard(item)
            store.flashStatus("Copied to clipboard")
        }
        Divider()
        if !item.isSecret {
            Button(item.isPinned ? "Unpin" : "Pin to Staples") { store.togglePin(id: item.id) }
            Button(queuePosition != nil ? "Remove from Deal Queue" : "Add to Deal Queue") { store.toggleQueue(id: item.id) }
        }
        if item.kind == .image {
            Button("Markup / Redact / Crop…") { MarkupWindowController.shared.open(for: item) }
            if let ocr = item.ocrText, !ocr.isEmpty {
                Button("Paste Extracted OCR Text") { PasteController.shared.pasteString(ocr, label: "OCR text") }
            }
        }
        if item.kind == .link, let raw = item.text {
            if let clean = SmartTransforms.cleanURL(raw) {
                Button("Paste Clean URL (Strip Trackers)") { PasteController.shared.pasteString(clean, label: "Clean URL") }
            }
            Button("Open in Browser") {
                if let u = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) { NSWorkspace.shared.open(u) }
            }
        }
        if item.kind == .code, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
            Button("Paste Pretty-Printed JSON") { PasteController.shared.pasteString(pretty, label: "Pretty JSON") }
        }
        if item.kind == .color, let hex = item.colorHex {
            if let rgb = SmartTransforms.rgbString(from: hex) {
                Button("Paste \(rgb)") { PasteController.shared.pasteString(rgb, label: rgb) }
            }
            if let hsl = SmartTransforms.hslString(from: hex) {
                Button("Paste \(hsl)") { PasteController.shared.pasteString(hsl, label: hsl) }
            }
        }
        if item.kind == .file, let first = item.fileURLs.first {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([first]) }
        }
        if !item.isSecret && (item.kind == .text || item.kind == .note || item.kind == .code || item.kind == .link) {
            Button("Edit Inline") {
                draftText = item.text ?? ""
                store.editingID = item.id
                edge.enableKeyFocusForTyping()
            }
        }
        Divider()
        Button("Delete", role: .destructive) { store.delete(id: item.id) }
    }

    private func dragProvider(for item: ClipItem) -> NSItemProvider {
        switch item.kind {
        case .image:
            if let url = item.imageURL, let provider = NSItemProvider(contentsOf: url) {
                return provider
            }
        case .file:
            if let url = item.fileURLs.first, let provider = NSItemProvider(contentsOf: url) {
                return provider
            }
        case .color:
            return NSItemProvider(object: (item.colorHex ?? "") as NSString)
        case .text, .code, .link, .note:
            return NSItemProvider(object: (item.text ?? "") as NSString)
        }
        return NSItemProvider(object: item.displayPreviewText as NSString)
    }
}

private struct MiniCardButton: View {
    let symbol: String
    let help: String
    var active: Bool = false
    var destructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(destructive ? Color.red.opacity(0.85) : (active ? Color.accentColor : .secondary))
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
        }
        .buttonStyle(TuckPressButtonStyle())
        .help(help)
    }
}

// MARK: - Multi-Copy Deal & Merge Queue Tray

private struct QueueTrayView: View {
    @ObservedObject var store = ClipStore.shared

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("Queue · \(store.queueIDs.count) staged")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                Spacer()
                Button("Clear") {
                    store.clearQueue()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 7) {
                Button {
                    PasteController.shared.dealNextFromQueue()
                } label: {
                    Label("Deal Next (#1)", systemImage: "arrow.right.doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    PasteController.shared.mergeAndPasteQueue()
                } label: {
                    Label("Merge All", systemImage: "text.append")
                        .font(.system(size: 11.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }
}

// MARK: - FilePane-Style Cursor Wiggle Pill View

struct WigglePillView: View {
    @ObservedObject var edge = EdgePanelController.shared
    @ObservedObject var store = ClipStore.shared
    @State private var dropActive = false

    var body: some View {
        Group {
            switch edge.wiggleMode {
            case .hidden:
                EmptyView()

            case .dragDrop:
                HStack(spacing: 10) {
                    Image(systemName: dropActive ? "arrow.down.circle.fill" : "tray.and.arrow.down.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Drop to Tuck Me")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Release here or on the edge")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(dropActive ? Color.accentColor : Color.accentColor.opacity(0.35), lineWidth: dropActive ? 2.5 : 1)
                        .padding(1)
                )
                .onDrop(of: [.fileURL, .image, .png, .utf8PlainText, .url], isTargeted: $dropActive) { providers in
                    let ok = ClipboardWatcher.shared.ingestDroppedProviders(providers, triggerPeek: false)
                    if ok {
                        store.flashStatus("Tucked via Wiggle Drop")
                        edge.hideWigglePill()
                        edge.showDesk(animated: true)
                    }
                    return ok
                }

            case .selectionActions(let item):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 7) {
                        Image(systemName: item.kind.symbol)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                        Text(item.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                        Spacer()
                        Button {
                            edge.hideWigglePill()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            WiggleChip(title: item.isPinned ? "Pinned" : "Pin", symbol: item.isPinned ? "pin.fill" : "pin") {
                                store.togglePin(id: item.id)
                                edge.hideWigglePill()
                            }

                            if item.kind == .image {
                                WiggleChip(title: "Markup", symbol: "pencil.tip.crop.circle") {
                                    edge.hideWigglePill()
                                    MarkupWindowController.shared.open(for: item)
                                }
                            } else if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                                WiggleChip(title: "Clean URL", symbol: "sparkles") {
                                    PasteController.shared.pasteString(clean, label: "Clean URL")
                                }
                            } else if item.kind == .code, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
                                WiggleChip(title: "Pretty JSON", symbol: "curlybraces") {
                                    PasteController.shared.pasteString(pretty, label: "Pretty JSON")
                                }
                            } else {
                                WiggleChip(title: "Plain", symbol: "textformat") {
                                    PasteController.shared.pasteItem(item, plainTextOnly: true)
                                }
                            }

                            WiggleChip(title: "Queue", symbol: "rectangle.stack.badge.plus") {
                                store.toggleQueue(id: item.id)
                                store.flashStatus("Added to Deal Queue")
                                edge.hideWigglePill()
                            }

                            WiggleChip(title: "Share", symbol: "square.and.arrow.up") {
                                shareItemFromCursor(item)
                            }

                            WiggleChip(title: "Desk", symbol: "sidebar.right") {
                                edge.hideWigglePill()
                                edge.showDesk(animated: true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .quickSummon:
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Label("Tuck Me Quick Actions", systemImage: "paperclip")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            edge.hideWigglePill()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    GlassEffectContainer(spacing: 5) {
                        HStack(spacing: 5) {
                            WiggleChip(title: "Region", symbol: "viewfinder") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.captureRegion()
                            }
                            WiggleChip(title: "Scroll", symbol: "arrow.up.and.down.text.horizontal") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.startScrollingCapture()
                            }
                            WiggleChip(title: "OCR", symbol: "text.viewfinder") {
                                edge.hideWigglePill()
                                CaptureEngine.shared.captureOCRText()
                            }
                            WiggleChip(title: "Note", symbol: "plus") {
                                edge.hideWigglePill()
                                _ = store.createQuickNote()
                                edge.showDesk(animated: true)
                                edge.enableKeyFocusForTyping()
                            }
                            WiggleChip(title: "Desk", symbol: "sidebar.right") {
                                edge.hideWigglePill()
                                edge.showDesk(animated: true)
                            }
                        }
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onHover { hovering in
            edge.pauseWiggleDismiss(hovering)
        }
    }

    private func shareItemFromCursor(_ item: ClipItem) {
        var shareObjects: [Any] = []
        if item.kind == .image, let url = item.imageURL {
            shareObjects = [url]
        } else if item.kind == .file {
            shareObjects = item.fileURLs
        } else if let text = item.text {
            shareObjects = [text]
        }
        guard !shareObjects.isEmpty else { return }
        if let win = NSApp.windows.first(where: { $0 is WiggleCursorPanel }), let v = win.contentView {
            let picker = NSSharingServicePicker(items: shareObjects)
            picker.show(relativeTo: NSRect(x: v.bounds.midX, y: v.bounds.midY, width: 1, height: 1), of: v, preferredEdge: .minY)
        }
    }
}

private struct WiggleChip: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

// MARK: - Compact Preferences Popover

struct TuckSettingsView: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var store = ClipStore.shared
    @ObservedObject var edge = EdgePanelController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tuck Me Settings")
                .font(.system(size: 14, weight: .semibold))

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

            Toggle("Auto-Peek confirmation on ⌘C", isOn: $prefs.autoPeekOnCopy)
                .font(.system(size: 12))

            Divider()

            Text("Wiggle Gesture (FilePane Style)")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Toggle("Enable Wiggle Triggers", isOn: $prefs.wiggleEnabled)
                .font(.system(size: 12))
            Toggle("Drag-Wiggle (Drop Pill + Edge)", isOn: $prefs.dragWiggleEnabled)
                .font(.system(size: 12))
                .disabled(!prefs.wiggleEnabled)
            Toggle("Selection-Wiggle (Action Pill)", isOn: $prefs.selectionWiggleEnabled)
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

            HStack {
                let mb = Double(store.totalMediaBytes) / (1024 * 1024)
                Text(String(format: "Retention: %dd · Media: %.1f / %d MB", prefs.retentionDays, mb, prefs.maxMediaMB))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
            }

            HStack(spacing: 8) {
                Button(PasteController.hasAccessibilityPermission ? "Accessibility ✓" : "Grant Accessibility") {
                    PasteController.requestAccessibilityPrompt()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button("Clear Unpinned", role: .destructive) {
                    store.clearUnpinned()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 296)
    }
}

// MARK: - Emil Kowalski Tactile Press Button Style (scale 0.97)

struct TuckPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}
