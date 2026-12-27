import Foundation
import AppKit
import SwiftUI
import ImageIO
import ServiceManagement
import TuckMeCore

// MARK: - Native macOS SMAppService Launch at Login (Works in Both Direct & App Store Builds!)

@MainActor
final class LaunchAtLoginManager: ObservableObject {
    static let shared = LaunchAtLoginManager()

    @Published private(set) var isEnabled: Bool = false

    private init() {
        refresh()
    }

    func refresh() {
        isEnabled = (SMAppService.mainApp.status == .enabled)
    }

    func setEnabled(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Gracefully refresh actual state if OS prompts in Login Items
        }
        refresh()
    }
}

// MARK: - Memory-Bounded Hardware-Accelerated Thumbnail Cache (NSCache + Memory Pressure Eviction)

@MainActor
final class ThumbnailCache: ObservableObject {
    static let shared = ThumbnailCache()

    final class Entry: NSObject {
        let thumb: NSImage
        let originalSize: CGSize
        init(thumb: NSImage, originalSize: CGSize) {
            self.thumb = thumb
            self.originalSize = originalSize
        }
    }

    private let cache = NSCache<NSString, Entry>()
    private var inFlight: Set<String> = []
    private var pressureSource: DispatchSourceMemoryPressure?
    @Published var revision: Int = 0

    private init() {
        cache.countLimit = 64
        cache.totalCostLimit = 24 * 1024 * 1024 // 24 MB hard cap
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        src.setEventHandler { [weak self] in
            self?.cache.removeAllObjects()
            self?.revision &+= 1
        }
        src.resume()
        pressureSource = src
    }

    func entry(for url: URL) -> Entry? {
        let key = url.path as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let pathKey = url.path
        if !inFlight.contains(pathKey) {
            inFlight.insert(pathKey)
            Task.detached(priority: .userInitiated) {
                let decoded = Self.decodeThumbnail(url: url, maxPixel: 720)
                await MainActor.run {
                    self.inFlight.remove(pathKey)
                    if let (entry, cost) = decoded {
                        self.cache.setObject(entry, forKey: key, cost: cost)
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

    nonisolated private static func decodeThumbnail(url: URL, maxPixel: Int) -> (Entry, Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var origW: CGFloat = 0
        var origH: CGFloat = 0
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            origW = (props[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
            origH = (props[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        }

        // Tall scrolling captures -> crisp top-region slice so preview text stays sharp
        if origW > 0, origH > origW * 1.8, let full = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let sliceH = min(full.height, Int(Double(full.width) * 1.15))
            if let topCrop = full.cropping(to: CGRect(x: 0, y: 0, width: full.width, height: sliceH)) {
                let scale = min(1.0, Double(maxPixel) / Double(max(topCrop.width, topCrop.height)))
                let tw = max(1, Int(Double(topCrop.width) * scale))
                let th = max(1, Int(Double(topCrop.height) * scale))
                let cs = CGColorSpaceCreateDeviceRGB()
                if let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.interpolationQuality = .high
                    ctx.draw(topCrop, in: CGRect(x: 0, y: 0, width: tw, height: th))
                    if let cg = ctx.makeImage() {
                        let cost = tw * th * 4
                        return (Entry(thumb: NSImage(cgImage: cg, size: NSSize(width: tw, height: th)), originalSize: CGSize(width: origW, height: origH)), cost)
                    }
                }
            }
        }

        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let orig = CGSize(width: origW > 0 ? origW : CGFloat(cg.width), height: origH > 0 ? origH : CGFloat(cg.height))
        let cost = cg.width * cg.height * 4
        return (Entry(thumb: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), originalSize: orig), cost)
    }
}

// MARK: - Ambient Desktop Wallpaper Chroma Sampler (100% App-Store-Safe Auto-Blend Tint!)

enum GlassTintMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case none = "Clear"
    case custom = "Custom"
    var id: String { rawValue }
}

@MainActor
final class AmbientChromaSampler: ObservableObject {
    static let shared = AmbientChromaSampler()

    @Published private(set) var ambientColor: Color = Color(hex: "#38BDF8")
    @Published private(set) var ambientHex: String = "#38BDF8"
    private var spaceObserver: Any?

    private init() {
        refresh()
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh(for screen: NSScreen? = nil) {
        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        guard let targetScreen,
              let url = NSWorkspace.shared.desktopImageURL(for: targetScreen) else {
            return
        }
        Task.detached(priority: .utility) {
            if let hex = Self.extractDominantVibrantHex(from: url) {
                await MainActor.run {
                    self.ambientHex = hex
                    self.ambientColor = Color(hex: hex)
                }
            }
        }
    }

    /// Reads a tiny 28x28 mosaic from the desktop wallpaper via ImageIO and picks the richest luminous chroma.
    nonisolated private static func extractDominantVibrantHex(from url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 28
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }

        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
            space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Weight pixels by saturation * mid-range luminance so vibrant wallpaper tones win over flat grey/black
        var sumR = 0.0, sumG = 0.0, sumB = 0.0, totalW = 0.0
        for i in stride(from: 0, to: buf.count, by: 4) {
            let r = Double(buf[i]) / 255.0
            let g = Double(buf[i + 1]) / 255.0
            let b = Double(buf[i + 2]) / 255.0
            let maxC = max(r, g, b), minC = min(r, g, b)
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0
            let luma = 0.299 * r + 0.587 * g + 0.114 * b
            let lumaWeight = 1.0 - abs(luma - 0.52) * 1.4
            let weight = max(0.02, sat * sat * max(0.15, lumaWeight))
            sumR += r * weight
            sumG += g * weight
            sumB += b * weight
            totalW += weight
        }
        guard totalW > 0 else { return nil }
        var r = sumR / totalW
        var g = sumG / totalW
        var b = sumB / totalW

        // If wallpaper is near-monochrome (low saturation), subtly harmonize with macOS System Accent Color
        let maxC = max(r, g, b), minC = min(r, g, b)
        if maxC - minC < 0.08 {
            return NSColor.controlAccentColor.hexString
        }
        // Gently brighten overly dark wallpaper hues so the optical glass tint feels luminous
        let boost = maxC < 0.55 ? (0.65 / max(0.15, maxC)) : 1.0
        r = min(1.0, r * boost)
        g = min(1.0, g * boost)
        b = min(1.0, b * boost)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

// MARK: - Optical Glass Theme System & Haptics

enum GlassTheme: String, CaseIterable, Identifiable {
    case airy = "Ultra-Airy"
    case obsidian = "Obsidian"
    case adaptive = "System"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .airy: return "Clear spatial lensing — light, weightless refraction"
        case .obsidian: return "Smoked dark glass with prismatic rim contrast"
        case .adaptive: return "Native macOS 27 adaptive regular glass"
        }
    }

    var symbol: String {
        switch self {
        case .airy: return "sparkles"
        case .obsidian: return "moon.stars.fill"
        case .adaptive: return "circle.lefthalf.filled"
        }
    }

    @MainActor
    func resolvedTintColor(prefs: TuckPrefs, ambient: AmbientChromaSampler) -> Color? {
        switch prefs.glassTintMode {
        case .none: return nil
        case .auto: return ambient.ambientColor
        case .custom: return Color(hex: prefs.glassTintHex)
        }
    }

    @MainActor
    func cardGlass(prefs: TuckPrefs, ambient: AmbientChromaSampler) -> Glass {
        let tint = resolvedTintColor(prefs: prefs, ambient: ambient)
        let strength = prefs.glassTintIntensity
        switch self {
        case .airy:
            if let tint {
                return .clear.tint(tint.opacity(strength * 0.72)).interactive()
            }
            return .clear.tint(Color.white.opacity(0.06)).interactive()
        case .obsidian:
            if let tint {
                return .regular.tint(tint.opacity(strength * 0.65)).interactive()
            }
            return .regular.tint(Color(red: 0.03, green: 0.05, blue: 0.13).opacity(0.78)).interactive()
        case .adaptive:
            if let tint {
                return .regular.tint(tint.opacity(strength * 0.55)).interactive()
            }
            return .regular.interactive()
        }
    }

    @MainActor
    func chromeGlass(prefs: TuckPrefs, ambient: AmbientChromaSampler) -> Glass {
        let tint = resolvedTintColor(prefs: prefs, ambient: ambient)
        let strength = prefs.glassTintIntensity
        switch self {
        case .airy:
            if let tint {
                return .clear.tint(tint.opacity(strength * 0.85)).interactive()
            }
            return .clear.tint(Color.white.opacity(0.09)).interactive()
        case .obsidian:
            if let tint {
                return .regular.tint(tint.opacity(strength * 0.72)).interactive()
            }
            return .regular.tint(Color(red: 0.04, green: 0.06, blue: 0.15).opacity(0.82)).interactive()
        case .adaptive:
            if let tint {
                return .regular.tint(tint.opacity(strength * 0.62)).interactive()
            }
            return .regular.interactive()
        }
    }

    @MainActor
    func staticGlass(prefs: TuckPrefs, ambient: AmbientChromaSampler) -> Glass {
        let tint = resolvedTintColor(prefs: prefs, ambient: ambient)
        let strength = prefs.glassTintIntensity
        switch self {
        case .airy:
            return tint.map { .clear.tint($0.opacity(strength * 0.75)) } ?? .clear.tint(Color.white.opacity(0.06))
        case .obsidian:
            return tint.map { .regular.tint($0.opacity(strength * 0.65)) } ?? .regular.tint(Color(red: 0.03, green: 0.05, blue: 0.13).opacity(0.78))
        case .adaptive:
            return tint.map { .regular.tint($0.opacity(strength * 0.55)) } ?? .regular
        }
    }

    var rimOpacity: Double {
        switch self {
        case .airy: return 0.36
        case .obsidian: return 0.28
        case .adaptive: return 0.22
        }
    }

    @MainActor var cardGlass: Glass { cardGlass(prefs: .shared, ambient: .shared) }
    @MainActor var chromeGlass: Glass { chromeGlass(prefs: .shared, ambient: .shared) }
    @MainActor var staticGlass: Glass { staticGlass(prefs: .shared, ambient: .shared) }
    @MainActor var activeTintColor: Color? { resolvedTintColor(prefs: .shared, ambient: .shared) }
}

enum TuckHaptics {
    @MainActor
    static func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard TuckPrefs.shared.hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

// MARK: - macOS System ⇧⌘4 Symbolic Hotkey Takeover (Direct Build Only — Stripped Completely in App Store Build!)

#if !MAC_APP_STORE
enum SystemHotkeyManager {
    private static let backupKey = "tuckme.stockShiftCmd4WasEnabled"

    static func setShiftCmd4Takeover(_ enabled: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            if enabled {
                if UserDefaults.standard.object(forKey: backupKey) == nil {
                    UserDefaults.standard.set(true, forKey: backupKey)
                }
                setSymbolicKey30(enabled: false)
            } else {
                let restore = UserDefaults.standard.object(forKey: backupKey) as? Bool ?? true
                setSymbolicKey30(enabled: restore)
            }
        }
    }

    private static func setSymbolicKey30(enabled: Bool) {
        let plist = NSHomeDirectory() + "/Library/Preferences/com.apple.symbolichotkeys.plist"
        let flag = enabled ? "true" : "false"
        let pb = Process()
        pb.executableURL = URL(fileURLWithPath: "/usr/libexec/PlistBuddy")
        pb.arguments = ["-c", "Set :AppleSymbolicHotKeys:30:enabled \(flag)", plist]
        try? pb.run()
        pb.waitUntilExit()

        let flush = Process()
        flush.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        flush.arguments = ["read", "com.apple.symbolichotkeys", "AppleSymbolicHotKeys"]
        flush.standardOutput = Pipe()
        flush.standardError = Pipe()
        try? flush.run()
        flush.waitUntilExit()

        let activatePath = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        if FileManager.default.isExecutableFile(atPath: activatePath) {
            let act = Process()
            act.executableURL = URL(fileURLWithPath: activatePath)
            act.arguments = ["-u"]
            try? act.run()
            act.waitUntilExit()
        }
    }
}
#endif

// MARK: - Preferences Store

enum EdgeSide: String, CaseIterable, Identifiable {
    case right = "Right"
    case left = "Left"
    var id: String { rawValue }
}

@MainActor
final class TuckPrefs: ObservableObject {
    static let shared = TuckPrefs()

    @Published var edgeSide: EdgeSide {
        didSet { UserDefaults.standard.set(edgeSide.rawValue, forKey: "edgeSide") }
    }
    @Published var glassTheme: GlassTheme {
        didSet { UserDefaults.standard.set(glassTheme.rawValue, forKey: "glassTheme") }
    }
    @Published var glassTintMode: GlassTintMode {
        didSet { UserDefaults.standard.set(glassTintMode.rawValue, forKey: "glassTintMode") }
    }
    @Published var glassTintHex: String {
        didSet { UserDefaults.standard.set(glassTintHex, forKey: "glassTintHex") }
    }
    @Published var glassTintIntensity: Double {
        didSet { UserDefaults.standard.set(glassTintIntensity, forKey: "glassTintIntensity") }
    }
    @Published var takeOverShiftCmd4: Bool {
        didSet { UserDefaults.standard.set(takeOverShiftCmd4, forKey: "takeOverShiftCmd4") }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") }
    }
    @Published var hapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(hapticsEnabled, forKey: "hapticsEnabled") }
    }
    @Published var autoPeekOnCopy: Bool {
        didSet { UserDefaults.standard.set(autoPeekOnCopy, forKey: "autoPeekOnCopy") }
    }
    @Published var wiggleEnabled: Bool {
        didSet { UserDefaults.standard.set(wiggleEnabled, forKey: "wiggleEnabled") }
    }
    @Published var selectionWiggleEnabled: Bool {
        didSet { UserDefaults.standard.set(selectionWiggleEnabled, forKey: "selectionWiggleEnabled") }
    }
    @Published var dragWiggleEnabled: Bool {
        didSet { UserDefaults.standard.set(dragWiggleEnabled, forKey: "dragWiggleEnabled") }
    }
    @Published var wiggleSensitivity: Double {
        didSet { UserDefaults.standard.set(wiggleSensitivity, forKey: "wiggleSensitivity") }
    }
    @Published var peekDuration: Double {
        didSet { UserDefaults.standard.set(peekDuration, forKey: "peekDuration") }
    }
    @Published var isPaused: Bool = false
    @Published var isDeskPinnedOpen: Bool {
        didSet { UserDefaults.standard.set(isDeskPinnedOpen, forKey: "isDeskPinnedOpen") }
    }
    @Published var retentionDays: Int {
        didSet { UserDefaults.standard.set(retentionDays, forKey: "retentionDays") }
    }
    @Published var maxMediaMB: Int {
        didSet { UserDefaults.standard.set(maxMediaMB, forKey: "maxMediaMB") }
    }

    private init() {
        let d = UserDefaults.standard
        edgeSide = EdgeSide(rawValue: d.string(forKey: "edgeSide") ?? "") ?? .right
        glassTheme = GlassTheme(rawValue: d.string(forKey: "glassTheme") ?? "") ?? .airy
        glassTintMode = GlassTintMode(rawValue: d.string(forKey: "glassTintMode") ?? "") ?? .auto
        glassTintHex = d.string(forKey: "glassTintHex") ?? "#38BDF8"
        glassTintIntensity = d.object(forKey: "glassTintIntensity") as? Double ?? 0.22
        takeOverShiftCmd4 = AppDistribution.isAppStore ? false : (d.object(forKey: "takeOverShiftCmd4") as? Bool ?? true)
        hasCompletedOnboarding = d.object(forKey: "hasCompletedOnboarding") as? Bool ?? false
        hapticsEnabled = d.object(forKey: "hapticsEnabled") as? Bool ?? true
        autoPeekOnCopy = d.object(forKey: "autoPeekOnCopy") as? Bool ?? true
        wiggleEnabled = d.object(forKey: "wiggleEnabled") as? Bool ?? true
        selectionWiggleEnabled = d.object(forKey: "selectionWiggleEnabled") as? Bool ?? true
        dragWiggleEnabled = d.object(forKey: "dragWiggleEnabled") as? Bool ?? true
        wiggleSensitivity = d.object(forKey: "wiggleSensitivity") as? Double ?? 0.55
        peekDuration = d.object(forKey: "peekDuration") as? Double ?? 2.8
        isDeskPinnedOpen = d.object(forKey: "isDeskPinnedOpen") as? Bool ?? false
        retentionDays = d.object(forKey: "retentionDays") as? Int ?? 30
        maxMediaMB = d.object(forKey: "maxMediaMB") as? Int ?? 500
    }
}

// MARK: - Main Clip Store (On-Demand Secret Timer + Fast Batched Retention)

@MainActor
final class ClipStore: ObservableObject {
    static let shared = ClipStore()

    @Published var items: [ClipItem] = []
    @Published var queueIDs: [UUID] = []
    @Published var searchText: String = ""
    @Published var activeLens: FilterLens = .all
    @Published var editingID: UUID?
    @Published var statusBanner: String?
    @Published var latestPeekItem: ClipItem?

    private let db = ClipDatabase()
    private var secretTimer: Timer?
    private var recentCopyTimestamps: [Date] = []
    private var bannerWork: DispatchWorkItem?
    private var appIconCache: [String: NSImage] = [:]

    private init() {
        items = db.loadAll()
        purgeExpiredSecrets()
        enforceRetention()
        syncSecretTimerState()

        CloudSyncEngine.shared.onRemoteUpsert = { [weak self] remote in
            self?.applyRemoteUpsert(remote)
        }
        CloudSyncEngine.shared.onRemoteDelete = { [weak self] id in
            self?.applyRemoteDelete(id: id)
        }
        CloudSyncEngine.shared.configure(database: db)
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
            ThumbnailCache.shared.invalidate(url: url)
        }
        resort()
        syncSecretTimerState()
    }

    func applyRemoteDelete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        queueIDs.removeAll { $0 == id }
        if editingID == id { editingID = nil }
        if latestPeekItem?.id == id { latestPeekItem = items.first }
        if let fn = removed.imageFilename {
            let url = TuckPaths.mediaDir.appendingPathComponent(fn)
            try? FileManager.default.removeItem(at: url)
            ThumbnailCache.shared.invalidate(url: url)
        }
        syncSecretTimerState()
    }

    var pinnedItems: [ClipItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { $0.isPinned && activeLens.matches($0) && $0.matchesSearch(q) }
    }

    var liveItems: [ClipItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { !$0.isPinned && activeLens.matches($0) && $0.matchesSearch(q) }
    }

    var queuedItems: [ClipItem] {
        queueIDs.compactMap { id in items.first(where: { $0.id == id }) }
    }

    var totalMediaBytes: Int64 {
        items.reduce(0) { $0 + ($1.imageFilename != nil ? $1.byteSize : 0) }
    }

    func iconForBundle(_ bundleID: String?) -> NSImage? {
        guard let bid = bundleID, !bid.isEmpty else { return nil }
        if let cached = appIconCache[bid] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)
        if appIconCache.count > 64 { appIconCache.removeAll() }
        appIconCache[bid] = icon
        return icon
    }

    @discardableResult
    func ingest(_ newItem: ClipItem, triggerPeek: Bool = true) -> (ClipItem, Bool) {
        let now = Date()
        recentCopyTimestamps = recentCopyTimestamps.filter { now.timeIntervalSince($0) < 10.0 }
        recentCopyTimestamps.append(now)
        let isBurst = recentCopyTimestamps.count >= 2 && !newItem.isSecret

        var itemToStore = newItem
        if itemToStore.originDeviceName == nil {
            itemToStore.originDeviceName = DeviceIdentity.currentName
        }
        if itemToStore.originPlatform == nil {
            itemToStore.originPlatform = DeviceIdentity.currentPlatform
        }
        if let idx = items.firstIndex(where: { $0.contentHash == newItem.contentHash && !$0.contentHash.isEmpty }) {
            var existing = items.remove(at: idx)
            existing.updatedAt = now
            if let app = newItem.sourceAppName { existing.sourceAppName = app }
            if let bid = newItem.sourceBundleID { existing.sourceBundleID = bid }
            existing.originDeviceName = itemToStore.originDeviceName
            existing.originPlatform = itemToStore.originPlatform
            if existing.isSecret { existing.secretExpiresAt = now.addingTimeInterval(60) }
            itemToStore = existing
        }

        items.insert(itemToStore, at: 0)
        resort()
        db.upsert(itemToStore)
        CloudSyncEngine.shared.enqueueSave(itemToStore)
        latestPeekItem = itemToStore

        if isBurst {
            if queueIDs.isEmpty && items.count >= 2 {
                let prev = items[1]
                if !prev.isSecret && now.timeIntervalSince(prev.updatedAt) < 10.0 {
                    queueIDs.append(prev.id)
                }
            }
            if !queueIDs.contains(itemToStore.id) {
                queueIDs.append(itemToStore.id)
            }
        }

        enforceRetention()
        syncSecretTimerState()
        if triggerPeek {
            EdgePanelController.shared.handleNewCapture(item: itemToStore, isBurst: isBurst)
        }
        return (itemToStore, isBurst)
    }

    @discardableResult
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
            originDeviceName: DeviceIdentity.currentName,
            originPlatform: DeviceIdentity.currentPlatform
        )
        items.insert(item, at: 0)
        resort()
        db.upsert(item)
        CloudSyncEngine.shared.enqueueSave(item)
        editingID = item.id
        return item
    }

    func updateText(id: UUID, newText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.text = newText
        item.updatedAt = Date()
        item.byteSize = Int64(newText.utf8.count)
        item.originDeviceName = DeviceIdentity.currentName
        item.originPlatform = DeviceIdentity.currentPlatform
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
        db.upsert(item)
        CloudSyncEngine.shared.enqueueSave(item)
    }

    func updateOCR(id: UUID, ocrText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.ocrText = ocrText
        items[idx] = item
        db.upsert(item)
        CloudSyncEngine.shared.enqueueSave(item)
        if latestPeekItem?.id == id { latestPeekItem = item }
    }

    func replaceImage(id: UUID, pngData: Data) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        let filename = item.imageFilename ?? "\(item.id.uuidString).png"
        let dst = TuckPaths.mediaDir.appendingPathComponent(filename)
        try? pngData.write(to: dst, options: .atomic)
        item.imageFilename = filename
        item.byteSize = Int64(pngData.count)
        item.updatedAt = Date()
        item.contentHash = SmartTransforms.sha256(pngData)
        item.originDeviceName = DeviceIdentity.currentName
        item.originPlatform = DeviceIdentity.currentPlatform
        items[idx] = item
        db.upsert(item)
        CloudSyncEngine.shared.enqueueSave(item)
        ThumbnailCache.shared.invalidate(url: dst)
        if latestPeekItem?.id == id { latestPeekItem = item }
    }

    func togglePin(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        if item.isSecret {
            flashStatus("Secrets can't be pinned (auto-shreds in 60s)")
            return
        }
        item.isPinned.toggle()
        item.updatedAt = Date()
        items[idx] = item
        resort()
        db.upsert(item)
        CloudSyncEngine.shared.enqueueSave(item)
        if latestPeekItem?.id == id { latestPeekItem = item }
        flashStatus(item.isPinned ? "Pinned to Top" : "Unpinned")
    }

    func toggleQueue(id: UUID) {
        if let i = queueIDs.firstIndex(of: id) {
            queueIDs.remove(at: i)
        } else {
            queueIDs.append(id)
        }
    }

    func clearQueue() {
        queueIDs.removeAll()
    }

    func delete(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        queueIDs.removeAll { $0 == id }
        if editingID == id { editingID = nil }
        if latestPeekItem?.id == id { latestPeekItem = items.first }
        if let fn = removed.imageFilename {
            let url = TuckPaths.mediaDir.appendingPathComponent(fn)
            try? FileManager.default.removeItem(at: url)
            ThumbnailCache.shared.invalidate(url: url)
        }
        db.delete(id: id)
        CloudSyncEngine.shared.enqueueDelete(id: id)
        syncSecretTimerState()
    }

    func clearUnpinned() {
        let toDelete = items.filter { !$0.isPinned }
        let ids = toDelete.map(\.id)
        for item in toDelete {
            if let fn = item.imageFilename {
                let url = TuckPaths.mediaDir.appendingPathComponent(fn)
                try? FileManager.default.removeItem(at: url)
                ThumbnailCache.shared.invalidate(url: url)
            }
        }
        db.deleteBatch(ids: ids)
        CloudSyncEngine.shared.enqueueDelete(ids: ids)
        items.removeAll { !$0.isPinned }
        queueIDs.removeAll { qid in !items.contains(where: { $0.id == qid }) }
        syncSecretTimerState()
        flashStatus("Cleared unpinned history")
    }

    func flashStatus(_ msg: String) {
        bannerWork?.cancel()
        statusBanner = msg
        let work = DispatchWorkItem { [weak self] in
            self?.statusBanner = nil
        }
        bannerWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.1, execute: work)
    }

    private func resort() {
        items.sort { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return a.updatedAt > b.updatedAt
        }
    }

    /// Runs the 1Hz secret-countdown timer ONLY when at least one active secret exists (0 wakeups at idle!).
    private func syncSecretTimerState() {
        let hasSecrets = items.contains(where: { $0.isSecret })
        if hasSecrets && secretTimer == nil {
            secretTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.purgeExpiredSecrets()
                    // Trigger UI countdown ring tick cleanly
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
        if let cur = NSPasteboard.general.string(forType: .string),
           expired.contains(where: { $0.text == cur }) {
            NSPasteboard.general.clearContents()
        }
        syncSecretTimerState()
    }

    func enforceRetention() {
        let cutoff = Date().addingTimeInterval(-Double(TuckPrefs.shared.retentionDays) * 86400.0)
        var toDeleteIDs: [UUID] = []
        let expired = items.filter { !$0.isPinned && $0.kind != .note && $0.updatedAt < cutoff }
        for item in expired {
            toDeleteIDs.append(item.id)
            if let fn = item.imageFilename {
                let u = TuckPaths.mediaDir.appendingPathComponent(fn)
                try? FileManager.default.removeItem(at: u)
                ThumbnailCache.shared.invalidate(url: u)
            }
        }
        if !toDeleteIDs.isEmpty {
            let delSet = Set(toDeleteIDs)
            items.removeAll { delSet.contains($0.id) }
        }

        let capBytes = Int64(TuckPrefs.shared.maxMediaMB) * 1024 * 1024
        var mediaBytes = totalMediaBytes
        if mediaBytes > capBytes {
            let candidates = items.filter { !$0.isPinned && $0.imageFilename != nil }
                .sorted { $0.updatedAt < $1.updatedAt }
            var mediaDel: Set<UUID> = []
            for c in candidates {
                guard mediaBytes > capBytes else { break }
                mediaBytes -= c.byteSize
                mediaDel.insert(c.id)
                toDeleteIDs.append(c.id)
                if let fn = c.imageFilename {
                    let u = TuckPaths.mediaDir.appendingPathComponent(fn)
                    try? FileManager.default.removeItem(at: u)
                    ThumbnailCache.shared.invalidate(url: u)
                }
            }
            items.removeAll { mediaDel.contains($0.id) }
        }
        if !toDeleteIDs.isEmpty {
            db.deleteBatch(ids: toDeleteIDs)
        }
    }
}
