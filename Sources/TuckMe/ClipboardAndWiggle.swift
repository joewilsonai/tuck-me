import Foundation
import AppKit
import Vision
import ApplicationServices
import UniformTypeIdentifiers

// MARK: - On-Device Apple Vision OCR (Free, Local, Private)

enum VisionOCR {
    static func recognizeText(from imageURL: URL) async -> String? {
        guard let nsImage = NSImage(contentsOf: imageURL),
              let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return await recognizeText(from: cgImage)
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

// MARK: - Clipboard Watcher + Ingest

@MainActor
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()

    private var timer: Timer?
    private var lastChangeCount: Int = NSPasteboard.general.changeCount
    private var ignoredChangeCounts: Set<Int> = []
    private(set) var lastActiveExternalApp: NSRunningApplication?
    private var workspaceObserver: Any?

    func start() {
        lastChangeCount = NSPasteboard.general.changeCount
        trackFrontmostApp()
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.trackFrontmostApp() }
        }

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.22, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func markSelfChangeCount(_ count: Int) {
        ignoredChangeCounts.insert(count)
        lastChangeCount = count
    }

    private func trackFrontmostApp() {
        if let app = NSWorkspace.shared.frontmostApplication,
           app.bundleIdentifier != Bundle.main.bundleIdentifier {
            lastActiveExternalApp = app
        }
    }

    private func poll() {
        guard !TuckPrefs.shared.isPaused else {
            lastChangeCount = NSPasteboard.general.changeCount
            return
        }
        let pb = NSPasteboard.general
        let cc = pb.changeCount
        guard cc != lastChangeCount else { return }
        lastChangeCount = cc

        if ignoredChangeCounts.remove(cc) != nil { return }
        ingestPasteboard(pb, triggerPeek: TuckPrefs.shared.autoPeekOnCopy)
    }

    @discardableResult
    func ingestPasteboard(_ pb: NSPasteboard, triggerPeek: Bool) -> ClipItem? {
        let frontApp = NSWorkspace.shared.frontmostApplication
        let appName = frontApp?.bundleIdentifier == Bundle.main.bundleIdentifier
            ? lastActiveExternalApp?.localizedName
            : frontApp?.localizedName
        let bundleID = frontApp?.bundleIdentifier == Bundle.main.bundleIdentifier
            ? lastActiveExternalApp?.bundleIdentifier
            : frontApp?.bundleIdentifier

        let concealed = SecretDetector.isConcealed(pasteboard: pb, sourceBundleID: bundleID)
        let now = Date()

        // 1. File URLs (Finder copy, drag, etc.)
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let paths = urls.map { $0.standardizedFileURL.path }
            // Single image file copied from Finder -> also treat nicely as file (with thumbnail if image)
            let hash = SmartTransforms.sha256(Data(paths.joined(separator: "\n").utf8))
            let title = paths.count == 1
                ? URL(fileURLWithPath: paths[0]).lastPathComponent
                : "\(paths.count) files (\(URL(fileURLWithPath: paths[0]).lastPathComponent)...)"
            let item = ClipItem(
                id: UUID(), kind: .file, createdAt: now, updatedAt: now,
                contentHash: hash, title: title, text: nil, rtfData: nil,
                ocrText: nil, imageFilename: nil, filePaths: paths,
                sourceAppName: appName, sourceBundleID: bundleID, colorHex: nil,
                isPinned: false, isSecret: false, secretExpiresAt: nil,
                byteSize: Int64(paths.joined().utf8.count)
            )
            let (stored, _) = ClipStore.shared.ingest(item, triggerPeek: triggerPeek)
            return stored
        }

        // 2. Image data (PNG / TIFF screenshot or copied image)
        if let pngData = extractPNG(from: pb) {
            return ingestImageData(pngData, title: "Image", sourceApp: appName, bundleID: bundleID, triggerPeek: triggerPeek)
        }

        // 3. Text / Rich Text / URL / Color / Code
        if let rawText = pb.string(forType: .string) {
            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let rtfData = pb.data(forType: .rtf)
            let isSecret = concealed || SecretDetector.looksLikeSecret(rawText)
            let (kind, colorHex, title) = isSecret
                ? (ClipKind.text, nil, "Protected Secret")
                : SmartClassifier.classify(text: rawText)
            let hash = SmartTransforms.sha256(Data(rawText.utf8))
            let item = ClipItem(
                id: UUID(), kind: kind, createdAt: now, updatedAt: now,
                contentHash: hash, title: title, text: rawText,
                rtfData: isSecret ? nil : rtfData, ocrText: nil,
                imageFilename: nil, filePaths: [],
                sourceAppName: appName, sourceBundleID: bundleID,
                colorHex: colorHex, isPinned: false,
                isSecret: isSecret,
                secretExpiresAt: isSecret ? now.addingTimeInterval(60) : nil,
                byteSize: Int64(rawText.utf8.count + (rtfData?.count ?? 0))
            )
            let (stored, _) = ClipStore.shared.ingest(item, triggerPeek: triggerPeek)
            return stored
        }
        return nil
    }

    @discardableResult
    func ingestImageData(_ pngData: Data, title: String = "Screenshot", sourceApp: String? = "Tuck Me", bundleID: String? = Bundle.main.bundleIdentifier, copyToPasteboard: Bool = false, triggerPeek: Bool = true) -> ClipItem {
        let now = Date()
        let hash = SmartTransforms.sha256(pngData)
        let id = UUID()
        let filename = "\(id.uuidString).png"
        let dst = TuckPaths.mediaDir.appendingPathComponent(filename)
        try? pngData.write(to: dst, options: .atomic)

        if copyToPasteboard {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(pngData, forType: .png)
            markSelfChangeCount(pb.changeCount)
        }

        let item = ClipItem(
            id: id, kind: .image, createdAt: now, updatedAt: now,
            contentHash: hash, title: title, text: nil, rtfData: nil,
            ocrText: nil, imageFilename: filename, filePaths: [],
            sourceAppName: sourceApp, sourceBundleID: bundleID,
            colorHex: nil, isPinned: false, isSecret: false,
            secretExpiresAt: nil, byteSize: Int64(pngData.count)
        )
        let (stored, _) = ClipStore.shared.ingest(item, triggerPeek: triggerPeek)

        // Run local Apple Vision OCR automatically in background!
        let storedID = stored.id
        if let url = stored.imageURL {
            Task.detached(priority: .utility) {
                if let ocr = await VisionOCR.recognizeText(from: url) {
                    await MainActor.run {
                        ClipStore.shared.updateOCR(id: storedID, ocrText: ocr)
                    }
                }
            }
        }
        return stored
    }

    @discardableResult
    func ingestDroppedProviders(_ providers: [NSItemProvider], triggerPeek: Bool = true) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        let path = url.standardizedFileURL.path
                        let now = Date()
                        // If dropped file is an image, check whether to store as file or image
                        let item = ClipItem(
                            id: UUID(), kind: .file, createdAt: now, updatedAt: now,
                            contentHash: SmartTransforms.sha256(Data(path.utf8)),
                            title: url.lastPathComponent, text: nil, rtfData: nil,
                            ocrText: nil, imageFilename: nil, filePaths: [path],
                            sourceAppName: "Drop", sourceBundleID: nil, colorHex: nil,
                            isPinned: false, isSecret: false, secretExpiresAt: nil,
                            byteSize: Int64(path.utf8.count)
                        )
                        ClipStore.shared.ingest(item, triggerPeek: triggerPeek)
                    }
                }
            } else if provider.canLoadObject(ofClass: NSImage.self) {
                accepted = true
                _ = provider.loadObject(ofClass: NSImage.self) { obj, _ in
                    guard let img = obj as? NSImage,
                          let tiff = img.tiffRepresentation,
                          let rep = NSBitmapImageRep(data: tiff),
                          let png = rep.representation(using: .png, properties: [:]) else { return }
                    Task { @MainActor in
                        self.ingestImageData(png, title: "Dropped Image", sourceApp: "Drop", bundleID: nil, triggerPeek: triggerPeek)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) || provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
                    guard let str = obj as? String else { return }
                    Task { @MainActor in
                        self.ingestPlainText(str, sourceApp: "Drop", triggerPeek: triggerPeek)
                    }
                }
            }
        }
        return accepted
    }

    @discardableResult
    func ingestPlainText(_ text: String, sourceApp: String? = "Tuck Me", copyToPasteboard: Bool = false, triggerPeek: Bool = true) -> ClipItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if copyToPasteboard {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            markSelfChangeCount(pb.changeCount)
        }
        let now = Date()
        let isSecret = SecretDetector.looksLikeSecret(text)
        let (kind, colorHex, title) = isSecret
            ? (ClipKind.text, nil, "Protected Secret")
            : SmartClassifier.classify(text: text)
        let item = ClipItem(
            id: UUID(), kind: kind, createdAt: now, updatedAt: now,
            contentHash: SmartTransforms.sha256(Data(text.utf8)),
            title: title, text: text, rtfData: nil, ocrText: nil,
            imageFilename: nil, filePaths: [],
            sourceAppName: sourceApp, sourceBundleID: nil, colorHex: colorHex,
            isPinned: false, isSecret: isSecret,
            secretExpiresAt: isSecret ? now.addingTimeInterval(60) : nil,
            byteSize: Int64(text.utf8.count)
        )
        let (stored, _) = ClipStore.shared.ingest(item, triggerPeek: triggerPeek)
        return stored
    }

    private func extractPNG(from pb: NSPasteboard) -> Data? {
        if let png = pb.data(forType: .png), !png.isEmpty {
            return png
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            return png
        }
        return nil
    }
}

// MARK: - Direct Zero-Focus-Steal Paste Controller

@MainActor
final class PasteController {
    static let shared = PasteController()

    static var hasAccessibilityPermission: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityPrompt() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func copyToPasteboard(_ item: ClipItem, plainTextOnly: Bool = false, overrideText: String? = nil) {
        let pb = NSPasteboard.general
        pb.clearContents()

        if let text = overrideText {
            pb.setString(text, forType: .string)
        } else {
            switch item.kind {
            case .image:
                if let url = item.imageURL, let data = try? Data(contentsOf: url) {
                    pb.setData(data, forType: .png)
                }
            case .file:
                let urls = item.fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) } as [NSURL]
                if !urls.isEmpty {
                    pb.writeObjects(urls)
                }
            case .color:
                pb.setString(item.colorHex ?? item.text ?? "", forType: .string)
            case .text, .code, .link, .note:
                if !plainTextOnly, let rtf = item.rtfData, let txt = item.text {
                    pb.setData(rtf, forType: .rtf)
                    pb.setString(txt, forType: .string)
                } else {
                    pb.setString(item.text ?? "", forType: .string)
                }
            }
        }
        ClipboardWatcher.shared.markSelfChangeCount(pb.changeCount)
    }

    func pasteItem(_ item: ClipItem, plainTextOnly: Bool = false, overrideText: String? = nil) {
        copyToPasteboard(item, plainTextOnly: plainTextOnly, overrideText: overrideText)

        // If the Desk isn't pinned open, tuck it away smoothly right as we paste
        if !TuckPrefs.shared.isDeskPinnedOpen {
            EdgePanelController.shared.collapseToHandle()
        }
        EdgePanelController.shared.hideWigglePill()

        // If Tuck Me somehow had key focus (e.g. search/edit), return focus to last external app
        if NSApp.isActive, let target = ClipboardWatcher.shared.lastActiveExternalApp {
            target.activate(options: [])
        }

        guard Self.hasAccessibilityPermission else {
            ClipStore.shared.flashStatus("Copied — grant Accessibility for 1-click auto-paste")
            return
        }

        // Send clean synthetic ⌘V after tiny 55ms settle for window focus
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
            Self.sendCommandKey(virtualKey: 9) // kVK_ANSI_V = 9
        }
    }

    func pasteString(_ text: String, label: String = "Pasted") {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        ClipboardWatcher.shared.markSelfChangeCount(pb.changeCount)
        if !TuckPrefs.shared.isDeskPinnedOpen {
            EdgePanelController.shared.collapseToHandle()
        }
        EdgePanelController.shared.hideWigglePill()
        if NSApp.isActive, let target = ClipboardWatcher.shared.lastActiveExternalApp {
            target.activate(options: [])
        }
        if Self.hasAccessibilityPermission {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
                Self.sendCommandKey(virtualKey: 9)
            }
        } else {
            ClipStore.shared.flashStatus("\(label) (copied to clipboard)")
        }
    }

    /// Deal Mode: pastes item #1 in the Queue and advances to #2!
    func dealNextFromQueue() {
        guard let firstID = ClipStore.shared.queueIDs.first,
              let item = ClipStore.shared.items.first(where: { $0.id == firstID }) else { return }
        ClipStore.shared.queueIDs.removeFirst()
        pasteItem(item)
        let rem = ClipStore.shared.queueIDs.count
        ClipStore.shared.flashStatus(rem > 0 ? "Dealt! \(rem) left in queue" : "Queue complete")
    }

    /// Merge Mode: combines all queued text/link/code/OCR items cleanly into one block and pastes!
    func mergeAndPasteQueue(separator: String = "\n\n") {
        let queued = ClipStore.shared.queuedItems
        guard !queued.isEmpty else { return }
        let pieces: [String] = queued.compactMap { item in
            if let t = item.text, !t.isEmpty { return t }
            if let o = item.ocrText, !o.isEmpty { return o }
            if let h = item.colorHex { return h }
            if !item.filePaths.isEmpty { return item.filePaths.joined(separator: "\n") }
            return nil
        }
        guard !pieces.isEmpty else {
            ClipStore.shared.flashStatus("No text items in queue to merge")
            return
        }
        let merged = pieces.joined(separator: separator)
        ClipStore.shared.clearQueue()
        pasteString(merged, label: "Merged \(pieces.count) clips")
    }

    nonisolated static func sendCommandKey(virtualKey: CGKeyCode) {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: virtualKey, keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: src, virtualKey: virtualKey, keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

// MARK: - FilePane-Style Wiggle / Shake Gesture Detector (Drag-Wiggle + Selection-Wiggle)

@MainActor
final class WiggleDetector {
    static let shared = WiggleDetector()

    private struct Sample {
        let x: CGFloat
        let y: CGFloat
        let t: TimeInterval
        let isDragging: Bool
    }

    private var samples: [Sample] = []
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastTriggerTime: TimeInterval = 0

    func start() {
        guard globalMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] ev in
            let loc = NSEvent.mouseLocation
            let dragging = ev.type == .leftMouseDragged
            Task { @MainActor in
                self?.record(point: loc, isDragging: dragging)
            }
        }
    }

    func stop() {
        if let m = globalMonitor { NSEvent.removeMonitor(m); globalMonitor = nil }
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    private func record(point: NSPoint, isDragging: Bool) {
        guard TuckPrefs.shared.wiggleEnabled, !TuckPrefs.shared.isPaused else { return }
        if isDragging && !TuckPrefs.shared.dragWiggleEnabled { return }
        if !isDragging && !TuckPrefs.shared.selectionWiggleEnabled { return }

        // Don't wiggle-trigger while cursor is already inside Tuck Me's own panels
        if EdgePanelController.shared.isPointInsideAnyPanel(point) {
            samples.removeAll(keepingCapacity: true)
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTriggerTime > 1.35 else { return }

        samples.append(Sample(x: point.x, y: point.y, t: now, isDragging: isDragging))
        // Keep a crisp 480ms rolling window
        let cutoff = now - 0.48
        if let firstValid = samples.firstIndex(where: { $0.t >= cutoff }), firstValid > 0 {
            samples.removeFirst(firstValid)
        }
        guard samples.count >= 6 else { return }

        // Detect deliberate horizontal shake: 3+ clean direction reversals, each stroke >= minStroke
        // Sensitivity 0.0 (strict) -> 1.0 (sensitive)
        let sens = TuckPrefs.shared.wiggleSensitivity
        let minStroke: CGFloat = 46 - CGFloat(sens) * 20 // 26pt..46pt
        let requiredReversals = 3

        var reversals = 0
        var lastDir = 0 // -1 left, +1 right
        var pivotX = samples[0].x
        var totalX: CGFloat = 0
        var totalY: CGFloat = 0

        for i in 1..<samples.count {
            let dx = samples[i].x - samples[i - 1].x
            let dy = samples[i].y - samples[i - 1].y
            totalX += abs(dx)
            totalY += abs(dy)

            let deltaFromPivot = samples[i].x - pivotX
            if abs(deltaFromPivot) >= minStroke {
                let dir = deltaFromPivot > 0 ? 1 : -1
                if lastDir != 0 && dir != lastDir {
                    reversals += 1
                }
                lastDir = dir
                pivotX = samples[i].x
            }
        }

        // Guard against random diagonal/circular movement: horizontal travel must dominate
        guard reversals >= requiredReversals, totalX > minStroke * 3.2, totalX > totalY * 1.45 else {
            return
        }

        lastTriggerTime = now
        samples.removeAll(keepingCapacity: true)

        if isDragging {
            // DRAG-WIGGLE (FilePane / Yoink magic): bloom Drop Pill right next to cursor + peek Edge Strip!
            EdgePanelController.shared.showDragWiggleDropPill(near: point)
        } else {
            // SELECTION-WIGGLE: grab active selection (AX text / Finder file / synthetic ⌘C) and bloom FilePane Action Pill!
            handleSelectionWiggle(at: point)
        }
    }

    private func handleSelectionWiggle(at point: NSPoint) {
        // 1. Try instant zero-side-effect Accessibility selected text read first!
        if let axText = readAccessibilitySelectedText(), !axText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let front = NSWorkspace.shared.frontmostApplication
            if let item = ClipboardWatcher.shared.ingestPlainText(axText, sourceApp: front?.localizedName, copyToPasteboard: true, triggerPeek: false) {
                EdgePanelController.shared.showSelectionWigglePill(for: item, near: point)
                return
            }
        }

        // 2. If Accessibility is granted, trigger a crisp non-intrusive ⌘C to capture highlighted text/image/Finder file!
        if PasteController.hasAccessibilityPermission {
            let beforeCount = NSPasteboard.general.changeCount
            PasteController.sendCommandKey(virtualKey: 8) // kVK_ANSI_C = 8
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
                let pb = NSPasteboard.general
                if pb.changeCount != beforeCount {
                    ClipboardWatcher.shared.markSelfChangeCount(pb.changeCount)
                    if let item = ClipboardWatcher.shared.ingestPasteboard(pb, triggerPeek: false) {
                        EdgePanelController.shared.showSelectionWigglePill(for: item, near: point)
                        return
                    }
                }
                // Nothing was selected -> gracefully summon the Quick Capture & Desk Pill at cursor so the wiggle always rewards you!
                EdgePanelController.shared.showQuickSummonPill(near: point)
            }
        } else {
            // No Accessibility yet -> summon the Quick Capture & Desk Pill right at cursor!
            EdgePanelController.shared.showQuickSummonPill(near: point)
        }
    }

    private func readAccessibilitySelectedText() -> String? {
        guard PasteController.hasAccessibilityPermission else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedObj: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedObj) == .success,
              let focused = focusedObj else { return nil }
        var selectedObj: CFTypeRef?
        let axEl = focused as! AXUIElement
        if AXUIElementCopyAttributeValue(axEl, kAXSelectedTextAttribute as CFString, &selectedObj) == .success,
           let str = selectedObj as? String, !str.isEmpty {
            return str
        }
        return nil
    }
}
