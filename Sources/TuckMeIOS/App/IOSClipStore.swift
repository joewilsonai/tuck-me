import Foundation
import SwiftUI
import UIKit
import Vision
import ImageIO
import WidgetKit
import TuckMeCore

// MARK: - On-Device iOS Apple Vision OCR

enum IOSVisionOCR {
    static func recognizeText(from imageURL: URL) async -> String? {
        guard let src = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        return await recognizeText(from: cg)
    }

    static func recognizeText(from cgImage: CGImage) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([req])
                    let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Memory-Bounded iOS Thumbnail Cache

@MainActor
final class IOSThumbnailCache: ObservableObject {
    static let shared = IOSThumbnailCache()

    private let cache = NSCache<NSString, UIImage>()
    private var inFlight: Set<String> = []
    @Published var revision: Int = 0

    private init() {
        cache.countLimit = 64
        cache.totalCostLimit = 28 * 1024 * 1024
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cache.removeAllObjects()
                self?.revision &+= 1
            }
        }
    }

    func thumbnail(for url: URL) -> UIImage? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let pathKey = url.path
        if !inFlight.contains(pathKey) {
            inFlight.insert(pathKey)
            Task.detached(priority: .userInitiated) {
                let decoded = Self.decodeThumbnail(url: url, maxPixel: 900)
                await MainActor.run {
                    self.inFlight.remove(pathKey)
                    if let (img, cost) = decoded {
                        self.cache.setObject(img, forKey: key, cost: cost)
                        self.revision &+= 1
                    }
                }
            }
        }
        return nil
    }

    func invalidate(url: URL) {
        cache.removeObject(forKey: url.path as NSString)
        revision &+= 1
    }

    nonisolated private static func decodeThumbnail(url: URL, maxPixel: Int) -> (UIImage, Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let cost = cg.width * cg.height * 4
        return (UIImage(cgImage: cg), cost)
    }
}

// MARK: - iOS Main Clip Store (App Group SQLite + Live CloudKit Sync + Darwin Bridge)

@MainActor
final class IOSClipStore: ObservableObject {
    static let shared = IOSClipStore()

    @Published var items: [ClipItem] = []
    @Published var searchText: String = ""
    @Published var activeLens: FilterLens = .all
    @Published var toastMessage: String?
    @Published var selectedClipForDetail: ClipItem?

    let db = ClipDatabase()
    private var toastWork: DispatchWorkItem?
    private var secretTimer: Timer?

    private init() {
        DeviceIdentity.cacheCurrentIOSDeviceInfo()
        items = db.loadAll()
        purgeExpiredSecrets()
        syncSecretTimerState()

        CloudSyncEngine.shared.onRemoteUpsert = { [weak self] remote in
            self?.applyRemoteUpsert(remote)
        }
        CloudSyncEngine.shared.onRemoteDelete = { [weak self] id in
            self?.applyRemoteDelete(id: id)
        }
        CloudSyncEngine.shared.configure(database: db)

        // Listen for instant updates from our Share Sheet Extension via Darwin notification!
        let observerPtr = Unmanaged.passUnretained(self).toOpaque()
        TuckDarwinNotifier.observeClipsChanged(observer: observerPtr) { _, _, _, _, _ in
            Task { @MainActor in
                IOSClipStore.shared.reloadFromSharedStore()
            }
        }
    }

    var availableLenses: [FilterLens] {
        [.all, .text, .images, .links, .code]
    }

    var pinnedItems: [ClipItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { $0.isPinned && activeLens.matches($0) && $0.matchesSearch(q) }
    }

    var recentItems: [ClipItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { !$0.isPinned && activeLens.matches($0) && $0.matchesSearch(q) }
    }

    func reloadFromSharedStore() {
        let fresh = db.loadAll()
        items = fresh
        purgeExpiredSecrets()
        syncSecretTimerState()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func applyRemoteUpsert(_ remote: ClipItem) {
        if let idx = items.firstIndex(where: { $0.id == remote.id }) {
            if items[idx].updatedAt > remote.updatedAt { return }
            items[idx] = remote
        } else if !remote.contentHash.isEmpty,
                  let dupIdx = items.firstIndex(where: { $0.contentHash == remote.contentHash && abs($0.updatedAt.timeIntervalSince(remote.updatedAt)) < 30 }) {
            if items[dupIdx].updatedAt >= remote.updatedAt { return }
            items[dupIdx] = remote
        } else {
            items.insert(remote, at: 0)
        }
        if let url = remote.imageURL {
            IOSThumbnailCache.shared.invalidate(url: url)
        }
        resort()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func applyRemoteDelete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if selectedClipForDetail?.id == id { selectedClipForDetail = nil }
        if let fn = removed.imageFilename {
            let url = TuckPaths.mediaDir.appendingPathComponent(fn)
            try? FileManager.default.removeItem(at: url)
            IOSThumbnailCache.shared.invalidate(url: url)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Ingest (Zero-Nag PasteButton, PhotosPicker, Drag & Drop, Quick Notes)

    @discardableResult
    func ingestText(_ rawText: String, sourceApp: String = "iPhone", forceNote: Bool = false) -> ClipItem? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let now = Date()
        let isSecret = !forceNote && SecretDetector.looksLikeSecret(rawText)
        let (kind, hex, title): (ClipKind, String?, String)
        if forceNote {
            let first = trimmed.split(separator: "\n").first.map(String.init) ?? "Quick Note"
            (kind, hex, title) = (.note, nil, String(first.prefix(48)))
        } else if isSecret {
            (kind, hex, title) = (.text, nil, "Protected Secret")
        } else {
            (kind, hex, title) = SmartClassifier.classify(text: rawText)
        }
        let hash = forceNote ? "note-\(UUID().uuidString)" : SmartTransforms.sha256(Data(rawText.utf8))
        let item = ClipItem(
            id: UUID(), kind: kind, createdAt: now, updatedAt: now,
            contentHash: hash, title: title, text: rawText,
            rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
            sourceAppName: sourceApp, sourceBundleID: Bundle.main.bundleIdentifier,
            colorHex: hex, isPinned: false, isSecret: isSecret,
            secretExpiresAt: isSecret ? now.addingTimeInterval(60) : nil,
            byteSize: Int64(rawText.utf8.count),
            originDeviceName: DeviceIdentity.liveName,
            originPlatform: DeviceIdentity.livePlatform
        )
        return commitLocalItem(item, toast: isSecret ? "Secret tucked (local only · 60s)" : "Tucked & syncing to Mac")
    }

    @discardableResult
    func ingestImageData(_ rawData: Data, title: String = "Photo", sourceApp: String = "iPhone") -> ClipItem? {
        guard let uiImage = UIImage(data: rawData) else { return nil }
        let finalData = uiImage.pngData() ?? rawData
        let now = Date()
        let id = UUID()
        let filename = "\(id.uuidString).png"
        let dst = TuckPaths.mediaDir.appendingPathComponent(filename)
        try? finalData.write(to: dst, options: .atomic)

        let item = ClipItem(
            id: id, kind: .image, createdAt: now, updatedAt: now,
            contentHash: SmartTransforms.sha256(finalData),
            title: title, text: nil, rtfData: nil, ocrText: nil,
            imageFilename: filename, filePaths: [],
            sourceAppName: sourceApp, sourceBundleID: Bundle.main.bundleIdentifier,
            colorHex: nil, isPinned: false, isSecret: false, secretExpiresAt: nil,
            byteSize: Int64(finalData.count),
            originDeviceName: DeviceIdentity.liveName,
            originPlatform: DeviceIdentity.livePlatform
        )
        let stored = commitLocalItem(item, toast: "Image tucked & syncing")

        let storedID = stored.id
        if let url = stored.imageURL {
            Task.detached(priority: .utility) {
                if let ocr = await IOSVisionOCR.recognizeText(from: url) {
                    await MainActor.run {
                        IOSClipStore.shared.updateOCR(id: storedID, ocrText: ocr)
                    }
                }
            }
        }
        return stored
    }

    func createQuickNote(initialText: String = "") -> ClipItem {
        let now = Date()
        let item = ClipItem(
            id: UUID(), kind: .note, createdAt: now, updatedAt: now,
            contentHash: "note-\(UUID().uuidString)",
            title: initialText.isEmpty ? "Quick Note" : String(initialText.prefix(48)),
            text: initialText, rtfData: nil, ocrText: nil, imageFilename: nil,
            filePaths: [], sourceAppName: "Tuck Me", sourceBundleID: Bundle.main.bundleIdentifier,
            colorHex: nil, isPinned: false, isSecret: false, secretExpiresAt: nil,
            byteSize: Int64(initialText.utf8.count),
            originDeviceName: DeviceIdentity.liveName,
            originPlatform: DeviceIdentity.livePlatform
        )
        return commitLocalItem(item, toast: nil)
    }

    private func commitLocalItem(_ newItem: ClipItem, toast: String?) -> ClipItem {
        let now = Date()
        var itemToStore = newItem
        if let idx = items.firstIndex(where: { $0.contentHash == newItem.contentHash && !$0.contentHash.isEmpty }) {
            var existing = items.remove(at: idx)
            existing.updatedAt = now
            existing.originDeviceName = newItem.originDeviceName
            existing.originPlatform = newItem.originPlatform
            if existing.isSecret { existing.secretExpiresAt = now.addingTimeInterval(60) }
            itemToStore = existing
        }

        items.insert(itemToStore, at: 0)
        resort()
        db.upsertAndWait(itemToStore)
        CloudSyncEngine.shared.enqueueSave(itemToStore)
        syncSecretTimerState()
        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()
        if let toast { showToast(toast) }
        return itemToStore
    }

    // MARK: - Actions (Copy, Edit, Pin, Delete)

    func copyToClipboard(_ item: ClipItem, overrideText: String? = nil, label: String? = nil) {
        if let overrideText {
            UIPasteboard.general.string = overrideText
            IOSHaptics.success()
            showToast(label ?? "Copied to Clipboard")
            return
        }
        if item.kind == .image, let url = item.imageURL, let img = UIImage(contentsOfFile: url.path) {
            UIPasteboard.general.image = img
            IOSHaptics.success()
            showToast("Image Copied")
            return
        }
        if let text = item.text ?? item.colorHex ?? item.ocrText {
            UIPasteboard.general.string = text
            IOSHaptics.success()
            showToast(label ?? "Copied to Clipboard")
        }
    }

    func updateText(id: UUID, newText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.text = newText
        item.updatedAt = Date()
        item.byteSize = Int64(newText.utf8.count)
        item.originDeviceName = DeviceIdentity.liveName
        item.originPlatform = DeviceIdentity.livePlatform
        if item.kind != .note {
            let (k, hex, title) = SmartClassifier.classify(text: newText)
            item.kind = k
            item.colorHex = hex
            item.title = title
            item.contentHash = SmartTransforms.sha256(Data(newText.utf8))
        } else {
            let first = newText.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").first.map(String.init) ?? "Quick Note"
            item.title = String(first.prefix(48))
        }
        items[idx] = item
        if selectedClipForDetail?.id == id { selectedClipForDetail = item }
        db.upsertAndWait(item)
        CloudSyncEngine.shared.enqueueSave(item)
        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func updateOCR(id: UUID, ocrText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.ocrText = ocrText
        items[idx] = item
        if selectedClipForDetail?.id == id { selectedClipForDetail = item }
        db.upsertAndWait(item)
        CloudSyncEngine.shared.enqueueSave(item)
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        if item.isSecret {
            showToast("Secrets stay local & auto-shred in 60s")
            return
        }
        item.isPinned.toggle()
        item.updatedAt = Date()
        items[idx] = item
        if selectedClipForDetail?.id == id { selectedClipForDetail = item }
        resort()
        db.upsertAndWait(item)
        CloudSyncEngine.shared.enqueueSave(item)
        IOSHaptics.light()
        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()
        showToast(item.isPinned ? "Pinned across devices" : "Unpinned")
    }

    func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        if selectedClipForDetail?.id == id { selectedClipForDetail = nil }
        if let fn = removed.imageFilename {
            let url = TuckPaths.mediaDir.appendingPathComponent(fn)
            try? FileManager.default.removeItem(at: url)
            IOSThumbnailCache.shared.invalidate(url: url)
        }
        db.deleteAndWait(id: id)
        CloudSyncEngine.shared.enqueueDelete(id: id)
        IOSHaptics.medium()
        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func clearUnpinned() {
        let toDelete = items.filter { !$0.isPinned }
        let ids = toDelete.map(\.id)
        for item in toDelete {
            if let fn = item.imageFilename {
                let url = TuckPaths.mediaDir.appendingPathComponent(fn)
                try? FileManager.default.removeItem(at: url)
                IOSThumbnailCache.shared.invalidate(url: url)
            }
        }
        db.deleteBatch(ids: ids)
        CloudSyncEngine.shared.enqueueDelete(ids: ids)
        items.removeAll { !$0.isPinned }
        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()
        showToast("Cleared unpinned history")
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "tuckme" else { return }
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "clip":
            let idStr = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if let uuid = UUID(uuidString: idStr), let clip = items.first(where: { $0.id == uuid }) {
                copyToClipboard(clip)
                selectedClipForDetail = clip
            }
        case "new-note":
            let note = createQuickNote()
            selectedClipForDetail = note
        case "sync":
            Task { await CloudSyncEngine.shared.fetchChangesNow() }
        default:
            break
        }
    }

    func showToast(_ message: String) {
        toastWork?.cancel()
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            toastMessage = message
        }
        let work = DispatchWorkItem { [weak self] in
            withAnimation(.easeOut(duration: 0.22)) {
                self?.toastMessage = nil
            }
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    private func resort() {
        items.sort { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.updatedAt > b.updatedAt
        }
    }

    private func syncSecretTimerState() {
        let hasSecrets = items.contains(where: { $0.isSecret })
        if hasSecrets && secretTimer == nil {
            secretTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.purgeExpiredSecrets()
                    self?.objectWillChange.send()
                }
            }
        } else if !hasSecrets, let t = secretTimer {
            t.invalidate()
            secretTimer = nil
        }
    }

    private func purgeExpiredSecrets() {
        let now = Date()
        let expired = items.filter { $0.isSecret && ($0.secretExpiresAt ?? .distantPast) <= now }
        guard !expired.isEmpty else { return }
        let expiredIDs = expired.map(\.id)
        items.removeAll { expiredIDs.contains($0.id) }
        db.deleteBatch(ids: expiredIDs)
        syncSecretTimerState()
    }

    #if DEBUG
    func seedVisualQADemoIfRequested() {
        guard CommandLine.arguments.contains("--demo-seed") else { return }
        if CommandLine.arguments.contains("--theme-airy") {
            IOSPrefs.shared.glassTheme = .airy
        } else if CommandLine.arguments.contains("--theme-obsidian") {
            IOSPrefs.shared.glassTheme = .obsidian
        }
        guard items.isEmpty else { return }

        let now = Date()
        let demoImageFile = "demo-capture.png"
        let imgURL = TuckPaths.mediaDir.appendingPathComponent(demoImageFile)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 520))
        let demoPNG = renderer.pngData { ctx in
            let cg = ctx.cgContext
            let colors = [UIColor(hexString: "#0B1224")!.cgColor, UIColor(hexString: "#15294A")!.cgColor]
            let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 900, y: 520), options: [])

            let accent = UIColor(hexString: "#38BDF8")!
            accent.withAlphaComponent(0.22).setFill()
            UIBezierPath(roundedRect: CGRect(x: 56, y: 56, width: 788, height: 408), cornerRadius: 34).fill()
            accent.withAlphaComponent(0.55).setStroke()
            let border = UIBezierPath(roundedRect: CGRect(x: 56, y: 56, width: 788, height: 408), cornerRadius: 34)
            border.lineWidth = 3
            border.stroke()

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 44, weight: .bold),
                .foregroundColor: UIColor.white
            ]
            NSString(string: "Tuck Me 2.2 · Live CloudKit Sync").draw(at: CGPoint(x: 96, y: 112), withAttributes: titleAttrs)

            let subAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 26, weight: .medium),
                .foregroundColor: UIColor(hexString: "#BAE6FD")!
            ]
            NSString(string: "MacBook Pro  ↔  M4 Pro  ↔  iPhone\nPrivate iCloud · OCR · Zero-Nag Paste").draw(at: CGPoint(x: 96, y: 196), withAttributes: subAttrs)
        }
        try? demoPNG.write(to: imgURL, options: .atomic)

        let fixtures: [ClipItem] = [
            ClipItem(
                id: UUID(), kind: .code, createdAt: now.addingTimeInterval(-90), updatedAt: now.addingTimeInterval(-90),
                contentHash: "demo-code-1", title: "xcodebuild archive — Tuck Me 2.2",
                text: "xcodebuild -scheme TuckMe_iOS -destination generic/platform=iOS archive",
                rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Terminal", sourceBundleID: "com.apple.Terminal", colorHex: nil,
                isPinned: true, isSecret: false, secretExpiresAt: nil, byteSize: 70,
                originDeviceName: "MacBook Pro 16", originPlatform: "mac"
            ),
            ClipItem(
                id: UUID(), kind: .link, createdAt: now.addingTimeInterval(-180), updatedAt: now.addingTimeInterval(-180),
                contentHash: "demo-link-1", title: "tuckme.joewilson.ai",
                text: "https://tuckme.joewilson.ai/?utm_source=linkedin&fbclid=demo123",
                rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Safari", sourceBundleID: "com.apple.Safari", colorHex: nil,
                isPinned: true, isSecret: false, secretExpiresAt: nil, byteSize: 64,
                originDeviceName: "M4 MacBook Pro", originPlatform: "mac"
            ),
            ClipItem(
                id: UUID(), kind: .image, createdAt: now.addingTimeInterval(-40), updatedAt: now.addingTimeInterval(-40),
                contentHash: "demo-img-1", title: "Mac Capture · 900×520",
                text: nil, rtfData: nil, ocrText: "Tuck Me 2.2 · Live CloudKit Sync — MacBook Pro ↔ M4 Pro ↔ iPhone",
                imageFilename: demoImageFile, filePaths: [],
                sourceAppName: "Tuck Me", sourceBundleID: "com.joewilson.tuckme", colorHex: nil,
                isPinned: false, isSecret: false, secretExpiresAt: nil, byteSize: Int64(demoPNG.count),
                originDeviceName: "MacBook Pro 16", originPlatform: "mac"
            ),
            ClipItem(
                id: UUID(), kind: .color, createdAt: now.addingTimeInterval(-260), updatedAt: now.addingTimeInterval(-260),
                contentHash: "demo-col-1", title: "#38BDF8",
                text: "#38BDF8", rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Figma", sourceBundleID: nil, colorHex: "#38BDF8",
                isPinned: false, isSecret: false, secretExpiresAt: nil, byteSize: 7,
                originDeviceName: "MacBook Pro 16", originPlatform: "mac"
            ),
            ClipItem(
                id: UUID(), kind: .text, createdAt: now.addingTimeInterval(-420), updatedAt: now.addingTimeInterval(-420),
                contentHash: "demo-txt-1", title: "West County Genius Bar pickup note",
                text: "Pick up the M4 Pro from West County Apple Store before 5pm — confirmation #R649201.",
                rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Notes", sourceBundleID: "com.apple.mobilenotes", colorHex: nil,
                isPinned: false, isSecret: false, secretExpiresAt: nil, byteSize: 88,
                originDeviceName: "PyPhone", originPlatform: "iphone"
            )
        ]

        items = fixtures
        db.upsertBatch(fixtures)
    }
    #endif
}
