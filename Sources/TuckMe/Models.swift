import Foundation
import AppKit
import CryptoKit
import SQLite3
import SwiftUI
import ImageIO

// MARK: - Hardware-Accelerated Off-Main-Thread Image Thumbnail Cache (120Hz Scroll!)

@MainActor
final class ThumbnailCache: ObservableObject {
    static let shared = ThumbnailCache()

    struct Entry {
        let thumb: NSImage
        let originalSize: CGSize
    }

    private var entries: [String: Entry] = [:]
    private var inFlight: Set<String> = []
    @Published var revision: Int = 0

    func entry(for url: URL) -> Entry? {
        let key = url.path
        if let hit = entries[key] { return hit }
        if !inFlight.contains(key) {
            inFlight.insert(key)
            Task.detached(priority: .userInitiated) {
                let loaded = Self.decodeThumbnail(url: url, maxPixel: 760)
                await MainActor.run {
                    self.inFlight.remove(key)
                    if let loaded {
                        self.entries[key] = loaded
                        // Keep cache lean (at most 80 decoded thumbnails)
                        if self.entries.count > 80, let dropKey = self.entries.keys.first(where: { $0 != key }) {
                            self.entries.removeValue(forKey: dropKey)
                        }
                        self.revision &+= 1
                    }
                }
            }
        }
        return nil
    }

    func invalidate(url: URL) {
        entries.removeValue(forKey: url.path)
        revision &+= 1
    }

    nonisolated private static func decodeThumbnail(url: URL, maxPixel: Int) -> Entry? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var origW: CGFloat = 0
        var origH: CGFloat = 0
        if let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            origW = (props[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
            origH = (props[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        }
        // For tall scrolling captures (aspect > 1.8), crop a crisp top slice at display width so text stays tack-sharp!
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
                        return Entry(thumb: NSImage(cgImage: cg, size: NSSize(width: tw, height: th)), originalSize: CGSize(width: origW, height: origH))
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
        return Entry(thumb: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), originalSize: orig)
    }
}

// MARK: - Core Clip Model

enum ClipKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case code
    case link
    case image
    case color
    case file
    case note

    var id: String { rawValue }

    var label: String {
        switch self {
        case .text: return "Text"
        case .code: return "Code"
        case .link: return "Links"
        case .image: return "Images"
        case .color: return "Colors"
        case .file: return "Files"
        case .note: return "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .link: return "link"
        case .image: return "photo"
        case .color: return "eyedropper"
        case .file: return "doc.on.doc"
        case .note: return "note.text"
        }
    }
}

enum FilterLens: String, CaseIterable, Identifiable {
    case all = "All"
    case text = "Text"
    case images = "Images"
    case links = "Links"
    case code = "Code"
    case files = "Files"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .all: return "sparkles.rectangle.stack"
        case .text: return "text.alignleft"
        case .images: return "photo"
        case .links: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .files: return "folder"
        }
    }

    func matches(_ item: ClipItem) -> Bool {
        switch self {
        case .all: return true
        case .text: return item.kind == .text || item.kind == .note
        case .images: return item.kind == .image || item.kind == .color
        case .links: return item.kind == .link
        case .code: return item.kind == .code
        case .files: return item.kind == .file
        }
    }
}

struct ClipItem: Identifiable, Equatable, Hashable {
    var id: UUID
    var kind: ClipKind
    var createdAt: Date
    var updatedAt: Date
    var contentHash: String
    var title: String
    var text: String?
    var rtfData: Data?
    var ocrText: String?
    var imageFilename: String?
    var filePaths: [String]
    var sourceAppName: String?
    var sourceBundleID: String?
    var colorHex: String?
    var isPinned: Bool
    var isSecret: Bool
    var secretExpiresAt: Date?
    var byteSize: Int64

    var imageURL: URL? {
        guard let fn = imageFilename, !fn.isEmpty else { return nil }
        return TuckPaths.mediaDir.appendingPathComponent(fn)
    }

    var fileURLs: [URL] {
        filePaths.map { URL(fileURLWithPath: $0) }
    }

    var displayPreviewText: String {
        if isSecret {
            return SecretDetector.maskedPreview(for: text ?? "")
        }
        if let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t
        }
        if let ocr = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !ocr.isEmpty {
            return ocr
        }
        if !filePaths.isEmpty {
            return filePaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
        }
        if let hex = colorHex {
            return hex
        }
        return title.isEmpty ? kind.label : title
    }

    var ocrWordCount: Int {
        guard let o = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty else { return 0 }
        return o.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    var relativeTime: String {
        let sec = Int(max(0, Date().timeIntervalSince(updatedAt)))
        if sec < 15 { return "now" }
        if sec < 60 { return "\(sec)s" }
        let min = sec / 60
        if min < 60 { return "\(min)m" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h" }
        return "\(hr / 24)d"
    }

    var secretSecondsRemaining: Int? {
        guard isSecret, let exp = secretExpiresAt else { return nil }
        return max(0, Int(ceil(exp.timeIntervalSinceNow)))
    }
}

// MARK: - App Storage Paths

enum TuckPaths {
    static let appSupport: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TuckMe", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    static let mediaDir: URL = {
        let dir = appSupport.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let dbURL: URL = appSupport.appendingPathComponent("tuckme.sqlite")
}

// MARK: - Secret Detector (Auto-Secret Shield — 60s Shred)

enum SecretDetector {
    static let concealedPasteboardTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "com.1password.password"
    ]

    static let excludedBundleIDs: Set<String> = [
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.dashlane.Dashlane"
    ]

    private static let patterns: [NSRegularExpression] = {
        let raw = [
            #"sk-(?:proj-|live-|test-|ant-api\d+-)?[A-Za-z0-9_\-]{20,}"#,
            #"AIza[0-9A-Za-z\-_]{30,}"#,
            #"gh[pousr]_[A-Za-z0-9]{24,}"#,
            #"xox[baprs]-[0-9A-Za-z\-]{18,}"#,
            #"AKIA[0-9A-Z]{16}"#,
            #"-----BEGIN (?:RSA |EC |OPENSSH |PGP )?PRIVATE KEY-----"#,
            #"eyJ[A-Za-z0-9_\-]{12,}\.eyJ[A-Za-z0-9_\-]{12,}\.[A-Za-z0-9_\-]{12,}"#,
            #"(?i)bearer\s+[A-Za-z0-9\._\-]{24,}"#
        ]
        return raw.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    static func isConcealed(pasteboard: NSPasteboard, sourceBundleID: String?) -> Bool {
        if let bid = sourceBundleID, excludedBundleIDs.contains(bid) { return true }
        let types = Set((pasteboard.types ?? []).map { $0.rawValue })
        return !types.isDisjoint(with: concealedPasteboardTypes)
    }

    static func looksLikeSecret(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 12, trimmed.count <= 4000 else { return false }

        let ns = trimmed as NSString
        let range = NSRange(location: 0, length: ns.length)
        for rx in patterns {
            if rx.firstMatch(in: trimmed, range: range) != nil {
                return true
            }
        }

        // Luhn-valid credit card check (13–19 digits with optional spaces/hyphens)
        if trimmed.count <= 26, !trimmed.contains("\n") {
            let digitsOnly = trimmed.filter { $0.isNumber }
            let allowed = trimmed.allSatisfy { $0.isNumber || $0 == " " || $0 == "-" }
            if allowed, (13...19).contains(digitsOnly.count), luhnValid(digitsOnly) {
                return true
            }
        }
        return false
    }

    static func maskedPreview(for text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 8 else { return "••••••••••••" }
        let head = String(t.prefix(3))
        let tail = String(t.suffix(4))
        return "\(head)••••••••\(tail)"
    }

    private static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        let rev = digits.reversed().compactMap { $0.wholeNumberValue }
        guard rev.count == digits.count else { return false }
        for (i, d) in rev.enumerated() {
            if i % 2 == 1 {
                let doubled = d * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += d
            }
        }
        return sum % 10 == 0
    }
}

// MARK: - Smart Classifier & Contextual Transforms

enum SmartClassifier {
    static func classify(text: String) -> (ClipKind, String?, String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (.text, nil, "Empty") }

        // Color detection (#RGB, #RRGGBB, #RRGGBBAA, rgb(...))
        if let hex = parseColorHex(trimmed) {
            return (.color, hex, hex)
        }

        // Single-line URL
        if !trimmed.contains("\n"), !trimmed.contains(" "),
           let u = URL(string: trimmed),
           let scheme = u.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           let host = u.host, !host.isEmpty {
            let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return (.link, nil, cleanHost)
        }

        // Code / JSON / Shell heuristics
        if looksLikeCode(trimmed) {
            let first = trimmed.split(separator: "\n").first.map(String.init) ?? "Code"
            return (.code, nil, String(first.prefix(48)))
        }

        let firstLine = trimmed.split(separator: "\n").first.map(String.init) ?? trimmed
        return (.text, nil, String(firstLine.prefix(54)))
    }

    static func parseColorHex(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = s.range(of: #"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})$"#, options: .regularExpression) {
            let token = String(s[m]).uppercased()
            if token.count == 4 {
                let chars = Array(token.dropFirst())
                return "#\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
            }
            return token
        }
        // rgb(r, g, b)
        let rx = try? NSRegularExpression(pattern: #"^rgba?\(\s*(\d{1,3})\s*,\s*(\d{1,3})\s*,\s*(\d{1,3})"#)
        if let match = rx?.firstMatch(in: s, range: NSRange(location: 0, length: s.utf16.count)),
           let rR = Range(match.range(at: 1), in: s),
           let gR = Range(match.range(at: 2), in: s),
           let bR = Range(match.range(at: 3), in: s),
           let r = Int(s[rR]), let g = Int(s[gR]), let b = Int(s[bR]),
           (0...255).contains(r), (0...255).contains(g), (0...255).contains(b) {
            return String(format: "#%02X%02X%02X", r, g, b)
        }
        return nil
    }

    static func looksLikeCode(_ s: String) -> Bool {
        if (s.hasPrefix("{") && s.hasSuffix("}")) || (s.hasPrefix("[") && s.hasSuffix("]")) {
            if let data = s.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data)) != nil {
                return true
            }
        }
        let codeTokens = [
            "func ", "struct ", "class ", "import ", "const ", "let ", "var ",
            "def ", "return ", "async ", "await ", "SELECT ", "FROM ", "WHERE ",
            "curl ", "git ", "npm ", "pnpm ", "swift ", "python3 ", "ssh ", "docker ",
            "```", "=> {", "-> ", "elif ", "#!/", "sudo "
        ]
        var hits = 0
        for tok in codeTokens where s.contains(tok) {
            hits += 1
            if hits >= 2 { return true }
        }
        if s.hasPrefix("curl ") || s.hasPrefix("git ") || s.hasPrefix("ssh ") || s.hasPrefix("swift ") || s.hasPrefix("python3 ") || s.hasPrefix("brew ") || s.hasPrefix("npm ") {
            return true
        }
        if s.contains("\n") && (s.contains("    ") || s.contains("\t")) && (s.contains("{") || s.contains("();") || s.contains("==")) {
            return true
        }
        return false
    }
}

enum SmartTransforms {
    private static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "igsh",
        "si", "s", "t", "ref", "ref_src", "ref_url", "spm", "yclid", "_hsenc", "_hsmi",
        "vero_id", "mkt_tok", "trk", "feature"
    ]

    static func cleanURL(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comp = URLComponents(string: trimmed),
              let scheme = comp.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
        if let items = comp.queryItems {
            let filtered = items.filter { !trackingParams.contains($0.name.lowercased()) }
            comp.queryItems = filtered.isEmpty ? nil : filtered
        }
        let result = comp.url?.absoluteString ?? trimmed
        return result == trimmed ? nil : result
    }

    static func prettyJSON(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else { return nil }
        return str
    }

    static func rgbString(from hex: String) -> String? {
        guard let c = NSColor(hexString: hex)?.usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return "rgb(\(r), \(g), \(b))"
    }

    static func hslString(from hex: String) -> String? {
        guard let c = NSColor(hexString: hex)?.usingColorSpace(.sRGB) else { return nil }
        let r = c.redComponent, g = c.greenComponent, b = c.blueComponent
        let maxC = max(r, g, b), minC = min(r, g, b)
        let l = (maxC + minC) / 2.0
        var h: CGFloat = 0
        var s: CGFloat = 0
        if maxC != minC {
            let d = maxC - minC
            s = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC)
            if maxC == r { h = (g - b) / d + (g < b ? 6 : 0) }
            else if maxC == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6.0
        }
        return "hsl(\(Int(round(h * 360))), \(Int(round(s * 100)))%, \(Int(round(l * 100)))%)"
    }

    static func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let val = UInt64(s, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }
}

extension Color {
    init(hex: String) {
        if let ns = NSColor(hexString: hex) {
            self.init(nsColor: ns)
        } else {
            self = .accentColor
        }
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

    var cardGlass: Glass {
        switch self {
        case .airy:
            // Pure optical clear crystal glass — weightless refraction with luminous Fresnel rim
            return .clear.tint(Color.white.opacity(0.06)).interactive()
        case .obsidian:
            // Deep smoked midnight-obsidian glass for aggressive contrast + prismatic rim
            return .regular.tint(Color(red: 0.03, green: 0.05, blue: 0.13).opacity(0.78)).interactive()
        case .adaptive:
            return .regular.interactive()
        }
    }

    var chromeGlass: Glass {
        switch self {
        case .airy:
            return .clear.tint(Color.white.opacity(0.09)).interactive()
        case .obsidian:
            return .regular.tint(Color(red: 0.04, green: 0.06, blue: 0.15).opacity(0.82)).interactive()
        case .adaptive:
            return .regular.interactive()
        }
    }

    var staticGlass: Glass {
        switch self {
        case .airy:
            return .clear.tint(Color.white.opacity(0.06))
        case .obsidian:
            return .regular.tint(Color(red: 0.03, green: 0.05, blue: 0.13).opacity(0.78))
        case .adaptive:
            return .regular
        }
    }

    var appKitStyle: NSGlassEffectView.Style {
        self == .airy ? .clear : .regular
    }

    var appKitTint: NSColor? {
        switch self {
        case .airy: return NSColor.white.withAlphaComponent(0.08)
        case .obsidian: return NSColor(srgbRed: 0.05, green: 0.06, blue: 0.10, alpha: 0.62)
        case .adaptive: return nil
        }
    }

    /// Subtle specular rim stroke for optical glass polish
    var rimOpacity: Double {
        switch self {
        case .airy: return 0.36
        case .obsidian: return 0.28
        case .adaptive: return 0.22
        }
    }
}

enum TuckHaptics {
    @MainActor
    static func tap(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard TuckPrefs.shared.hapticsEnabled else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

// MARK: - macOS System ⇧⌘4 Symbolic Hotkey Takeover (Clean & Reversible)

enum SystemHotkeyManager {
    private static let backupKey = "tuckme.stockShiftCmd4WasEnabled"

    /// Cleanly disables (or restores) macOS stock ⇧⌘4 (symbolic hotkey ID 30) and refreshes system hotkeys immediately.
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

        // Flush cfprefsd cache & ask macOS to re-read symbolic hotkeys without logout!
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
        takeOverShiftCmd4 = d.object(forKey: "takeOverShiftCmd4") as? Bool ?? true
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

// MARK: - SQLite Persistent Store + 30-Day / 500MB Retention + Secret Shredder

final class ClipDatabase {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.joewilson.tuckme.db", qos: .userInitiated)

    init(path: String = TuckPaths.dbURL.path) {
        if sqlite3_open(path, &db) == SQLITE_OK {
            exec("PRAGMA journal_mode=WAL;")
            exec("PRAGMA synchronous=NORMAL;")
            exec("""
            CREATE TABLE IF NOT EXISTS clips (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL,
                created_at REAL NOT NULL,
                updated_at REAL NOT NULL,
                content_hash TEXT NOT NULL,
                title TEXT NOT NULL,
                text_body TEXT,
                rtf_data BLOB,
                ocr_text TEXT,
                image_filename TEXT,
                file_paths TEXT,
                source_app TEXT,
                source_bundle TEXT,
                color_hex TEXT,
                is_pinned INTEGER NOT NULL DEFAULT 0,
                is_secret INTEGER NOT NULL DEFAULT 0,
                secret_expires_at REAL,
                byte_size INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_clips_updated ON clips(updated_at DESC);
            CREATE INDEX IF NOT EXISTS idx_clips_hash ON clips(content_hash);
            """)
        }
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    func loadAll() -> [ClipItem] {
        queue.sync {
            var out: [ClipItem] = []
            let sql = """
            SELECT id, kind, created_at, updated_at, content_hash, title, text_body, rtf_data,
                   ocr_text, image_filename, file_paths, source_app, source_bundle, color_hex,
                   is_pinned, is_secret, secret_expires_at, byte_size
            FROM clips
            ORDER BY is_pinned DESC, updated_at DESC
            LIMIT 600;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
            defer { sqlite3_finalize(stmt) }
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idStr = colText(stmt, 0), let id = UUID(uuidString: idStr),
                      let kindStr = colText(stmt, 1), let kind = ClipKind(rawValue: kindStr) else { continue }
                let created = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                let updated = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
                let hash = colText(stmt, 4) ?? ""
                let title = colText(stmt, 5) ?? ""
                let text = colText(stmt, 6)
                let rtf = colBlob(stmt, 7)
                let ocr = colText(stmt, 8)
                let img = colText(stmt, 9)
                let filesRaw = colText(stmt, 10)
                let files: [String] = filesRaw.flatMap {
                    try? JSONDecoder().decode([String].self, from: Data($0.utf8))
                } ?? []
                let app = colText(stmt, 11)
                let bundle = colText(stmt, 12)
                let hex = colText(stmt, 13)
                let pinned = sqlite3_column_int(stmt, 14) != 0
                let secret = sqlite3_column_int(stmt, 15) != 0
                let expVal = sqlite3_column_type(stmt, 16) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 16))
                let size = sqlite3_column_int64(stmt, 17)

                out.append(ClipItem(
                    id: id, kind: kind, createdAt: created, updatedAt: updated,
                    contentHash: hash, title: title, text: text, rtfData: rtf,
                    ocrText: ocr, imageFilename: img, filePaths: files,
                    sourceAppName: app, sourceBundleID: bundle, colorHex: hex,
                    isPinned: pinned, isSecret: secret, secretExpiresAt: expVal,
                    byteSize: size
                ))
            }
            return out
        }
    }

    func upsert(_ item: ClipItem) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = """
            INSERT INTO clips (
                id, kind, created_at, updated_at, content_hash, title, text_body, rtf_data,
                ocr_text, image_filename, file_paths, source_app, source_bundle, color_hex,
                is_pinned, is_secret, secret_expires_at, byte_size
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                kind=excluded.kind,
                updated_at=excluded.updated_at,
                content_hash=excluded.content_hash,
                title=excluded.title,
                text_body=excluded.text_body,
                rtf_data=excluded.rtf_data,
                ocr_text=excluded.ocr_text,
                image_filename=excluded.image_filename,
                file_paths=excluded.file_paths,
                source_app=excluded.source_app,
                source_bundle=excluded.source_bundle,
                color_hex=excluded.color_hex,
                is_pinned=excluded.is_pinned,
                is_secret=excluded.is_secret,
                secret_expires_at=excluded.secret_expires_at,
                byte_size=excluded.byte_size;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

            sqlite3_bind_text(stmt, 1, item.id.uuidString, -1, transient)
            sqlite3_bind_text(stmt, 2, item.kind.rawValue, -1, transient)
            sqlite3_bind_double(stmt, 3, item.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(stmt, 4, item.updatedAt.timeIntervalSince1970)
            sqlite3_bind_text(stmt, 5, item.contentHash, -1, transient)
            sqlite3_bind_text(stmt, 6, item.title, -1, transient)
            self.bindOptText(stmt, 7, item.text)
            if let rtf = item.rtfData {
                _ = rtf.withUnsafeBytes { ptr in
                    sqlite3_bind_blob(stmt, 8, ptr.baseAddress, Int32(rtf.count), transient)
                }
            } else {
                sqlite3_bind_null(stmt, 8)
            }
            self.bindOptText(stmt, 9, item.ocrText)
            self.bindOptText(stmt, 10, item.imageFilename)
            let filesJSON = (try? JSONEncoder().encode(item.filePaths)).flatMap { String(data: $0, encoding: .utf8) }
            self.bindOptText(stmt, 11, filesJSON)
            self.bindOptText(stmt, 12, item.sourceAppName)
            self.bindOptText(stmt, 13, item.sourceBundleID)
            self.bindOptText(stmt, 14, item.colorHex)
            sqlite3_bind_int(stmt, 15, item.isPinned ? 1 : 0)
            sqlite3_bind_int(stmt, 16, item.isSecret ? 1 : 0)
            if let exp = item.secretExpiresAt {
                sqlite3_bind_double(stmt, 17, exp.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(stmt, 17)
            }
            sqlite3_bind_int64(stmt, 18, item.byteSize)
            sqlite3_step(stmt)
        }
    }

    func delete(id: UUID) {
        queue.async { [weak self] in
            guard let self, let db = self.db else { return }
            let sql = "DELETE FROM clips WHERE id = ?;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
            defer { sqlite3_finalize(stmt) }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, id.uuidString, -1, transient)
            sqlite3_step(stmt)
        }
    }

    private func bindOptText(_ stmt: OpaquePointer?, _ idx: Int32, _ val: String?) {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        if let v = val {
            sqlite3_bind_text(stmt, idx, v, -1, transient)
        } else {
            sqlite3_bind_null(stmt, idx)
        }
    }

    private func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    private func colBlob(_ stmt: OpaquePointer?, _ idx: Int32) -> Data? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL,
              let ptr = sqlite3_column_blob(stmt, idx) else { return nil }
        let len = Int(sqlite3_column_bytes(stmt, idx))
        return Data(bytes: ptr, count: len)
    }
}

// MARK: - Main Store (ObservableObject)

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
        startSecretTimer()
    }

    var pinnedItems: [ClipItem] {
        items.filter { $0.isPinned && matchesQuery($0) }
    }

    var liveItems: [ClipItem] {
        items.filter { !$0.isPinned && matchesQuery($0) }
    }

    var queuedItems: [ClipItem] {
        queueIDs.compactMap { id in items.first(where: { $0.id == id }) }
    }

    var totalMediaBytes: Int64 {
        items.reduce(0) { $0 + ($1.imageFilename != nil ? $1.byteSize : 0) }
    }

    private func matchesQuery(_ item: ClipItem) -> Bool {
        guard activeLens.matches(item) else { return false }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        if item.isSecret { return "secret".contains(q) }
        if item.title.lowercased().contains(q) { return true }
        if let t = item.text, t.lowercased().contains(q) { return true }
        if let ocr = item.ocrText, ocr.lowercased().contains(q) { return true }
        if let app = item.sourceAppName, app.lowercased().contains(q) { return true }
        if let hex = item.colorHex, hex.lowercased().contains(q) { return true }
        if item.filePaths.contains(where: { $0.lowercased().contains(q) }) { return true }
        return false
    }

    func iconForBundle(_ bundleID: String?) -> NSImage? {
        guard let bid = bundleID, !bid.isEmpty else { return nil }
        if let cached = appIconCache[bid] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 16, height: 16)
        appIconCache[bid] = icon
        return icon
    }

    /// Inserts or bumps a deduplicated item; returns `(item, isGatherBurst)`.
    @discardableResult
    func ingest(_ newItem: ClipItem, triggerPeek: Bool = true) -> (ClipItem, Bool) {
        let now = Date()
        // Track rapid copy bursts (2+ captures inside 10s = Gather Mode!)
        recentCopyTimestamps = recentCopyTimestamps.filter { now.timeIntervalSince($0) < 10.0 }
        recentCopyTimestamps.append(now)
        let isBurst = recentCopyTimestamps.count >= 2 && !newItem.isSecret

        var itemToStore = newItem
        // Deduplicate by contentHash (except quick notes with distinct edits)
        if let idx = items.firstIndex(where: { $0.contentHash == newItem.contentHash && !$0.contentHash.isEmpty }) {
            var existing = items.remove(at: idx)
            existing.updatedAt = now
            if let app = newItem.sourceAppName { existing.sourceAppName = app }
            if let bid = newItem.sourceBundleID { existing.sourceBundleID = bid }
            if existing.isSecret {
                existing.secretExpiresAt = now.addingTimeInterval(60)
            }
            itemToStore = existing
        }

        items.insert(itemToStore, at: 0)
        resort()
        db.upsert(itemToStore)
        latestPeekItem = itemToStore

        // If user is in a Gather Burst (2+ rapid copies), auto-stage into Deal/Merge Queue!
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
        if triggerPeek {
            EdgePanelController.shared.handleNewCapture(item: itemToStore, isBurst: isBurst)
        }
        return (itemToStore, isBurst)
    }

    @discardableResult
    func createQuickNote(initialText: String = "") -> ClipItem {
        let now = Date()
        let item = ClipItem(
            id: UUID(),
            kind: .note,
            createdAt: now,
            updatedAt: now,
            contentHash: "note-\(UUID().uuidString)",
            title: initialText.isEmpty ? "Quick Note" : String(initialText.prefix(48)),
            text: initialText,
            rtfData: nil,
            ocrText: nil,
            imageFilename: nil,
            filePaths: [],
            sourceAppName: "Tuck Me",
            sourceBundleID: Bundle.main.bundleIdentifier,
            colorHex: nil,
            isPinned: false,
            isSecret: false,
            secretExpiresAt: nil,
            byteSize: Int64(initialText.utf8.count)
        )
        items.insert(item, at: 0)
        resort()
        db.upsert(item)
        editingID = item.id
        return item
    }

    func updateText(id: UUID, newText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.text = newText
        item.updatedAt = Date()
        item.byteSize = Int64(newText.utf8.count)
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
    }

    func updateOCR(id: UUID, ocrText: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items[idx]
        item.ocrText = ocrText
        items[idx] = item
        db.upsert(item)
        if latestPeekItem?.id == id {
            latestPeekItem = item
        }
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
        items[idx] = item
        db.upsert(item)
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
        items[idx] = item
        resort()
        db.upsert(item)
        if latestPeekItem?.id == id { latestPeekItem = item }
        flashStatus(item.isPinned ? "Pinned to Staples" : "Unpinned")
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
            try? FileManager.default.removeItem(at: TuckPaths.mediaDir.appendingPathComponent(fn))
        }
        db.delete(id: id)
    }

    func clearUnpinned() {
        let toDelete = items.filter { !$0.isPinned }
        for item in toDelete {
            if let fn = item.imageFilename {
                try? FileManager.default.removeItem(at: TuckPaths.mediaDir.appendingPathComponent(fn))
            }
            db.delete(id: item.id)
        }
        items.removeAll { !$0.isPinned }
        queueIDs.removeAll { qid in !items.contains(where: { $0.id == qid }) }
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

    private func startSecretTimer() {
        secretTimer?.invalidate()
        secretTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.purgeExpiredSecrets()
            }
        }
    }

    private func purgeExpiredSecrets() {
        let now = Date()
        let expired = items.filter { $0.isSecret && ($0.secretExpiresAt ?? .distantPast) <= now }
        guard !expired.isEmpty else { return }
        for item in expired {
            delete(id: item.id)
        }
        // Also clear system pasteboard if it still holds the shredded secret
        if let cur = NSPasteboard.general.string(forType: .string),
           expired.contains(where: { $0.text == cur }) {
            NSPasteboard.general.clearContents()
        }
    }

    func enforceRetention() {
        let cutoff = Date().addingTimeInterval(-Double(TuckPrefs.shared.retentionDays) * 86400.0)
        let expired = items.filter { !$0.isPinned && $0.kind != .note && $0.updatedAt < cutoff }
        for item in expired { delete(id: item.id) }

        // Enforce 500 MB automatic media cap (oldest unpinned images first)
        let capBytes = Int64(TuckPrefs.shared.maxMediaMB) * 1024 * 1024
        var mediaBytes = totalMediaBytes
        if mediaBytes > capBytes {
            let candidates = items.filter { !$0.isPinned && $0.imageFilename != nil }
                .sorted { $0.updatedAt < $1.updatedAt }
            for c in candidates {
                guard mediaBytes > capBytes else { break }
                mediaBytes -= c.byteSize
                delete(id: c.id)
            }
        }
    }
}
