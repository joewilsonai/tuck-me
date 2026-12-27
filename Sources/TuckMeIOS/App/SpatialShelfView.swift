import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import TuckMeCore

struct SpatialShelfView: View {
    @ObservedObject var store = IOSClipStore.shared
    @ObservedObject var prefs = IOSPrefs.shared
    @ObservedObject var cloudSync = CloudSyncEngine.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lensNS

    @State private var showSettings = false
    @State private var showPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var isSearchExpanded = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            SpatialAmbientBackdrop()

            VStack(spacing: 0) {
                topChromeBar
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)

                lensFilterRail
                    .padding(.bottom, 10)

                // CRITICAL iOS 27 rule: Keep vertical ScrollView outside GlassEffectContainer for 120Hz fluidity!
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        let pinned = store.pinnedItems
                        let recent = store.recentItems

                        if !pinned.isEmpty {
                            sectionHeading(title: "Pinned", symbol: "pin.fill", count: pinned.count)
                            ForEach(pinned) { item in
                                IOSSpatialClipCard(item: item)
                            }
                        }

                        if !recent.isEmpty {
                            if !pinned.isEmpty {
                                sectionHeading(title: "Recent Across Devices", symbol: "sparkles.rectangle.stack", count: recent.count)
                                    .padding(.top, 6)
                            }
                            ForEach(recent) { item in
                                IOSSpatialClipCard(item: item)
                            }
                        }

                        if pinned.isEmpty && recent.isEmpty {
                            emptyShelfCard
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 118)
                }
                .refreshable {
                    IOSHaptics.light()
                    await cloudSync.fetchChangesNow()
                    store.reloadFromSharedStore()
                }
            }

            // Floating Confirmation Toast
            if let toast = store.toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(prefs.accentColor)
                    Text(toast)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(prefs.chromeGlass(for: colorScheme), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.28), lineWidth: 0.75))
                .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
                .padding(.bottom, 86)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Floating Liquid Glass Bottom Command Dock (Search + Zero-Nag PasteButton + Quick Add)
            floatingBottomDock
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .sheet(isPresented: $showSettings) {
            IOSSettingsSheet()
                .preferredColorScheme(prefs.glassTheme.preferredColorScheme)
                .tint(prefs.accentColor)
        }
        .sheet(item: $store.selectedClipForDetail) { item in
            ClipDetailSheet(item: item)
                .preferredColorScheme(prefs.glassTheme.preferredColorScheme)
                .tint(prefs.accentColor)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    await MainActor.run {
                        _ = store.ingestImageData(data, title: "Photo", sourceApp: "Photos")
                        selectedPhotoItem = nil
                    }
                }
            }
        }
        .onDrop(of: [.image, .url, .plainText], isTargeted: nil) { providers in
            handleProviders(providers, sourceApp: "Drop")
            return true
        }
    }

    // MARK: - Top Optical Header Bar

    private var topChromeBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                // Brand Capsule
                HStack(spacing: 8) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(prefs.accentColor)
                    Text("Tuck Me")
                        .font(.system(size: 17, weight: .bold))
                        .tracking(-0.35)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect(prefs.chromeGlass(for: colorScheme), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.75))

                Spacer(minLength: 4)

                // Live iCloud Sync Capsule
                Button {
                    IOSHaptics.light()
                    Task {
                        await cloudSync.fetchChangesNow()
                        store.showToast(cloudSync.status.label)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: cloudSync.status.symbol)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(cloudSync.status.isHealthy ? prefs.accentColor : Color.orange)
                            .symbolEffect(.pulse, isActive: cloudSync.status == .syncing)
                        Text(cloudSync.status.label)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }
                .buttonStyle(.plain)
                .glassEffect(prefs.chromeGlass(for: colorScheme), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.20), lineWidth: 0.75))

                // Settings Glass Orb
                Button {
                    IOSHaptics.light()
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                }
                .buttonStyle(.plain)
                .glassEffect(prefs.chromeGlass(for: colorScheme), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 0.75))
                .accessibilityLabel("Settings and Glass Appearance")
            }
        }
    }

    // MARK: - Horizontal Liquid Filter Lenses

    private var lensFilterRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(store.availableLenses) { lens in
                        let selected = store.activeLens == lens
                        Button {
                            IOSHaptics.selection()
                            withAnimation(reduceMotion ? .none : .spring(response: 0.30, dampingFraction: 0.88)) {
                                store.activeLens = lens
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: lens.symbol)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(lens.rawValue)
                                    .font(.system(size: 13, weight: selected ? .bold : .medium))
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7.5)
                            .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.78))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(
                            selected
                                ? .regular.tint(prefs.accentColor.opacity(0.76)).interactive()
                                : prefs.chromeGlass(for: colorScheme),
                            in: Capsule()
                        )
                        .glassEffectID(selected ? "activeIOSLens" : "lens-\(lens.rawValue)", in: lensNS)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Floating Liquid Glass Bottom Dock

    private var floatingBottomDock: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if isSearchExpanded || !store.searchText.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.secondary)
                        TextField("Search clips, links & OCR…", text: $store.searchText)
                            .font(.system(size: 15))
                            .focused($searchFocused)
                            .submitLabel(.search)
                        Button {
                            IOSHaptics.light()
                            store.searchText = ""
                            searchFocused = false
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                isSearchExpanded = false
                            }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .glassEffect(prefs.chromeGlass(for: colorScheme), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                } else {
                    // Search Orb
                    Button {
                        IOSHaptics.light()
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.88)) {
                            isSearchExpanded = true
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            searchFocused = true
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(prefs.chromeGlass(for: colorScheme), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                    .accessibilityLabel("Search Clips")

                    // Apple Native Zero-Nag PasteButton (Tucks Clipboard to iPhone + All Macs in 1 Tap!)
                    HStack {
                        Spacer(minLength: 0)
                        PasteButton(supportedContentTypes: [.image, .url, .plainText]) { providers in
                            IOSHaptics.medium()
                            handleProviders(providers, sourceApp: "Clipboard")
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        .tint(prefs.accentColor)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 48)
                    .glassEffect(prefs.chromeGlass(for: colorScheme), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.26), lineWidth: 0.8))

                    // Quick Note / Photo Menu Orb
                    Menu {
                        Button {
                            IOSHaptics.light()
                            let note = store.createQuickNote()
                            store.selectedClipForDetail = note
                        } label: {
                            Label("New Quick Note", systemImage: "square.and.pencil")
                        }

                        Button {
                            IOSHaptics.light()
                            showPhotoPicker = true
                        } label: {
                            Label("Tuck Photo or Screenshot", systemImage: "photo.on.rectangle.angled")
                        }

                        Divider()

                        Button {
                            IOSHaptics.light()
                            Task {
                                await cloudSync.fetchChangesNow()
                                store.showToast(cloudSync.status.label)
                            }
                        } label: {
                            Label("Sync iCloud Now", systemImage: "arrow.triangle.2.circlepath.icloud")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 48, height: 48)
                    }
                    .glassEffect(prefs.chromeGlass(for: colorScheme), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.24), lineWidth: 0.8))
                    .accessibilityLabel("Add Note or Photo")
                }
            }
            .shadow(color: .black.opacity(0.22), radius: 18, y: 8)
        }
    }

    // MARK: - Helpers

    private func sectionHeading(title: String, symbol: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(prefs.accentColor)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(count)")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary.opacity(0.75))
        }
        .padding(.horizontal, 4)
    }

    private var emptyShelfCard: some View {
        VStack(spacing: 14) {
            Image(systemName: store.searchText.isEmpty ? "icloud.and.arrow.down" : "magnifyingglass")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(prefs.accentColor)
                .frame(width: 60, height: 60)
                .background(Circle().fill(prefs.accentColor.opacity(0.14)))

            Text(store.searchText.isEmpty ? "Your Spatial Desk is Ready" : "No Matching Clips")
                .font(.system(size: 18, weight: .bold))
                .tracking(-0.2)

            Text(
                store.searchText.isEmpty
                    ? "Copy anything on your Mac and it lands here over private iCloud. Tap Paste below — or use Share → Tuck to Tuck Me from any app."
                    : "Try searching by snippet, domain, device name, or text inside a screenshot."
            )
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.20), lineWidth: 0.8)
        )
        .padding(.top, 20)
    }

    private func handleProviders(_ providers: [NSItemProvider], sourceApp: String) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in
                        _ = store.ingestImageData(data, title: "Clipboard Image", sourceApp: sourceApp)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        _ = store.ingestText(url.absoluteString, sourceApp: sourceApp)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                _ = provider.loadObject(ofClass: String.self) { str, _ in
                    guard let str else { return }
                    Task { @MainActor in
                        _ = store.ingestText(str, sourceApp: sourceApp)
                    }
                }
            }
        }
    }
}

// MARK: - Detached iOS 27 Liquid Glass Clip Card

private struct IOSSpatialClipCard: View {
    let item: ClipItem

    @ObservedObject var store = IOSClipStore.shared
    @ObservedObject var prefs = IOSPrefs.shared
    @ObservedObject var thumbCache = IOSThumbnailCache.shared
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool {
        (prefs.glassTheme == .obsidian) || (prefs.glassTheme == .adaptive && colorScheme == .dark)
    }

    private var cardGlass: Glass {
        if item.isSecret {
            return .regular.tint(Color.orange.opacity(0.26)).interactive()
        }
        if item.kind == .color, let hex = item.colorHex {
            return prefs.cardGlass(for: colorScheme, accentOverride: Color(hex: hex))
        }
        if item.kind == .code {
            return .regular.tint(Color(red: 0.05, green: 0.08, blue: 0.14).opacity(isDark ? 0.82 : 0.72)).interactive()
        }
        return prefs.cardGlass(for: colorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader
            cardContent
            cardFooterPills
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(cardGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(opticalRim)
        .shadow(color: .black.opacity(isDark ? 0.30 : 0.10), radius: 14, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            store.copyToClipboard(item)
        }
        .contextMenu {
            Button {
                store.copyToClipboard(item)
            } label: {
                Label("Copy to Clipboard", systemImage: "doc.on.doc")
            }

            Button {
                store.selectedClipForDetail = item
            } label: {
                Label("Inspect & Edit", systemImage: "eye")
            }

            if item.kind == .link, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                Button {
                    store.copyToClipboard(item, overrideText: clean, label: "Clean URL Copied")
                } label: {
                    Label("Copy Clean URL", systemImage: "sparkles")
                }
            }

            if item.kind == .image, let ocr = item.ocrText, !ocr.isEmpty {
                Button {
                    store.copyToClipboard(item, overrideText: ocr, label: "OCR Text Copied")
                } label: {
                    Label("Copy OCR Text", systemImage: "text.viewfinder")
                }
            }

            if !item.isSecret {
                Button {
                    store.togglePin(id: item.id)
                } label: {
                    Label(item.isPinned ? "Unpin" : "Pin to Top", systemImage: item.isPinned ? "pin.slash" : "pin")
                }
            }

            Divider()

            Button(role: .destructive) {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                    store.delete(id: item.id)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var cardHeader: some View {
        HStack(spacing: 7) {
            Image(systemName: item.isSecret ? "lock.shield.fill" : item.kind.symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(item.isSecret ? Color.orange : prefs.accentColor)

            Text(item.isSecret ? "Secret Shield" : (item.sourceAppName ?? item.kind.label))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(item.kind == .code ? Color.white.opacity(0.75) : .secondary)
                .lineLimit(1)

            if let sym = item.originSymbol, let dev = item.originDeviceName, !dev.isEmpty {
                HStack(spacing: 3.5) {
                    Image(systemName: sym)
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(dev)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(prefs.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(prefs.accentColor.opacity(0.15)))
            }

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(prefs.accentColor)
            }

            Text(item.relativeTime)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(item.kind == .code ? Color.white.opacity(0.55) : .secondary)

            Button {
                IOSHaptics.light()
                store.selectedClipForDetail = item
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(item.kind == .code ? Color.white.opacity(0.65) : .secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Inspect Clip")
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        switch item.kind {
        case .image:
            imagePreview
        case .color:
            colorPreview
        case .code:
            Text(item.displayPreviewText)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.94))
                .lineLimit(4)
                .multilineTextAlignment(.leading)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(0.32))
                )
        case .link:
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(item.text ?? "")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        default:
            Text(item.displayPreviewText)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(item.isSecret ? Color.orange : .primary)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var imagePreview: some View {
        let _ = thumbCache.revision
        if let url = item.imageURL, let img = thumbCache.thumbnail(for: url) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity)
                .frame(height: 172)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
                )
        } else {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(maxWidth: .infinity)
                .frame(height: 140)
                .overlay(ProgressView())
        }
    }

    private var colorPreview: some View {
        let hex = item.colorHex ?? "#38BDF8"
        return HStack(spacing: 14) {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 44, height: 44)
                .overlay(Circle().stroke(Color.white.opacity(0.65), lineWidth: 1.5))
                .shadow(color: Color(hex: hex).opacity(0.50), radius: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(hex)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(.primary)
                if let rgb = SmartTransforms.rgbString(from: hex) {
                    Text(rgb)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var cardFooterPills: some View {
        let hasCleanURL = item.kind == .link && item.text.flatMap(SmartTransforms.cleanURL) != nil
        let hasOCR = item.kind == .image && !(item.ocrText ?? "").isEmpty
        let hasPrettyJSON = item.kind == .code && item.text.flatMap(SmartTransforms.prettyJSON) != nil
        let isColor = item.kind == .color && item.colorHex != nil

        if hasCleanURL || hasOCR || hasPrettyJSON || isColor || item.isSecret {
            HStack(spacing: 8) {
                if item.isSecret {
                    Label("Auto-shreds in \(item.secretSecondsRemaining ?? 60)s · Local only", systemImage: "lock.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                }
                if hasCleanURL, let raw = item.text, let clean = SmartTransforms.cleanURL(raw) {
                    actionChip(title: "Clean URL", symbol: "sparkles") {
                        store.copyToClipboard(item, overrideText: clean, label: "Clean URL Copied")
                    }
                    if let url = URL(string: clean) {
                        Link(destination: url) {
                            HStack(spacing: 4) {
                                Image(systemName: "safari")
                                Text("Open")
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.10)))
                        }
                    }
                }
                if hasOCR, let ocr = item.ocrText {
                    actionChip(title: "Copy OCR (\(item.ocrWordCount)w)", symbol: "text.viewfinder") {
                        store.copyToClipboard(item, overrideText: ocr, label: "OCR Text Copied")
                    }
                }
                if hasPrettyJSON, let raw = item.text, let pretty = SmartTransforms.prettyJSON(raw) {
                    actionChip(title: "Pretty JSON", symbol: "curlybraces") {
                        store.copyToClipboard(item, overrideText: pretty, label: "Pretty JSON Copied")
                    }
                }
                if isColor, let hex = item.colorHex {
                    if let rgb = SmartTransforms.rgbString(from: hex) {
                        actionChip(title: "RGB", symbol: "eyedropper") {
                            store.copyToClipboard(item, overrideText: rgb, label: "RGB Copied")
                        }
                    }
                    if let hsl = SmartTransforms.hslString(from: hex) {
                        actionChip(title: "HSL", symbol: "paintpalette") {
                            store.copyToClipboard(item, overrideText: hsl, label: "HSL Copied")
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func actionChip(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(item.kind == .code ? Color.white : .primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill((item.kind == .code ? Color.white : Color.primary).opacity(0.12)))
        }
        .buttonStyle(.plain)
    }

    private var opticalRim: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(
                LinearGradient(
                    colors: [
                        (item.isPinned ? prefs.accentColor : Color.white).opacity(isDark ? 0.34 : 0.65),
                        prefs.accentColor.opacity(isDark ? 0.18 : 0.16),
                        Color.white.opacity(0.06)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: item.isPinned ? 1.2 : 0.85
            )
    }
}
