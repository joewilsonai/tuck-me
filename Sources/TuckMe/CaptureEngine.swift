import Foundation
import AppKit
import SwiftUI
import ScreenCaptureKit
import Vision
import TuckMeCore

// MARK: - Unified Capture Actions

enum ViewfinderAction {
    case snap
    case scroll
    case ocr
    case markup
    case windowMode
    case cancel
}

enum ViewfinderImmediateMode {
    case none
    case scroll
    case ocr
}

// MARK: - Dual-Flavor Capture & 2D-Correlation Scrolling Engine (100% Pure ScreenCaptureKit in App Store Build!)

@MainActor
final class CaptureEngine: ObservableObject {
    static let shared = CaptureEngine()

    @Published var isCapturingScroll = false
    @Published var isAutoScrolling = false
    @Published var scrollStitchCount = 0
    @Published var scrollPixelHeight = 0
    @Published var livePreviewImage: NSImage?
    @Published var scrollHintText: String = AppDistribution.isAppStore
        ? "Scroll naturally inside the frame — click Done when finished"
        : "Scroll naturally inside the frame — or tap Auto"

    private var viewfinderWindow: UnifiedViewfinderWindow?
    private var scrollFrameWindow: ScrollFrameBorderWindow?
    private var scrollHUDPanel: NSPanel?
    private var scrollTask: Task<Void, Never>?
    private var scrollCancelRequested = false
    private var scrollKeyMonitor: Any?

    // 1. UNIFIED OPTICAL VIEWFINDER (Triggered by ⇧⌘4 / ⇧⌥4, Region, Scroll, or OCR!)
    func openUnifiedViewfinder(immediateMode: ViewfinderImmediateMode = .none) {
        if isCapturingScroll {
            finishAndCommitScroll()
            return
        }
        dismissViewfinder()
        EdgePanelController.shared.hideForCapture()
        TuckHaptics.tap(.alignment)

        let screen = EdgePanelController.shared.activeScreen()
        let win = UnifiedViewfinderWindow(screen: screen, immediateMode: immediateMode) { [weak self] action, appKitRect in
            guard let self else { return }
            self.viewfinderWindow = nil
            switch action {
            case .cancel:
                EdgePanelController.shared.restorePanelVisibility()
            case .windowMode:
                self.captureWindow()
            case .snap:
                if let rect = appKitRect {
                    self.captureRectNow(rect, screen: screen, openMarkup: false)
                } else {
                    EdgePanelController.shared.restorePanelVisibility()
                }
            case .markup:
                if let rect = appKitRect {
                    self.captureRectNow(rect, screen: screen, openMarkup: true)
                } else {
                    EdgePanelController.shared.restorePanelVisibility()
                }
            case .ocr:
                if let rect = appKitRect {
                    self.captureRectOCR(rect, screen: screen)
                } else {
                    EdgePanelController.shared.restorePanelVisibility()
                }
            case .scroll:
                if let rect = appKitRect {
                    self.beginLiveScrollingCapture(in: rect, screen: screen)
                } else {
                    EdgePanelController.shared.restorePanelVisibility()
                }
            }
        }
        viewfinderWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func captureRegion() {
        openUnifiedViewfinder(immediateMode: .none)
    }

    func startScrollingCapture() {
        if isCapturingScroll {
            finishAndCommitScroll()
            return
        }
        openUnifiedViewfinder(immediateMode: .scroll)
    }

    func captureOCRText() {
        openUnifiedViewfinder(immediateMode: .ocr)
    }

    func dismissViewfinder() {
        viewfinderWindow?.orderOut(nil)
        viewfinderWindow = nil
    }

    // 2. Window Capture (Pure ScreenCaptureKit in App Store; interactive macOS window highlight in Direct!)
    func captureWindow() {
        dismissViewfinder()
        EdgePanelController.shared.hideForCapture()

        #if MAC_APP_STORE
        Task {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard let cgImg = await Self.captureFrontmostWindowCGImage(),
                  let png = Self.pngData(from: cgImg) else {
                await MainActor.run {
                    ClipStore.shared.flashStatus("Window capture needs Screen Recording permission")
                    EdgePanelController.shared.restorePanelVisibility()
                }
                return
            }
            await MainActor.run {
                TuckHaptics.tap(.generic)
                _ = self.finishImageCapture(png, title: "Window Capture")
            }
        }
        #else
        let tmp = tempCaptureURL(prefix: "window")
        runScreencapture(args: ["-i", "-W", "-o", "-x", tmp.path]) { [weak self] ok in
            guard ok, let data = try? Data(contentsOf: tmp) else {
                try? FileManager.default.removeItem(at: tmp)
                EdgePanelController.shared.restorePanelVisibility()
                return
            }
            try? FileManager.default.removeItem(at: tmp)
            TuckHaptics.tap(.generic)
            self?.finishImageCapture(data, title: "Window Capture")
        }
        #endif
    }

    // 3. Native Eyedropper Color Picker (App-Store-safe NSColorSampler magnifying loupe)
    func captureColor() {
        EdgePanelController.shared.hideForCapture()
        let sampler = NSColorSampler()
        sampler.show { color in
            guard let color else {
                Task { @MainActor in EdgePanelController.shared.restorePanelVisibility() }
                return
            }
            let hex = color.hexString
            Task { @MainActor in
                TuckHaptics.tap(.generic)
                _ = ClipboardWatcher.shared.ingestPlainText(hex, sourceApp: "Color Picker", copyToPasteboard: true, triggerPeek: true)
                ClipStore.shared.flashStatus("Picked \(hex)")
            }
        }
    }

    // MARK: - Instant Region Capture & OCR from Unified Viewfinder

    private func captureRectNow(_ appKitRect: NSRect, screen: NSScreen, openMarkup: Bool) {
        let cgRect = appKitToCGRect(appKitRect, screen: screen)
        Task {
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard let cgImg = await Self.captureRegionCGImage(cgRect: cgRect, excludeOwnApp: true),
                  let png = Self.pngData(from: cgImg) else {
                await MainActor.run {
                    ClipStore.shared.flashStatus("Capture needs Screen Recording permission")
                    EdgePanelController.shared.restorePanelVisibility()
                }
                return
            }
            await MainActor.run {
                TuckHaptics.tap(.generic)
                let item = self.finishImageCapture(png, title: "Capture \(Int(appKitRect.width))×\(Int(appKitRect.height))")
                if openMarkup {
                    MarkupWindowController.shared.open(for: item)
                }
            }
        }
    }

    private func captureRectOCR(_ appKitRect: NSRect, screen: NSScreen) {
        let cgRect = appKitToCGRect(appKitRect, screen: screen)
        Task {
            try? await Task.sleep(nanoseconds: 75_000_000)
            guard let cgImg = await Self.captureRegionCGImage(cgRect: cgRect, excludeOwnApp: true) else {
                await MainActor.run {
                    ClipStore.shared.flashStatus("OCR needs Screen Recording permission")
                    EdgePanelController.shared.restorePanelVisibility()
                }
                return
            }
            let text = await VisionOCR.recognizeText(from: cgImg)
            await MainActor.run {
                if let text, !text.isEmpty {
                    TuckHaptics.tap(.generic)
                    _ = ClipboardWatcher.shared.ingestPlainText(text, sourceApp: "Screen OCR", copyToPasteboard: true, triggerPeek: true)
                    let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
                    ClipStore.shared.flashStatus("Grabbed \(words) word\(words == 1 ? "" : "s") via OCR")
                } else {
                    ClipStore.shared.flashStatus("No readable text in selection")
                    EdgePanelController.shared.restorePanelVisibility()
                }
            }
        }
    }

    // MARK: - Live Click-Through 2D-Correlation Scrolling Capture (Powered by TuckMeCore.LiveVerticalStitcher!)

    func toggleAutoScroll() {
        #if !MAC_APP_STORE
        isAutoScrolling.toggle()
        TuckHaptics.tap(.alignment)
        scrollHintText = isAutoScrolling ? "Auto-scrolling… click Done or scroll anytime" : "Scroll naturally inside the frame — or tap Auto"
        #endif
    }

    func finishAndCommitScroll() {
        scrollCancelRequested = false
        scrollTask?.cancel()
    }

    func cancelScroll() {
        scrollCancelRequested = true
        scrollTask?.cancel()
    }

    private func beginLiveScrollingCapture(in appKitRect: NSRect, screen: NSScreen) {
        isCapturingScroll = true
        isAutoScrolling = false
        scrollCancelRequested = false
        scrollStitchCount = 1
        scrollPixelHeight = 0
        livePreviewImage = nil
        scrollHintText = AppDistribution.isAppStore
            ? "Scroll naturally inside the frame — click Done when finished"
            : "Scroll naturally inside the frame — or tap Auto"

        if let prev = ClipboardWatcher.shared.lastActiveExternalApp {
            prev.activate(options: [])
        }

        let border = ScrollFrameBorderWindow(captureRect: appKitRect)
        border.orderFrontRegardless()
        scrollFrameWindow = border

        showScrollHUD(near: appKitRect, screen: screen)

        scrollKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            if ev.keyCode == 53 {
                Task { @MainActor in self?.cancelScroll() }
            } else if ev.keyCode == 36 || ev.keyCode == 76 {
                Task { @MainActor in self?.finishAndCommitScroll() }
            }
        }

        let cgRect = appKitToCGRect(appKitRect, screen: screen)
        let scrollCenter = CGPoint(x: cgRect.midX, y: cgRect.midY)

        scrollTask = Task { [weak self] in
            guard let self else { return }
            let stitcher = LiveVerticalStitcher()
            var consecutiveStaticAutoSteps = 0

            try? await Task.sleep(nanoseconds: 120_000_000)

            guard let firstCG = await Self.captureRegionCGImage(cgRect: cgRect, excludeOwnApp: true) else {
                await MainActor.run {
                    self.cleanupScrollUI()
                    ClipStore.shared.flashStatus("Scrolling capture needs Screen Recording permission")
                    EdgePanelController.shared.restorePanelVisibility()
                }
                return
            }

            let initialRes = await Task.detached(priority: .userInitiated) {
                stitcher.addFirstFrame(firstCG)
            }.value

            await MainActor.run {
                self.scrollStitchCount = initialRes.count
                self.scrollPixelHeight = initialRes.totalHeight
                self.livePreviewImage = initialRes.preview
            }

            while !Task.isCancelled {
                let autoOn = await MainActor.run { self.isAutoScrolling }
                #if !MAC_APP_STORE
                if autoOn {
                    Self.sendSmoothScrollDown(at: scrollCenter)
                    try? await Task.sleep(nanoseconds: 230_000_000)
                } else {
                    try? await Task.sleep(nanoseconds: 110_000_000)
                }
                #else
                _ = scrollCenter
                try? await Task.sleep(nanoseconds: 110_000_000)
                #endif
                if Task.isCancelled { break }

                guard let frameCG = await Self.captureRegionCGImage(cgRect: cgRect, excludeOwnApp: true) else { continue }

                let stepRes = await Task.detached(priority: .userInitiated) {
                    stitcher.tryAppend(frameCG)
                }.value

                if stepRes.didAppend {
                    consecutiveStaticAutoSteps = 0
                    await MainActor.run {
                        self.scrollStitchCount = stepRes.count
                        self.scrollPixelHeight = stepRes.totalHeight
                        if let p = stepRes.preview { self.livePreviewImage = p }
                        if stepRes.reachedCap {
                            self.scrollHintText = "Max tall height reached — click Done"
                            self.isAutoScrolling = false
                        }
                    }
                    if stepRes.reachedCap { break }
                } else if autoOn {
                    consecutiveStaticAutoSteps += 1
                    if consecutiveStaticAutoSteps >= 3 {
                        await MainActor.run {
                            self.isAutoScrolling = false
                            self.scrollHintText = "Reached bottom — click Done or keep scrolling"
                            TuckHaptics.tap(.alignment)
                        }
                    }
                }
            }

            let cancelled = await MainActor.run { self.scrollCancelRequested }
            if cancelled {
                await MainActor.run {
                    self.cleanupScrollUI()
                    EdgePanelController.shared.restorePanelVisibility()
                }
                return
            }

            let finalData: (Data?, Int, Int) = await Task.detached(priority: .userInitiated) {
                guard let cg = stitcher.renderFinalImage() else { return (nil, 0, 0) }
                return (Self.pngData(from: cg), stitcher.segmentCount, cg.height)
            }.value

            await MainActor.run {
                self.cleanupScrollUI()
                if let png = finalData.0 {
                    TuckHaptics.tap(.generic)
                    _ = self.finishImageCapture(png, title: "Scroll Capture (\(finalData.1) slices · \(finalData.2)px)")
                    ClipStore.shared.flashStatus("Stitched \(finalData.1) frames (\(finalData.2)px tall)")
                } else {
                    ClipStore.shared.flashStatus("Nothing stitched")
                    EdgePanelController.shared.restorePanelVisibility()
                }
            }
        }
    }

    private func cleanupScrollUI() {
        isCapturingScroll = false
        isAutoScrolling = false
        if let m = scrollKeyMonitor { NSEvent.removeMonitor(m); scrollKeyMonitor = nil }
        scrollFrameWindow?.orderOut(nil)
        scrollFrameWindow = nil
        scrollHUDPanel?.orderOut(nil)
        scrollHUDPanel = nil
        livePreviewImage = nil
    }

    @discardableResult
    private func finishImageCapture(_ pngData: Data, title: String) -> ClipItem {
        ClipboardWatcher.shared.ingestImageData(
            pngData,
            title: title,
            sourceApp: "Tuck Me",
            bundleID: Bundle.main.bundleIdentifier,
            copyToPasteboard: true,
            triggerPeek: true
        )
    }

    private func appKitToCGRect(_ appKitRect: NSRect, screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        return CGRect(
            x: appKitRect.origin.x,
            y: primaryHeight - (appKitRect.origin.y + appKitRect.height),
            width: appKitRect.width,
            height: appKitRect.height
        )
    }

    #if !MAC_APP_STORE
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
    #endif

    nonisolated static func pngData(from cg: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Pure ScreenCaptureKit Frame & Window Grab

    private static func captureFrontmostWindowCGImage() async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let ownBundle = Bundle.main.bundleIdentifier
            let targetPID = await MainActor.run { ClipboardWatcher.shared.lastActiveExternalApp?.processIdentifier }
            let candidate = content.windows.first(where: {
                $0.isOnScreen && $0.frame.width > 120 && $0.frame.height > 120 &&
                $0.owningApplication?.bundleIdentifier != ownBundle &&
                (targetPID == nil || $0.owningApplication?.processID == targetPID)
            }) ?? content.windows.first(where: {
                $0.isOnScreen && $0.frame.width > 120 && $0.frame.height > 120 &&
                $0.owningApplication?.bundleIdentifier != ownBundle
            })
            guard let window = candidate else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let cfg = SCStreamConfiguration()
            cfg.width = max(1, Int(window.frame.width * 2))
            cfg.height = max(1, Int(window.frame.height * 2))
            cfg.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            return nil
        }
    }

    private static func captureRegionCGImage(cgRect: CGRect, excludeOwnApp: Bool) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let center = CGPoint(x: cgRect.midX, y: cgRect.midY)
            guard let display = content.displays.first(where: { $0.frame.contains(center) }) ?? content.displays.first else {
                return nil
            }
            let ownBundle = Bundle.main.bundleIdentifier
            let excludedApps = excludeOwnApp
                ? content.applications.filter { $0.bundleIdentifier == ownBundle }
                : []
            let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
            let cfg = SCStreamConfiguration()
            let scale = await MainActor.run {
                NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: cgRect.midX, y: $0.frame.midY)) })?.backingScaleFactor ?? 2.0
            }
            let localRect = CGRect(
                x: max(0, cgRect.origin.x - display.frame.origin.x),
                y: max(0, cgRect.origin.y - display.frame.origin.y),
                width: min(cgRect.width, display.frame.width - max(0, cgRect.origin.x - display.frame.origin.x)),
                height: min(cgRect.height, display.frame.height - max(0, cgRect.origin.y - display.frame.origin.y))
            )
            guard localRect.width >= 4, localRect.height >= 4 else { return nil }
            cfg.sourceRect = localRect
            cfg.width = max(1, Int(round(localRect.width * scale)))
            cfg.height = max(1, Int(round(localRect.height * scale)))
            cfg.showsCursor = false
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        } catch {
            #if !MAC_APP_STORE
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
            #else
            return nil
            #endif
        }
    }

    #if !MAC_APP_STORE
    nonisolated private static func sendSmoothScrollDown(at point: CGPoint) {
        let src = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<4 {
            if let ev = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: -55, wheel2: 0, wheel3: 0) {
                ev.location = point
                ev.post(tap: .cghidEventTap)
            }
            usleep(22_000)
        }
    }
    #endif

    // MARK: - Floating Liquid Glass Scroll-Capture Live Preview HUD

    private func showScrollHUD(near rect: NSRect, screen: NSScreen) {
        scrollHUDPanel?.orderOut(nil)
        let size = NSSize(width: 248, height: 344)
        let vis = screen.visibleFrame
        var x = rect.maxX + 16
        if x + size.width > vis.maxX - 10 { x = rect.minX - size.width - 16 }
        if x < vis.minX + 10 { x = vis.maxX - size.width - 16 }
        let y = min(max(vis.minY + 16, rect.midY - size.height / 2), vis.maxY - size.height - 16)

        let p = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: x, y: y), size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .screenSaver
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let host = NSHostingView(rootView: LiveScrollHUDView())
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: size)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        p.orderFrontRegardless()
        scrollHUDPanel = p
    }
}

// MARK: - Live Liquid Glass Scroll Capture HUD

private struct LiveScrollHUDView: View {
    @ObservedObject var engine = CaptureEngine.shared
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                    .shadow(color: .green.opacity(0.7), radius: 5)
                Text("Scrolling Capture")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Text("\(engine.scrollPixelHeight)px")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                if let img = engine.livePreviewImage {
                    ScrollView {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .padding(5)
                    }
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.dotted")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("Waiting for scroll…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Text(engine.scrollHintText)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)

            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    if !AppDistribution.isAppStore {
                        Button {
                            engine.toggleAutoScroll()
                        } label: {
                            Label(engine.isAutoScrolling ? "Pause" : "Auto", systemImage: engine.isAutoScrolling ? "pause.fill" : "arrow.down.to.line")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(TuckPressButtonStyle())
                        .glassEffect(engine.isAutoScrolling ? .regular.tint(Color.accentColor.opacity(0.35)).interactive() : prefs.glassTheme.chromeGlass(prefs: prefs, ambient: ambient), in: Capsule())
                    }

                    Button {
                        engine.finishAndCommitScroll()
                    } label: {
                        Label("Done", systemImage: "checkmark")
                            .font(.system(size: 11.5, weight: .bold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .glassEffect(.regular.tint(Color.green.opacity(0.75)).interactive(), in: Capsule())

                    Button {
                        engine.cancelScroll()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(TuckPressButtonStyle())
                    .glassEffect(prefs.glassTheme.chromeGlass(prefs: prefs, ambient: ambient), in: Circle())
                }
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(prefs.glassTheme.staticGlass(prefs: prefs, ambient: ambient), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(prefs.glassTheme.rimOpacity), lineWidth: 0.75)
        )
    }
}

// MARK: - Click-Through Luminous Capture Frame

final class ScrollFrameBorderWindow: NSPanel {
    init(captureRect: NSRect) {
        let pad: CGFloat = 10
        let frameRect = captureRect.insetBy(dx: -pad, dy: -pad)
        super.init(contentRect: frameRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = ScrollBorderView(frame: NSRect(origin: .zero, size: frameRect.size), pad: pad)
    }
}

private final class ScrollBorderView: NSView {
    let pad: CGFloat
    init(frame: NSRect, pad: CGFloat) { self.pad = pad; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let inner = bounds.insetBy(dx: pad, dy: pad)
        let path = NSBezierPath(roundedRect: inner, xRadius: 8, yRadius: 8)
        NSColor.systemGreen.withAlphaComponent(0.92).setStroke()
        path.lineWidth = 2.5
        path.stroke()

        let glowPath = NSBezierPath(roundedRect: inner.insetBy(dx: -2, dy: -2), xRadius: 10, yRadius: 10)
        NSColor.systemGreen.withAlphaComponent(0.26).setStroke()
        glowPath.lineWidth = 4.0
        glowPath.stroke()
    }
}

// MARK: - Leica-Grade Unified Optical Viewfinder

@MainActor
final class UnifiedViewfinderWindow: NSPanel {
    private let screenRef: NSScreen
    private let onComplete: (ViewfinderAction, NSRect?) -> Void
    private var canvas: ViewfinderCanvasView!
    private var actionBarPanel: NSPanel?
    private let immediateMode: ViewfinderImmediateMode

    init(screen: NSScreen, immediateMode: ViewfinderImmediateMode, onComplete: @escaping (ViewfinderAction, NSRect?) -> Void) {
        self.screenRef = screen
        self.immediateMode = immediateMode
        self.onComplete = onComplete
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        canvas = ViewfinderCanvasView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            immediateMode: immediateMode
        ) { [weak self] localRect, isFinalRelease in
            guard let self else { return }
            if let r = localRect, isFinalRelease {
                switch self.immediateMode {
                case .scroll: self.finish(action: .scroll, localRect: r)
                case .ocr: self.finish(action: .ocr, localRect: r)
                case .none: self.showActionBar(below: r)
                }
            } else {
                self.hideActionBar()
            }
        }
        contentView = canvas
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: finish(action: .cancel, localRect: nil)
        case 36, 76:
            if let r = canvas.selectionRect, r.width >= 16, r.height >= 16 {
                finish(action: .snap, localRect: r)
            }
        case 49:
            if canvas.selectionRect == nil {
                finish(action: .windowMode, localRect: nil)
            }
        default: break
        }
    }

    private func finish(action: ViewfinderAction, localRect: NSRect?) {
        hideActionBar()
        orderOut(nil)
        if let r = localRect {
            let global = NSRect(
                x: screenRef.frame.origin.x + r.origin.x,
                y: screenRef.frame.origin.y + r.origin.y,
                width: r.width,
                height: r.height
            )
            onComplete(action, global)
        } else {
            onComplete(action, nil)
        }
    }

    private func hideActionBar() {
        actionBarPanel?.orderOut(nil)
        actionBarPanel = nil
    }

    private func showActionBar(below localRect: NSRect) {
        hideActionBar()
        let barSize = NSSize(width: 416, height: 48)
        let globalRect = NSRect(
            x: screenRef.frame.origin.x + localRect.origin.x,
            y: screenRef.frame.origin.y + localRect.origin.y,
            width: localRect.width,
            height: localRect.height
        )
        let vis = screenRef.visibleFrame
        var x = globalRect.midX - barSize.width / 2
        var y = globalRect.minY - barSize.height - 12
        if y < vis.minY + 10 { y = globalRect.maxY + 12 }
        if y + barSize.height > vis.maxY - 10 { y = globalRect.minY + 14 }
        x = min(max(vis.minX + 12, x), vis.maxX - barSize.width - 12)

        let bar = NSPanel(
            contentRect: NSRect(origin: NSPoint(x: x, y: y), size: barSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        bar.isOpaque = false
        bar.backgroundColor = .clear
        bar.hasShadow = false
        bar.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let root = ViewfinderActionBarView { [weak self] act in
            guard let self else { return }
            self.finish(action: act, localRect: self.canvas.selectionRect)
        }
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: barSize)
        host.autoresizingMask = [.width, .height]
        bar.contentView = host
        bar.alphaValue = 0.0
        bar.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            bar.animator().alphaValue = 1.0
        }
        actionBarPanel = bar
    }
}

private struct ViewfinderActionBarView: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    let onAction: (ViewfinderAction) -> Void

    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                Button { onAction(.snap) } label: {
                    Label("Snap", systemImage: "camera.fill")
                        .font(.system(size: 12, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(.white)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(.regular.tint(Color.accentColor.opacity(0.82)).interactive(), in: Capsule())

                ViewfinderPillButton(title: "Scroll", symbol: "arrow.up.and.down.text.horizontal") { onAction(.scroll) }
                ViewfinderPillButton(title: "OCR", symbol: "text.viewfinder") { onAction(.ocr) }
                ViewfinderPillButton(title: "Markup", symbol: "pencil.tip.crop.circle") { onAction(.markup) }

                Button { onAction(.cancel) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(TuckPressButtonStyle())
                .glassEffect(prefs.glassTheme.chromeGlass(prefs: prefs, ambient: ambient), in: Circle())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ViewfinderPillButton: View {
    @ObservedObject var prefs = TuckPrefs.shared
    @ObservedObject var ambient = AmbientChromaSampler.shared
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
        }
        .buttonStyle(TuckPressButtonStyle())
        .glassEffect(prefs.glassTheme.chromeGlass(prefs: prefs, ambient: ambient), in: Capsule())
    }
}

private final class ViewfinderCanvasView: NSView {
    enum DragMode {
        case none
        case creating(NSPoint)
        case moving(NSPoint, NSRect)
        case resizing(Handle, NSRect)
    }

    enum Handle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight, top, bottom, left, right
    }

    var selectionRect: NSRect?
    private var cursorPt: NSPoint = .zero
    private var dragMode: DragMode = .none
    private let immediateMode: ViewfinderImmediateMode
    private let onSelectionChanged: (NSRect?, Bool) -> Void
    private var trackingArea: NSTrackingArea?

    init(frame: NSRect, immediateMode: ViewfinderImmediateMode, onSelectionChanged: @escaping (NSRect?, Bool) -> Void) {
        self.immediateMode = immediateMode
        self.onSelectionChanged = onSelectionChanged
        super.init(frame: frame)
        cursorPt = NSPoint(x: frame.midX, y: frame.midY)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = trackingArea { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t)
        trackingArea = t
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseMoved(with event: NSEvent) {
        cursorPt = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        cursorPt = pt

        if let r = selectionRect {
            if let h = hitTestHandle(pt, in: r) {
                dragMode = .resizing(h, r)
                onSelectionChanged(r, false)
                return
            }
            if r.contains(pt) {
                dragMode = .moving(pt, r)
                onSelectionChanged(r, false)
                return
            }
        }
        selectionRect = NSRect(origin: pt, size: .zero)
        dragMode = .creating(pt)
        onSelectionChanged(nil, false)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        cursorPt = pt

        switch dragMode {
        case .creating(let start):
            selectionRect = NSRect(x: min(start.x, pt.x), y: min(start.y, pt.y), width: abs(pt.x - start.x), height: abs(pt.y - start.y))
        case .moving(let start, let orig):
            var nr = orig.offsetBy(dx: pt.x - start.x, dy: pt.y - start.y)
            nr.origin.x = min(max(0, nr.origin.x), bounds.width - nr.width)
            nr.origin.y = min(max(0, nr.origin.y), bounds.height - nr.height)
            selectionRect = nr
        case .resizing(let handle, let orig):
            selectionRect = resizedRect(orig, handle: handle, to: pt)
        case .none: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        dragMode = .none
        if let r = selectionRect, r.width >= 20, r.height >= 20 {
            onSelectionChanged(r, true)
        } else {
            selectionRect = nil
            onSelectionChanged(nil, false)
        }
        needsDisplay = true
    }

    private func handleCenter(_ h: Handle, in r: NSRect) -> NSPoint {
        switch h {
        case .topLeft: return NSPoint(x: r.minX, y: r.maxY)
        case .topRight: return NSPoint(x: r.maxX, y: r.maxY)
        case .bottomLeft: return NSPoint(x: r.minX, y: r.minY)
        case .bottomRight: return NSPoint(x: r.maxX, y: r.minY)
        case .top: return NSPoint(x: r.midX, y: r.maxY)
        case .bottom: return NSPoint(x: r.midX, y: r.minY)
        case .left: return NSPoint(x: r.minX, y: r.midY)
        case .right: return NSPoint(x: r.maxX, y: r.midY)
        }
    }

    private func hitTestHandle(_ pt: NSPoint, in r: NSRect) -> Handle? {
        for h in Handle.allCases {
            let c = handleCenter(h, in: r)
            if hypot(pt.x - c.x, pt.y - c.y) <= 12 { return h }
        }
        return nil
    }

    private func resizedRect(_ orig: NSRect, handle: Handle, to pt: NSPoint) -> NSRect {
        var minX = orig.minX, maxX = orig.maxX, minY = orig.minY, maxY = orig.maxY
        switch handle {
        case .topLeft: minX = pt.x; maxY = pt.y
        case .topRight: maxX = pt.x; maxY = pt.y
        case .bottomLeft: minX = pt.x; minY = pt.y
        case .bottomRight: maxX = pt.x; minY = pt.y
        case .top: maxY = pt.y
        case .bottom: minY = pt.y
        case .left: minX = pt.x
        case .right: maxX = pt.x
        }
        return NSRect(x: min(minX, maxX), y: min(minY, maxY), width: max(20, abs(maxX - minX)), height: max(20, abs(maxY - minY)))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.24).setFill()
        bounds.fill()

        if let r = selectionRect, r.width > 2, r.height > 2 {
            NSColor.clear.setFill()
            r.fill(using: .copy)

            let border = NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4)
            NSColor.white.withAlphaComponent(0.95).setStroke()
            border.lineWidth = 1.5
            border.stroke()

            if case .none = dragMode { } else {
                NSColor.white.withAlphaComponent(0.22).setStroke()
                let grid = NSBezierPath()
                grid.lineWidth = 0.75
                grid.move(to: NSPoint(x: r.minX + r.width / 3, y: r.minY)); grid.line(to: NSPoint(x: r.minX + r.width / 3, y: r.maxY))
                grid.move(to: NSPoint(x: r.minX + r.width * 2 / 3, y: r.minY)); grid.line(to: NSPoint(x: r.minX + r.width * 2 / 3, y: r.maxY))
                grid.move(to: NSPoint(x: r.minX, y: r.minY + r.height / 3)); grid.line(to: NSPoint(x: r.maxX, y: r.minY + r.height / 3))
                grid.move(to: NSPoint(x: r.minX, y: r.minY + r.height * 2 / 3)); grid.line(to: NSPoint(x: r.maxX, y: r.minY + r.height * 2 / 3))
                grid.stroke()
            }

            for h in Handle.allCases {
                let c = handleCenter(h, in: r)
                let p = NSBezierPath(ovalIn: NSRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
                NSColor.white.setFill()
                p.fill()
                NSColor.black.withAlphaComponent(0.32).setStroke()
                p.lineWidth = 1
                p.stroke()
            }

            let dimStr = "\(Int(r.width)) × \(Int(r.height))" as NSString
            drawFloatingPill(dimStr, at: NSPoint(x: r.minX, y: min(bounds.height - 36, r.maxY + 8)))
        } else {
            NSColor.white.withAlphaComponent(0.24).setStroke()
            let cross = NSBezierPath()
            cross.lineWidth = 0.75
            cross.move(to: NSPoint(x: cursorPt.x, y: 0)); cross.line(to: NSPoint(x: cursorPt.x, y: bounds.height))
            cross.move(to: NSPoint(x: 0, y: cursorPt.y)); cross.line(to: NSPoint(x: bounds.width, y: cursorPt.y))
            cross.stroke()

            let hint: NSString
            switch immediateMode {
            case .scroll: hint = "Drag over the scrollable region to stitch  ·  Esc cancel"
            case .ocr: hint = "Drag over any text on screen to extract via Apple Vision OCR  ·  Esc cancel"
            case .none: hint = "Drag region for Snap, Scroll, OCR or Markup  ·  Space window  ·  Esc cancel"
            }
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12.5, weight: .semibold), .foregroundColor: NSColor.white]
            let sz = hint.size(withAttributes: attrs)
            drawFloatingPill(hint, at: NSPoint(x: (bounds.width - sz.width - 24) / 2, y: bounds.height - 76))
        }
    }

    private func drawFloatingPill(_ text: NSString, at origin: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let sz = text.size(withAttributes: attrs)
        let pill = NSRect(x: origin.x, y: origin.y, width: sz.width + 20, height: 26)
        NSColor.black.withAlphaComponent(0.62).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 13, yRadius: 13).fill()
        NSColor.white.withAlphaComponent(0.24).setStroke()
        let border = NSBezierPath(roundedRect: pill, xRadius: 13, yRadius: 13)
        border.lineWidth = 0.75
        border.stroke()
        text.draw(at: NSPoint(x: pill.minX + 10, y: pill.minY + 5), withAttributes: attrs)
    }
}
