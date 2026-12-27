import XCTest
import AppKit
import CloudKit
import CoreGraphics
@testable import TuckMeCore

final class TuckMeCoreTests: XCTestCase {

    // MARK: - 1. Auto-Secret Shield Tests (API Keys, JWTs, PEM, Luhn Credit Cards & False-Positive Guard)

    func testSecretDetectorCatchesRealSecrets() {
        // Construct synthetic test fixtures dynamically so secret scanners never false-flag unit tests
        let secrets = [
            "sk-" + "proj-abc123DEF456ghi789JKL012mno345PQR",
            "sk-" + "ant-api03-abcdefghijklmnopqrstuvwxyz0123456789",
            "AI" + "zaSyD-1234567890abcdefghijklmnopqrstuv",
            "gh" + "p_1234567890abcdefghijklmnopqrstuvwx",
            "xox" + "b-123456789012-" + "123456789012-abcdefghijklmnop",
            "AK" + "IAIOSFODNN7EXAMPLE",
            "-----BEGIN OPENSSH " + "PRIVATE KEY-----\nb3BlbnNzaC1rZXktdjE=",
            "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9." + "eyJzdWIiOiIxMjM0NTY3ODkwIn0." + "dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
            "Bearer " + "eyJhbGciOiJIUzI1NiJ9.supersecretbearertoken12345678",
            "4532 0151 1283 0366", // Luhn-valid test Visa
            "4532-0151-1283-0366"
        ]
        for s in secrets {
            XCTAssertTrue(SecretDetector.looksLikeSecret(s), "Expected secret detection for: \(s.prefix(16))…")
            let masked = SecretDetector.maskedPreview(for: s)
            XCTAssertTrue(masked.contains("••••••••"), "Masked preview must hide middle characters")
            XCTAssertNotEqual(masked, s)
        }
    }

    func testSecretDetectorAvoidsFalsePositives() {
        let benign = [
            "Hello world, this is a normal clipboard sentence.",
            "4532 0151 1283 0367", // Luhn-INVALID lookalike
            "123456789012",        // Too short for CC
            "Order #9928172635441 shipped via UPS",
            "https://github.com/joewilsonai/tuck-me",
            "swift build -c release"
        ]
        for b in benign {
            XCTAssertFalse(SecretDetector.looksLikeSecret(b), "False positive secret detected on: \(b)")
        }
    }

    // MARK: - 2. Smart Classifier & Contextual Transforms

    func testSmartClassifierAndTransforms() {
        // Color formats
        let (cKind, hex1, _) = SmartClassifier.classify(text: "#38bdf8")
        XCTAssertEqual(cKind, .color)
        XCTAssertEqual(hex1, "#38BDF8")

        let (cKind2, hex2, _) = SmartClassifier.classify(text: "#0af")
        XCTAssertEqual(cKind2, .color)
        XCTAssertEqual(hex2, "#00AAFF")

        let (cKind3, hex3, _) = SmartClassifier.classify(text: "rgb(56, 189, 248)")
        XCTAssertEqual(cKind3, .color)
        XCTAssertEqual(hex3, "#38BDF8")
        XCTAssertEqual(SmartTransforms.rgbString(from: "#38BDF8"), "rgb(56, 189, 248)")
        XCTAssertEqual(SmartTransforms.hslString(from: "#FF0000"), "hsl(0, 100%, 50%)")

        // URL classification & tracker stripping (preserves legitimate query params!)
        let dirtyURL = "https://www.example.com/watch?v=dQw4w9WgXcQ&utm_source=x&fbclid=abc123&page=2"
        let (uKind, _, uTitle) = SmartClassifier.classify(text: dirtyURL)
        XCTAssertEqual(uKind, .link)
        XCTAssertEqual(uTitle, "example.com")
        let cleaned = SmartTransforms.cleanURL(dirtyURL)
        XCTAssertEqual(cleaned, "https://www.example.com/watch?v=dQw4w9WgXcQ&page=2")
        XCTAssertNil(SmartTransforms.cleanURL("https://example.com/clean"))

        // JSON & Code
        let compactJSON = #"{"z":1,"a":[true,false]}"#
        let (jKind, _, _) = SmartClassifier.classify(text: compactJSON)
        XCTAssertEqual(jKind, .code)
        let pretty = SmartTransforms.prettyJSON(compactJSON)
        XCTAssertNotNil(pretty)
        XCTAssertTrue(pretty!.contains("\n"))
        XCTAssertNil(SmartTransforms.prettyJSON("not valid json {"))

        let (cliKind, _, _) = SmartClassifier.classify(text: "git status --short")
        XCTAssertEqual(cliKind, .code)

        let (txtKind, _, _) = SmartClassifier.classify(text: "Pick up groceries after picking up the MacBook")
        XCTAssertEqual(txtKind, .text)
    }

    // MARK: - 3. SQLite WAL Persistence, Deduplication & 1,000-Clip Stress Search Benchmark

    func testSQLiteRoundTripAndThousandClipSearchPerformance() throws {
        let tmpDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("tuckme-test-\(UUID().uuidString).sqlite")
        defer {
            try? FileManager.default.removeItem(at: tmpDB)
            try? FileManager.default.removeItem(atPath: tmpDB.path + "-wal")
            try? FileManager.default.removeItem(atPath: tmpDB.path + "-shm")
        }

        let db = ClipDatabase(path: tmpDB.path)
        let now = Date()
        var batch: [ClipItem] = []
        batch.reserveCapacity(1000)

        for i in 0..<1000 {
            let text = i == 777
                ? "NeedleInAHaystack quantum optical glass refraction"
                : "Sample clip entry #\(i) with swift macOS 27 spatial design details"
            let item = ClipItem(
                id: UUID(),
                kind: i % 5 == 0 ? .code : .text,
                createdAt: now.addingTimeInterval(Double(-i)),
                updatedAt: now.addingTimeInterval(Double(-i)),
                contentHash: SmartTransforms.sha256(Data(text.utf8)),
                title: "Clip \(i)",
                text: text,
                rtfData: i == 0 ? Data("{\\rtf1 hi}".utf8) : nil,
                ocrText: i == 42 ? "Hidden screenshot OCR invoice #99421" : nil,
                imageFilename: nil,
                filePaths: i == 1 ? ["/tmp/demo.png"] : [],
                sourceAppName: "Xcode",
                sourceBundleID: "com.apple.dt.Xcode",
                colorHex: nil,
                isPinned: i < 3,
                isSecret: false,
                secretExpiresAt: nil,
                byteSize: Int64(text.utf8.count)
            )
            batch.append(item)
        }

        let tInsert = CFAbsoluteTimeGetCurrent()
        db.upsertBatch(batch)
        db.flush()
        let insertMs = (CFAbsoluteTimeGetCurrent() - tInsert) * 1000.0

        let loaded = db.loadAll(limit: 1200)
        XCTAssertEqual(loaded.count, 1000, "All 1,000 items must persist cleanly")
        XCTAssertTrue(loaded[0].isPinned && loaded[1].isPinned && loaded[2].isPinned, "Pinned items sort first")

        // Verify OCR & text search speed across all 1,000 items
        let tSearch = CFAbsoluteTimeGetCurrent()
        let textHits = loaded.filter { $0.matchesSearch("needleinaHaystack".lowercased()) }
        let ocrHits = loaded.filter { $0.matchesSearch("99421") }
        let searchMs = (CFAbsoluteTimeGetCurrent() - tSearch) * 1000.0

        XCTAssertEqual(textHits.count, 1)
        XCTAssertEqual(ocrHits.count, 1)
        XCTAssertLessThan(insertMs, 1500.0, "1,000-row batched WAL insert should finish well under 1.5s")
        XCTAssertLessThan(searchMs, 40.0, "Searching 1,000 clips (including OCR) must stay ultra-fast")

        // Verify batch deletion
        let idsToDelete = Array(loaded.suffix(250).map(\.id))
        db.deleteBatch(ids: idsToDelete)
        db.flush()
        XCTAssertEqual(db.loadAll(limit: 1200).count, 750)
    }

    // MARK: - 4. 2D Scrolling Stitcher Proof (With Sticky Header + Sticky Footer + Duplicate & Upward Frame Rejection!)

    func testScrollingStitcherWithStickyHeaderAndFooter() throws {
        // Synthesize a high-contrast 480x1600 scrollable virtual document with distinct bands
        let docW = 480
        let docH = 1600
        let viewH = 440
        let stickyHeaderH = 60
        let stickyFooterH = 44

        let masterDoc = makeSyntheticDocument(width: docW, height: docH)
        let stitcher = LiveVerticalStitcher()

        func renderViewport(scrollY: Int) -> CGImage {
            let cs = CGColorSpaceCreateDeviceRGB()
            let ctx = CGContext(data: nil, width: docW, height: viewH, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            // Draw scrolled slice of master document
            if let slice = masterDoc.cropping(to: CGRect(x: 0, y: scrollY, width: docW, height: viewH)) {
                ctx.draw(slice, in: CGRect(x: 0, y: 0, width: docW, height: viewH))
            }
            // Paint fixed sticky header (top in CGImage coords = top of CGContext y = viewH - stickyHeaderH)
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.16, blue: 0.24, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: viewH - stickyHeaderH, width: docW, height: stickyHeaderH))
            ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.95, blue: 0.98, alpha: 1.0))
            ctx.fill(CGRect(x: 24, y: viewH - 36, width: 140, height: 12))

            // Paint fixed sticky footer (bottom of CGContext y = 0..stickyFooterH)
            ctx.setFillColor(CGColor(srgbRed: 0.14, green: 0.14, blue: 0.18, alpha: 1.0))
            ctx.fill(CGRect(x: 0, y: 0, width: docW, height: stickyFooterH))
            return ctx.makeImage()!
        }

        // Frame 1 (y = 0)
        let r1 = stitcher.addFirstFrame(renderViewport(scrollY: 0))
        XCTAssertTrue(r1.didAppend)
        XCTAssertEqual(r1.totalHeight, viewH)

        // Frame 2: Duplicate stationary frame (must be skipped!)
        let dup = stitcher.tryAppend(renderViewport(scrollY: 0), buildPreview: false)
        XCTAssertFalse(dup.didAppend, "Stationary duplicate frame must not append")

        // Frame 3: Scroll down +140px
        let t0 = CFAbsoluteTimeGetCurrent()
        let r3 = stitcher.tryAppend(renderViewport(scrollY: 140), buildPreview: false)
        let stitchMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        XCTAssertTrue(r3.didAppend, "Expected +140px scroll to stitch")
        XCTAssertLessThanOrEqual(abs(r3.shiftPx - 140), 6, "Expected shift near 140px, got \(r3.shiftPx)")
        XCTAssertGreaterThan(stitcher.detectedStickyTopPx, 40, "Must detect sticky top header")
        XCTAssertGreaterThan(stitcher.detectedStickyBottomPx, 28, "Must detect sticky bottom footer")
        XCTAssertLessThan(stitchMs, 80.0, "Single 2D stitch step should be fast")

        // Frame 4: Accidental scroll UP back to y = 60 (must be rejected!)
        let up = stitcher.tryAppend(renderViewport(scrollY: 60), buildPreview: false)
        XCTAssertFalse(up.didAppend, "Upward scroll must be ignored cleanly")

        // Frame 5 & 6: Scroll further down (+160px -> y=300, +180px -> y=480)
        let r5 = stitcher.tryAppend(renderViewport(scrollY: 300), buildPreview: false)
        XCTAssertTrue(r5.didAppend)
        XCTAssertLessThanOrEqual(abs(r5.shiftPx - 160), 6, "Expected shift near 160px, got \(r5.shiftPx)")

        let r6 = stitcher.tryAppend(renderViewport(scrollY: 480), buildPreview: false)
        XCTAssertTrue(r6.didAppend)
        XCTAssertLessThanOrEqual(abs(r6.shiftPx - 180), 6, "Expected shift near 180px, got \(r6.shiftPx)")

        // Ground truth final height = viewH + 140 + 160 + 180 = 920px!
        let finalImg = try XCTUnwrap(stitcher.renderFinalImage())
        XCTAssertEqual(finalImg.width, docW)
        XCTAssertLessThanOrEqual(abs(finalImg.height - 920), 14, "Final stitched height should match 920px ±14px (got \(finalImg.height))")
    }

    private func makeSyntheticDocument(width: Int, height: Int) -> CGImage {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        // Draw unique deterministic non-repeating content bars every 26px so every band has distinct 2D texture
        for row in stride(from: 0, to: height, by: 26) {
            let seed = (row * 2654435761) & 0xFFFF
            let barW = CGFloat(90 + (seed % 260))
            let barX = CGFloat(30 + ((seed / 7) % 110))
            let gray = CGFloat(0.15 + Double(seed % 50) / 100.0)
            ctx.setFillColor(CGColor(srgbRed: gray, green: gray * 0.9, blue: min(1.0, gray + 0.15), alpha: 1))
            ctx.fill(CGRect(x: barX, y: CGFloat(row), width: barW, height: 14))
        }
        return ctx.makeImage()!
    }

    // MARK: - 5. Wiggle Analyzer Tests (Deliberate Shake vs Zero False Positives)

    func testWiggleAnalyzerTriggersOnDeliberateShakeAndIgnoresNormalMotion() {
        let analyzer = WiggleAnalyzer()

        // 1. Straight horizontal swipe (0 reversals) -> must NOT trigger
        var triggered = false
        for i in 0..<12 {
            if analyzer.ingest(.init(x: CGFloat(100 + i * 25), y: 400, timestamp: 1.0 + Double(i) * 0.02, isDragging: false), sensitivity: 0.55) {
                triggered = true
            }
        }
        XCTAssertFalse(triggered, "Straight swipe must never trigger wiggle")

        // 2. Diagonal / vertical scribble (totalY dominates) -> must NOT trigger
        analyzer.reset()
        let diagPoints: [(CGFloat, CGFloat)] = [(200, 200), (245, 290), (200, 380), (245, 470), (200, 560), (245, 650)]
        for (i, pt) in diagPoints.enumerated() {
            if analyzer.ingest(.init(x: pt.0, y: pt.1, timestamp: 3.0 + Double(i) * 0.04, isDragging: false), sensitivity: 0.55) {
                triggered = true
            }
        }
        XCTAssertFalse(triggered, "Vertical/diagonal motion must never trigger wiggle")

        // 3. Deliberate horizontal wiggle (left-right-left-right >= 50pt strokes inside 350ms) -> MUST trigger!
        analyzer.reset()
        let shakeXs: [CGFloat] = [500, 535, 570, 530, 490, 535, 580, 530, 485]
        var hitAt = -1
        for (i, x) in shakeXs.enumerated() {
            if analyzer.ingest(.init(x: x, y: 500 + CGFloat(i % 2) * 3, timestamp: 6.0 + Double(i) * 0.035, isDragging: true), sensitivity: 0.55) {
                hitAt = i
                break
            }
        }
        XCTAssertNotEqual(hitAt, -1, "Deliberate horizontal wiggle must trigger")

        // 4. Immediate follow-up inside cooldown (1.35s) -> must NOT double-trigger!
        var doubleHit = false
        for (i, x) in shakeXs.enumerated() {
            if analyzer.ingest(.init(x: x, y: 500, timestamp: 6.4 + Double(i) * 0.03, isDragging: true), sensitivity: 0.55) {
                doubleHit = true
            }
        }
        XCTAssertFalse(doubleHit, "Cooldown must prevent double-triggers")
    }

    // MARK: - 6. CloudKit Schema Mapping, Secret Exclusion & SQLite Sync Metadata Tests

    func testCloudKitSyncSchemaPrivacyAndRoundTrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("tuckme-ck-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let now = Date()

        // 1. Secret clips MUST NEVER sync to CloudKit!
        let secretClip = ClipItem(
            id: UUID(), kind: .text, createdAt: now, updatedAt: now,
            contentHash: "sec-hash", title: "Protected Secret", text: "sk-" + "proj-supersecret12345678901234",
            rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
            sourceAppName: "Terminal", sourceBundleID: "com.apple.Terminal", colorHex: nil,
            isPinned: false, isSecret: true, secretExpiresAt: now.addingTimeInterval(60), byteSize: 32,
            originDeviceName: "MacBook Pro", originPlatform: "mac"
        )
        XCTAssertFalse(TuckCloudSchema.shouldSync(secretClip, includeImages: true), "Secrets must never leave the device")

        // 2. Local file path clips must stay local!
        let fileClip = ClipItem(
            id: UUID(), kind: .file, createdAt: now, updatedAt: now,
            contentHash: "file-hash", title: "report.pdf", text: nil,
            rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: ["/Users/joe/report.pdf"],
            sourceAppName: "Finder", sourceBundleID: "com.apple.finder", colorHex: nil,
            isPinned: false, isSecret: false, secretExpiresAt: nil, byteSize: 24,
            originDeviceName: "MacBook Pro", originPlatform: "mac"
        )
        XCTAssertFalse(TuckCloudSchema.shouldSync(fileClip, includeImages: true), "Local file paths must not sync")

        // 3. Normal text / link / image clips MUST round-trip cleanly via CKRecord with origin device metadata!
        let imgFile = "sample-\(UUID().uuidString).png"
        let imgBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01, 0x02, 0x03])
        try imgBytes.write(to: tmpDir.appendingPathComponent(imgFile))

        let imgClip = ClipItem(
            id: UUID(), kind: .image, createdAt: now, updatedAt: now,
            contentHash: SmartTransforms.sha256(imgBytes), title: "Screenshot", text: nil,
            rtfData: nil, ocrText: "Invoice #88412", imageFilename: imgFile, filePaths: [],
            sourceAppName: "Tuck Me", sourceBundleID: "com.joewilson.tuckme", colorHex: nil,
            isPinned: true, isSecret: false, secretExpiresAt: nil, byteSize: Int64(imgBytes.count),
            originDeviceName: "Joe's MacBook Pro", originPlatform: "mac"
        )
        XCTAssertTrue(TuckCloudSchema.shouldSync(imgClip, includeImages: true))
        XCTAssertFalse(TuckCloudSchema.shouldSync(imgClip, includeImages: false))

        let record = CKRecord(recordType: TuckCloudSchema.recordType, recordID: TuckCloudSchema.recordID(for: imgClip.id))
        _ = TuckCloudSchema.populateRecord(record, from: imgClip, mediaDir: tmpDir)

        let receiveDir = tmpDir.appendingPathComponent("received", isDirectory: true)
        let decoded = try XCTUnwrap(TuckCloudSchema.makeClipItem(from: record, mediaDir: receiveDir))
        XCTAssertEqual(decoded.id, imgClip.id)
        XCTAssertEqual(decoded.kind, .image)
        XCTAssertEqual(decoded.ocrText, "Invoice #88412")
        XCTAssertTrue(decoded.isPinned)
        XCTAssertEqual(decoded.originDeviceName, "Joe's MacBook Pro")
        XCTAssertEqual(decoded.originPlatform, "mac")
        XCTAssertEqual(decoded.imageFilename, imgFile)
        XCTAssertEqual(try Data(contentsOf: receiveDir.appendingPathComponent(imgFile)), imgBytes)

        // 4. SQLite v2 columns & sync_meta blob persistence round-trip
        let db = ClipDatabase(path: tmpDir.appendingPathComponent("sync.sqlite").path)
        db.upsertAndWait(decoded)
        let loaded = try XCTUnwrap(db.load(id: decoded.id))
        XCTAssertEqual(loaded.originDeviceName, "Joe's MacBook Pro")
        XCTAssertEqual(loaded.originPlatform, "mac")
        let tokenData = Data("ck-state-blob-123".utf8)
        db.saveSyncBlob(key: "ck_sync_engine_state_v1", data: tokenData)
        XCTAssertEqual(db.loadSyncBlob(key: "ck_sync_engine_state_v1"), tokenData)
        db.saveSyncBlob(key: "ck_sync_engine_state_v1", data: nil)
        XCTAssertNil(db.loadSyncBlob(key: "ck_sync_engine_state_v1"))
    }
}
