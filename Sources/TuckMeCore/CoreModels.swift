import Foundation
import AppKit
import CryptoKit
import SQLite3
import SwiftUI

// MARK: - Build Distribution Flavor (Direct Website/GitHub vs Mac App Store Sandbox)

public enum AppDistribution {
    #if MAC_APP_STORE
    public static let isAppStore = true
    public static let flavorName = "App Store"
    public static let defaultCaptureShortcutLabel = "⇧⌥4"
    #else
    public static let isAppStore = false
    public static let flavorName = "Direct"
    public static let defaultCaptureShortcutLabel = "⇧⌘4"
    #endif
}

// MARK: - Core Clip Model

public enum ClipKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case code
    case link
    case image
    case color
    case file
    case note

    public var id: String { rawValue }

    public var label: String {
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

    public var symbol: String {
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

public enum FilterLens: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case text = "Text"
    case images = "Images"
    case links = "Links"
    case code = "Code"
    case files = "Files"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .all: return "sparkles.rectangle.stack"
        case .text: return "text.alignleft"
        case .images: return "photo"
        case .links: return "link"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .files: return "folder"
        }
    }

    public func matches(_ item: ClipItem) -> Bool {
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

public struct ClipItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var kind: ClipKind
    public var createdAt: Date
    public var updatedAt: Date
    public var contentHash: String
    public var title: String
    public var text: String?
    public var rtfData: Data?
    public var ocrText: String?
    public var imageFilename: String?
    public var filePaths: [String]
    public var sourceAppName: String?
    public var sourceBundleID: String?
    public var colorHex: String?
    public var isPinned: Bool
    public var isSecret: Bool
    public var secretExpiresAt: Date?
    public var byteSize: Int64

    public init(
        id: UUID,
        kind: ClipKind,
        createdAt: Date,
        updatedAt: Date,
        contentHash: String,
        title: String,
        text: String?,
        rtfData: Data?,
        ocrText: String?,
        imageFilename: String?,
        filePaths: [String],
        sourceAppName: String?,
        sourceBundleID: String?,
        colorHex: String?,
        isPinned: Bool,
        isSecret: Bool,
        secretExpiresAt: Date?,
        byteSize: Int64
    ) {
        self.id = id
        self.kind = kind
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.contentHash = contentHash
        self.title = title
        self.text = text
        self.rtfData = rtfData
        self.ocrText = ocrText
        self.imageFilename = imageFilename
        self.filePaths = filePaths
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.colorHex = colorHex
        self.isPinned = isPinned
        self.isSecret = isSecret
        self.secretExpiresAt = secretExpiresAt
        self.byteSize = byteSize
    }

    public var imageURL: URL? {
        guard let fn = imageFilename, !fn.isEmpty else { return nil }
        return TuckPaths.mediaDir.appendingPathComponent(fn)
    }

    public var fileURLs: [URL] {
        filePaths.map { URL(fileURLWithPath: $0) }
    }

    public var displayPreviewText: String {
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

    public var ocrWordCount: Int {
        guard let o = ocrText?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty else { return 0 }
        return o.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    public var relativeTime: String {
        let sec = Int(max(0, Date().timeIntervalSince(updatedAt)))
        if sec < 15 { return "now" }
        if sec < 60 { return "\(sec)s" }
        let min = sec / 60
        if min < 60 { return "\(min)m" }
        let hr = min / 60
        if hr < 24 { return "\(hr)h" }
        return "\(hr / 24)d"
    }

    public var secretSecondsRemaining: Int? {
        guard isSecret, let exp = secretExpiresAt else { return nil }
        return max(0, Int(ceil(exp.timeIntervalSinceNow)))
    }

    public func matchesSearch(_ lowercasedQuery: String) -> Bool {
        guard !lowercasedQuery.isEmpty else { return true }
        if isSecret { return "secret".contains(lowercasedQuery) }
        if title.localizedCaseInsensitiveContains(lowercasedQuery) { return true }
        if let t = text, t.localizedCaseInsensitiveContains(lowercasedQuery) { return true }
        if let ocr = ocrText, ocr.localizedCaseInsensitiveContains(lowercasedQuery) { return true }
        if let app = sourceAppName, app.localizedCaseInsensitiveContains(lowercasedQuery) { return true }
        if let hex = colorHex, hex.localizedCaseInsensitiveContains(lowercasedQuery) { return true }
        if filePaths.contains(where: { $0.localizedCaseInsensitiveContains(lowercasedQuery) }) { return true }
        return false
    }
}

// MARK: - App Storage Paths

public enum TuckPaths {
    public static let appSupport: URL = {
        #if DEBUG
        if let custom = ProcessInfo.processInfo.environment["TUCKME_DATA_DIR"], !custom.isEmpty {
            let dir = URL(fileURLWithPath: custom, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TuckMe", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    public static let mediaDir: URL = {
        let dir = appSupport.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    public static let dbURL: URL = appSupport.appendingPathComponent("tuckme.sqlite")
}

// MARK: - Secret Detector (Auto-Secret Shield — 60s Auto-Shred)

public enum SecretDetector {
    public static let concealedPasteboardTypes: Set<String> = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
        "com.1password.password"
    ]

    public static let excludedBundleIDs: Set<String> = [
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

    public static func isConcealed(pasteboard: NSPasteboard, sourceBundleID: String?) -> Bool {
        if let bid = sourceBundleID, excludedBundleIDs.contains(bid) { return true }
        let types = Set((pasteboard.types ?? []).map { $0.rawValue })
        return !types.isDisjoint(with: concealedPasteboardTypes)
    }

    public static func looksLikeSecret(_ text: String) -> Bool {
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

    public static func maskedPreview(for text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > 8 else { return "••••••••••••" }
        let head = String(t.prefix(3))
        let tail = String(t.suffix(4))
        return "\(head)••••••••\(tail)"
    }

    public static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        let rev = digits.reversed().compactMap { $0.wholeNumberValue }
        guard rev.count == digits.count, rev.count >= 13 else { return false }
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

public enum SmartClassifier {
    public static func classify(text: String) -> (ClipKind, String?, String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (.text, nil, "Empty") }

        if let hex = parseColorHex(trimmed) {
            return (.color, hex, hex)
        }

        if !trimmed.contains("\n"), !trimmed.contains(" "),
           let u = URL(string: trimmed),
           let scheme = u.scheme?.lowercased(),
           ["http", "https"].contains(scheme),
           let host = u.host, !host.isEmpty {
            let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            return (.link, nil, cleanHost)
        }

        if looksLikeCode(trimmed) {
            let first = trimmed.split(separator: "\n").first.map(String.init) ?? "Code"
            return (.code, nil, String(first.prefix(48)))
        }

        let firstLine = trimmed.split(separator: "\n").first.map(String.init) ?? trimmed
        return (.text, nil, String(firstLine.prefix(54)))
    }

    public static func parseColorHex(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let m = s.range(of: #"^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{3})$"#, options: .regularExpression) {
            let token = String(s[m]).uppercased()
            if token.count == 4 {
                let chars = Array(token.dropFirst())
                return "#\(chars[0])\(chars[0])\(chars[1])\(chars[1])\(chars[2])\(chars[2])"
            }
            return token
        }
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

    public static func looksLikeCode(_ s: String) -> Bool {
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
        let cliPrefixes = ["curl ", "git ", "ssh ", "swift ", "python3 ", "brew ", "npm ", "docker "]
        if cliPrefixes.contains(where: { s.hasPrefix($0) }) {
            return true
        }
        if s.contains("\n") && (s.contains("    ") || s.contains("\t")) && (s.contains("{") || s.contains("();") || s.contains("==")) {
            return true
        }
        return false
    }
}

public enum SmartTransforms {
    private static let trackingParams: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "igshid", "igsh",
        "si", "s", "t", "ref", "ref_src", "ref_url", "spm", "yclid", "_hsenc", "_hsmi",
        "vero_id", "mkt_tok", "trk", "feature"
    ]

    public static func cleanURL(_ raw: String) -> String? {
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

    public static func prettyJSON(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: pretty, encoding: .utf8) else { return nil }
        return str
    }

    public static func rgbString(from hex: String) -> String? {
        guard let c = NSColor(hexString: hex)?.usingColorSpace(.sRGB) else { return nil }
        let r = Int(round(c.redComponent * 255))
        let g = Int(round(c.greenComponent * 255))
        let b = Int(round(c.blueComponent * 255))
        return "rgb(\(r), \(g), \(b))"
    }

    public static func hslString(from hex: String) -> String? {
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

    public static func sha256(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public extension NSColor {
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

public extension Color {
    init(hex: String) {
        if let ns = NSColor(hexString: hex) {
            self.init(nsColor: ns)
        } else {
            self = .accentColor
        }
    }
}

// MARK: - Tuned SQLite WAL Persistent Store

public final class ClipDatabase {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "com.joewilson.tuckme.db", qos: .userInitiated)

    public init(path: String = TuckPaths.dbURL.path) {
        if sqlite3_open(path, &db) == SQLITE_OK {
            exec("PRAGMA journal_mode=WAL;")
            exec("PRAGMA synchronous=NORMAL;")
            exec("PRAGMA busy_timeout=3000;")
            exec("PRAGMA temp_store=MEMORY;")
            exec("PRAGMA cache_size=-8000;")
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
        queue.sync {
            if let db { sqlite3_close(db) }
        }
    }

    public func flush() {
        queue.sync {}
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    public func loadAll(limit: Int = 800) -> [ClipItem] {
        queue.sync {
            var out: [ClipItem] = []
            let sql = """
            SELECT id, kind, created_at, updated_at, content_hash, title, text_body, rtf_data,
                   ocr_text, image_filename, file_paths, source_app, source_bundle, color_hex,
                   is_pinned, is_secret, secret_expires_at, byte_size
            FROM clips
            ORDER BY is_pinned DESC, updated_at DESC
            LIMIT ?;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(limit))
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

    public func upsert(_ item: ClipItem) {
        queue.async { [weak self] in
            self?.upsertSync(item)
        }
    }

    public func upsertBatch(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.exec("BEGIN IMMEDIATE TRANSACTION;")
            for item in items { self.upsertSync(item) }
            self.exec("COMMIT;")
        }
    }

    private func upsertSync(_ item: ClipItem) {
        guard let db else { return }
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
        bindOptText(stmt, 7, item.text)
        if let rtf = item.rtfData {
            _ = rtf.withUnsafeBytes { ptr in
                sqlite3_bind_blob(stmt, 8, ptr.baseAddress, Int32(rtf.count), transient)
            }
        } else {
            sqlite3_bind_null(stmt, 8)
        }
        bindOptText(stmt, 9, item.ocrText)
        bindOptText(stmt, 10, item.imageFilename)
        let filesJSON = (try? JSONEncoder().encode(item.filePaths)).flatMap { String(data: $0, encoding: .utf8) }
        bindOptText(stmt, 11, filesJSON)
        bindOptText(stmt, 12, item.sourceAppName)
        bindOptText(stmt, 13, item.sourceBundleID)
        bindOptText(stmt, 14, item.colorHex)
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

    public func delete(id: UUID) {
        queue.async { [weak self] in
            self?.deleteSync(id: id)
        }
    }

    public func deleteBatch(ids: [UUID]) {
        guard !ids.isEmpty else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.exec("BEGIN IMMEDIATE TRANSACTION;")
            for id in ids { self.deleteSync(id: id) }
            self.exec("COMMIT;")
        }
    }

    private func deleteSync(id: UUID) {
        guard let db else { return }
        let sql = "DELETE FROM clips WHERE id = ?;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(stmt) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_text(stmt, 1, id.uuidString, -1, transient)
        sqlite3_step(stmt)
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
