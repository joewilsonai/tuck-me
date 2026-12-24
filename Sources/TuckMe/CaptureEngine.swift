import Foundation
import AppKit
import SwiftUI
import ScreenCaptureKit
import Vision

// MARK: - CleanShot-Killer Built-In Capture Engine

@MainActor
final class CaptureEngine: ObservableObject {
    static let shared = CaptureEngine()

    @Published var isCapturingScroll = false
    @Published var scrollFrameCount = 0

    private var scrollTask: Task<Void, Never>?
    private var selectionOverlay: ScrollRegionOverlayWindow?
    private var scrollHUDPanel: NSPanel?

    // 1. Region Screenshot (native macOS Retina crosshair, Space toggles Window, Esc cancels)
    func captureRegion() {
        EdgePanelController.shared.hideForCapture()
        let tmp = tempCaptureURL(prefix: "region")
        runScreencapture(args: ["-i", "-x", tmp.path]) { [weak self] ok in
            guard ok, let data = try? Data(contentsOf: tmp) else {
                try? FileManager.default.removeItem(at: tmp)
                return
            }
            try? FileManager.default.removeItem(at: tmp)
            self?.finishImageCapture(data, title: "Region Capture")
        }
    }

    // 2. Window Capture (starts in crisp shadow-free Window highlight mode)
    func captureWindow() {
        EdgePanelController.shared.hideForCapture()
        let tmp = tempCaptureURL(prefix: "window")
        runScreencapture(args: ["-i", "-W", "-o", "-x", tmp.path]) { [weak self] ok in
            guard ok, let data = try? Data(contentsOf: tmp) else {
                try? FileManager.default.removeItem(at: tmp)
                return
            }
            try? FileManager.default.removeItem(at: tmp)
            self?.finishImageCapture(data, title: "Window Capture")
        }
    }

    // 3. Screen-OCR Text Grab (drag over ANY text on screen -> Apple Vision -> text card + clipboard!)
    func captureOCRText() {
        EdgePanelController.shared.hideForCapture()
        let tmp = tempCaptureURL(prefix: "ocr")
        runScreencapture(args: ["-i", "-x", tmp.path]) { ok in
            guard ok else {
                try? FileManager.default.removeItem(at: tmp)
                return
            }
            Task {
                let text = await VisionOCR.recognizeText(from: tmp)
                try? FileManager.default.removeItem(at: tmp)
                await MainActor.run {
                    if let text, !text.isEmpty {
                        _ = ClipboardWatcher.shared.ingestPlainText(text, sourceApp: "Screen OCR", copyToPasteboard: true, triggerPeek: true)
                        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
                        ClipStore.shared.flashStatus("Grabbed \(words) word\(words == 1 ? "" : "s") via OCR")
                    } else {
                        ClipStore.shared.flashStatus("No readable text found in selection")
                    }
                }
            }
        }
    }

    // 4. Native Eyedropper Color Picker (macOS NSColorSampler magnifying loupe)
    func captureColor() {
        EdgePanelController.shared.hideForCapture()
        let sampler = NSColorSampler()
        sampler.show { color in
            guard let color else { return }
            let hex = color.hexString
            Task { @MainActor in
                _ = ClipboardWatcher.shared.ingestPlainText(hex, sourceApp: "Color Picker", copyToPasteboard: true, triggerPeek: true)
                ClipStore.shared.flashStatus("Picked \(hex)")
            }
        }
    }

    // 5. Native Scrolling Window Capture (Region Select -> ScreenCaptureKit frames -> Seamless Stitch!)
    func startScrollingCapture() {
        guard !isCapturingScroll else { stopAndStitchScroll(); return }
        EdgePanelController.shared.hideForCapture()

        let screen = EdgePanelController.shared.activeScreen()
        let overlay = ScrollRegionOverlayWindow(screen: screen) { [weak self] selectedGlobalRect in
            self?.selectionOverlay = nil
            guard let rect = selectedGlobalRect, rect.width >= 60, rect.height >= 60 else { return }
            self?.beginScrollingCapture(in: rect, screen: screen)
        }
        selectionOverlay = overlay
        overlay.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func stopAndStitchScroll() {
        scrollTask?.cancel()
    }

    private func beginScrollingCapture(in appKitRect: NSRect, screen: NSScreen) {
        isCapturingScroll = true
        scrollFrameCount = 0
        showScrollHUD(near: appKitRect, screen: screen)

        // Convert AppKit bottom-left coordinates to CGEvent/Display top-left coordinates
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let cgRect = CGRect(
            x: appKitRect.origin.x,
            y: primaryHeight - (appKitRect.origin.y + appKitRect.height),
            width: appKitRect.width,
            height: appKitRect.height
        )
        let centerPoint = CGPoint(x: cgRect.midX, y: cgRect.midY)

        scrollTask = Task { [weak self] in
            guard let self else { return }
            var frames: [CGImage] = []
            let maxFrames = 18

            // Brief pause so overlay fades out completely
            try? await Task.sleep(nanoseconds: 180_000_000)

            for step in 0..<maxFrames {
                if Task.isCancelled { break }
                guard let img = await Self.captureRegionCGImage(cgRect: cgRect) else { break }

                // Stop automatically if consecutive frames are identical (bottom of scrollable area reached)
                if let prev = frames.last, Self.imagesNearlyIdentical(prev, img) {
                    break
                }
                frames.append(img)
                await MainActor.run { self.scrollFrameCount = frames.count }

                if step == maxFrames - 1 || Task.isCancelled { break }

                // Move pointer inside scroll region and emit smooth synthetic scroll down
                Self.sendScrollDown(at: centerPoint, ticks: -7)
                try? await Task.sleep(nanoseconds: 380_000_000)
            }

            let stitchedPNG: Data? = await Task.detached(priority: .userInitiated) {
                guard !frames.isEmpty else { return nil }
                guard let merged = Self.stitchVerticalFrames(frames) else { return nil }
                let rep = NSBitmapImageRep(cgImage: merged)
                return rep.representation(using: .png, properties: [:])
            }.value

            await MainActor.run {
                self.isCapturingScroll = false
                self.hideScrollHUD()
                if let png = stitchedPNG {
                    self.finishImageCapture(png, title: "Scrolling Capture (\(frames.count) frames)")
                    ClipStore.shared.flashStatus("Stitched \(frames.count) frames into scrolling capture")
                } else {
                    ClipStore.shared.flashStatus("Scrolling capture needs Screen Recording permission")
                }
            }
        }
    }

    private func finishImageCapture(_ pngData: Data, title: String) {
        _ = ClipboardWatcher.shared.ingestImageData(
            pngData,
            title: title,
            sourceApp: "Tuck Me",
            bundleID: Bundle.main.bundleIdentifier,
            copyToPasteboard: true,
            triggerPeek: true
        )
    }

    private func tempCaptureURL(prefix: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tuckme-\(prefix)-\(UUID().uuidString).png")
    }

    private func runScreencapture(args: [String], completion: @escaping @MainActor (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = args
            do {
                try p.run()
                p.waitUntilExit()
                let ok = p.terminationStatus == 0
                Task { @MainActor in completion(ok) }
            } catch {
                Task { @MainActor in completion(false) }
            }
        }
    }

    // MARK: - ScreenCaptureKit Frame Grab + Seamless Vertical Seam Stitcher

    private static func captureRegionCGImage(cgRect: CGRect) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let center = CGPoint(x: cgRect.midX, y: cgRect.midY)
            guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
                return nil
            }
            let filter = SCContentFilter(display: display, excludingApplications: [], exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = 2.0
            let localRect = CGRect(
                x: max(0, cgRect.origin.x - display.frame.origin.x),
                y: max(0, cgRect.origin.y - display.frame.origin.y),
                width: min(cgRect.width, display.frame.width),
                height: min(cgRect.height, display.frame.height)
            )
            cfg.sourceRect = localRect
            cfg.width = max(1, Int(localRect.width * scale))
            cfg.height = max(1, Int(localRect.height * scale))
            cfg.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            // Clean fallback to screencapture -R if SCK throws
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tuckme-sck-\(UUID().uuidString).png")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-R", "\(Int(cgRect.origin.x)),\(Int(cgRect.origin.y)),\(Int(cgRect.width)),\(Int(cgRect.height))", tmp.path]
            try? p.run()
            p.waitUntilExit()
            defer { try? FileManager.default.removeItem(at: tmp) }
            guard let img = NSImage(contentsOf: tmp),
                  let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return cg
        }
    }

    nonisolated private static func sendScrollDown(at point: CGPoint, ticks: Int32) {
        let src = CGEventSource(stateID: .combinedSessionState)
        if let move = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
            move.post(tap: .cghidEventTap)
        }
        // Send 3 small smooth wheel increments so web views & native NSScrollViews scroll cleanly
        for _ in 0..<3 {
            if let ev = CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 1, wheel1: ticks, wheel2: 0, wheel3: 0) {
                ev.location = point
                ev.post(tap: .cghidEventTap)
            }
            usleep(28_000)
        }
    }

    nonisolated private static func rowSignatures(_ cg: CGImage) -> ([UInt32], Int, Int) {
        let w = cg.width
        let h = cg.height
        let bytesPerRow = w * 4
        var buf = [UInt8](repeating: 0, count: h * bytesPerRow)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return ([], w, h)
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // Compute a compact luminance signature per row across the middle 70% width (ignores scrollbars!)
        let xStart = max(0, w * 15 / 100)
        let xEnd = max(xStart + 1, w * 85 / 100)
        let strideX = max(1, (xEnd - xStart) / 32)
        var sigs = [UInt32](repeating: 0, count: h)
        for y in 0..<h {
            var acc: UInt32 = 2166136261
            let rowOff = y * bytesPerRow
            var x = xStart
            while x < xEnd {
                let off = rowOff + x * 4
                let luma = (UInt32(buf[off]) * 3 + UInt32(buf[off + 1]) * 6 + UInt32(buf[off + 2])) / 40
                acc = (acc ^ luma) &* 16777619
                x += strideX
            }
            sigs[y] = acc
        }
        return (sigs, w, h)
    }

    nonisolated private static func imagesNearlyIdentical(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        let (sa, _, h) = rowSignatures(a)
        let (sb, _, _) = rowSignatures(b)
        guard sa.count == h, sb.count == h, h > 20 else { return false }
        var same = 0
        let step = max(1, h / 80)
        var total = 0
        for y in stride(from: h / 8, to: h * 7 / 8, by: step) {
            total += 1
            if sa[y] == sb[y] { same += 1 }
        }
        return total > 0 && Double(same) / Double(total) > 0.94
    }

    nonisolated private static func stitchVerticalFrames(_ frames: [CGImage]) -> CGImage? {
        guard let first = frames.first else { return nil }
        if frames.count == 1 { return first }

        let w = first.width
        var strips: [(CGImage, Int)] = [(first, 0)] // (image, topCropY in image pixels)
        var prevSig = rowSignatures(first).0

        for i in 1..<frames.count {
            let cur = frames[i]
            guard cur.width == w else { continue }
            let curSig = rowSignatures(cur).0
            let hPrev = prevSig.count
            let hCur = curSig.count
            // Search for overlap band (ignore top 12% in case of sticky headers, bottom 8% for sticky footers)
            let anchorH = min(36, hPrev / 6)
            let anchorStart = max(0, hPrev - (hPrev * 18 / 100) - anchorH)
            guard anchorStart + anchorH <= hPrev else { continue }

            var bestMatchY = -1
            var bestScore = 0.0
            let maxSearchY = max(1, hCur - anchorH)
            for y in 0..<maxSearchY {
                var hits = 0
                for dy in 0..<anchorH {
                    if prevSig[anchorStart + dy] == curSig[y + dy] { hits += 1 }
                }
                let score = Double(hits) / Double(anchorH)
                if score > bestScore {
                    bestScore = score
                    bestMatchY = y
                }
            }

            if bestScore >= 0.55 && bestMatchY >= 0 {
                // New content starts right after the overlapping seam!
                let prevBottomSkip = hPrev - (anchorStart + anchorH)
                let cropTop = min(hCur - 1, bestMatchY + anchorH + prevBottomSkip)
                if hCur - cropTop > 16 {
                    strips.append((cur, cropTop))
                }
            } else {
                // Fallback: append bottom 65%
                strips.append((cur, hCur * 35 / 100))
            }
            prevSig = curSig
        }

        let totalHeight = strips.reduce(0) { $0 + max(0, $1.0.height - $1.1) }
        guard totalHeight > 0 else { return first }

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: totalHeight, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return first
        }

        // CGContext origin is bottom-left; draw from top downward
        var cursorY = totalHeight
        for (img, cropTop) in strips {
            let drawH = img.height - cropTop
            guard drawH > 0 else { continue }
            cursorY -= drawH
            let cropRect = CGRect(x: 0, y: cropTop, width: w, height: drawH)
            if let sub = img.cropping(to: cropRect) {
                ctx.draw(sub, in: CGRect(x: 0, y: cursorY, width: w, height: drawH))
            }
        }
        return ctx.makeImage()
    }

    // MARK: - Floating Liquid Glass Scroll-Capture Stop Bar

    private func showScrollHUD(near rect: NSRect, screen: NSScreen) {
        hideScrollHUD()
        let size = NSSize(width: 286, height: 48)
        let x = min(max(screen.visibleFrame.minX + 12, rect.midX - size.width / 2), screen.visibleFrame.maxX - size.width - 12)
        let y = max(screen.visibleFrame.minY + 16, rect.minY - size.height - 14)

        let p = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: x, y: y), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        glass.cornerRadius = 24
        glass.style = .regular
        let host = NSHostingView(rootView: ScrollCaptureHUDView())
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
        p.contentView = glass
        p.orderFrontRegardless()
        scrollHUDPanel = p
    }

    private func hideScrollHUD() {
        scrollHUDPanel?.orderOut(nil)
        scrollHUDPanel = nil
    }
}

private struct ScrollCaptureHUDView: View {
    @ObservedObject var engine = CaptureEngine.shared
    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
            Text("Scrolling… \(engine.scrollFrameCount) frames")
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
            Spacer(minLength: 4)
            Button("Stop & Stitch") {
                engine.stopAndStitchScroll()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Interactive Transparent Region Selector for Scrolling Capture

final class ScrollRegionOverlayWindow: NSPanel {
    private let completion: (NSRect?) -> Void

    init(screen: NSScreen, completion: @escaping (NSRect?) -> Void) {
        self.completion = completion
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = NSColor.black.withAlphaComponent(0.18)
        level = .screenSaver
        hasShadow = false
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ScrollSelectionCanvasView(frame: NSRect(origin: .zero, size: screen.frame.size)) { [weak self] localRect in
            guard let self else { return }
            self.orderOut(nil)
            if let r = localRect {
                let global = NSRect(
                    x: screen.frame.origin.x + r.origin.x,
                    y: screen.frame.origin.y + r.origin.y,
                    width: r.width,
                    height: r.height
                )
                self.completion(global)
            } else {
                self.completion(nil)
            }
        }
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Esc
            orderOut(nil)
            completion(nil)
        }
    }
}

private final class ScrollSelectionCanvasView: NSView {
    private var startPt: NSPoint?
    private var currentPt: NSPoint?
    private let onFinish: (NSRect?) -> Void

    init(frame: NSRect, onFinish: @escaping (NSRect?) -> Void) {
        self.onFinish = onFinish
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func mouseDown(with event: NSEvent) {
        startPt = convert(event.locationInWindow, from: nil)
        currentPt = startPt
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPt = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let a = startPt, let b = currentPt else { onFinish(nil); return }
        let rect = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        onFinish(rect.width >= 60 && rect.height >= 60 ? rect : nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        // Centered Liquid Glass-style instruction pill at top
        let msg = "Drag over the scrollable window to stitch  ·  Esc to cancel" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = msg.size(withAttributes: attrs)
        let pill = NSRect(x: (bounds.width - sz.width - 28) / 2, y: bounds.height - 86, width: sz.width + 28, height: 34)
        NSColor.black.withAlphaComponent(0.68).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 17, yRadius: 17).fill()
        msg.draw(at: NSPoint(x: pill.minX + 14, y: pill.minY + 9), withAttributes: attrs)

        if let a = startPt, let b = currentPt {
            let rect = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            NSColor.clear.setFill()
            rect.fill(using: .copy)
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
            path.lineWidth = 2.0
            path.stroke()
        }
    }
}
