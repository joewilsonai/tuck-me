import Foundation
import CloudKit
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import Security
#endif

// MARK: - CloudKit Sync Status & Record Mapper (100% Unit-Testable & Crash-Proof)

public enum CloudSyncStatus: Equatable, Sendable {
    case disabled
    case unavailable(String)
    case noAccount
    case idle
    case syncing
    case synced(Date)
    case error(String)

    public var label: String {
        switch self {
        case .disabled: return "Sync Off"
        case .unavailable: return "Local Only"
        case .noAccount: return "Sign in to iCloud"
        case .idle: return "iCloud Ready"
        case .syncing: return "Syncing…"
        case .synced(let date):
            let sec = Int(max(0, Date().timeIntervalSince(date)))
            if sec < 20 { return "Synced" }
            if sec < 60 { return "Synced \(sec)s ago" }
            let min = sec / 60
            if min < 60 { return "Synced \(min)m ago" }
            return "Synced \(min / 60)h ago"
        case .error: return "Sync Attention"
        }
    }

    public var symbol: String {
        switch self {
        case .disabled: return "icloud.slash"
        case .unavailable: return "internaldrive"
        case .noAccount: return "person.crop.circle.badge.exclamationmark"
        case .idle: return "icloud"
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .synced: return "checkmark.icloud.fill"
        case .error: return "exclamationmark.icloud"
        }
    }

    public var isHealthy: Bool {
        switch self {
        case .idle, .syncing, .synced: return true
        default: return false
        }
    }
}

public enum TuckCloudSchema {
    public static let containerIdentifier = TuckPaths.iCloudContainerID
    public static let zoneName = "TuckMeClipsZone"
    public static let zoneID = CKRecordZone.ID(zoneName: zoneName, ownerName: CKCurrentUserDefaultName)
    public static let recordType = "TuckClip"
    public static let maxImageAssetBytes = 15 * 1024 * 1024 // 15 MB per synced image
    public static let maxTextBytes = 750_000               // Keep well inside CloudKit 1 MB record payload cap

    /// Strictly excludes secrets (Auto-Secret Shield) and local filesystem path clips from ever leaving the device!
    public static func shouldSync(_ item: ClipItem, includeImages: Bool = true) -> Bool {
        if item.isSecret { return false }
        if item.kind == .file { return false }
        if item.kind == .image {
            guard includeImages else { return false }
            return item.imageFilename != nil
        }
        return true
    }

    public static func recordID(for clipID: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: clipID.uuidString, zoneID: zoneID)
    }

    public static func clipID(from recordID: CKRecord.ID) -> UUID? {
        UUID(uuidString: recordID.recordName)
    }

    public static func encodeSystemFields(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    public static func decodeRecord(fromSystemFields data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }

    /// Populates a CKRecord from a local ClipItem. Returns an optional temporary file URL that caller may clean up later if created.
    public static func populateRecord(_ record: CKRecord, from item: ClipItem, mediaDir: URL = TuckPaths.mediaDir) -> URL? {
        record["kind"] = item.kind.rawValue as CKRecordValue
        record["createdAt"] = item.createdAt as CKRecordValue
        record["updatedAt"] = item.updatedAt as CKRecordValue
        record["contentHash"] = item.contentHash as CKRecordValue
        record["title"] = String(item.title.prefix(240)) as CKRecordValue
        if let text = item.text {
            let trimmed = text.utf8.count > maxTextBytes ? String(text.prefix(maxTextBytes / 2)) : text
            record["textBody"] = trimmed as CKRecordValue
        } else {
            record["textBody"] = nil
        }
        if let ocr = item.ocrText, !ocr.isEmpty {
            record["ocrText"] = String(ocr.prefix(120_000)) as CKRecordValue
        } else {
            record["ocrText"] = nil
        }
        record["sourceApp"] = item.sourceAppName as CKRecordValue?
        record["sourceBundle"] = item.sourceBundleID as CKRecordValue?
        record["colorHex"] = item.colorHex as CKRecordValue?
        record["isPinned"] = (item.isPinned ? 1 : 0) as CKRecordValue
        record["byteSize"] = item.byteSize as CKRecordValue
        record["originDevice"] = (item.originDeviceName ?? DeviceIdentity.currentName) as CKRecordValue
        record["originPlatform"] = (item.originPlatform ?? DeviceIdentity.currentPlatform) as CKRecordValue

        var tempAssetURL: URL?
        if let fn = item.imageFilename, !fn.isEmpty {
            let localURL = mediaDir.appendingPathComponent(fn)
            if FileManager.default.fileExists(atPath: localURL.path) {
                if let assetURL = prepareImageAssetURL(from: localURL, clipID: item.id) {
                    record["imageAsset"] = CKAsset(fileURL: assetURL)
                    record["imageFilename"] = fn as CKRecordValue
                    if assetURL != localURL { tempAssetURL = assetURL }
                }
            }
        } else {
            record["imageAsset"] = nil
            record["imageFilename"] = nil
        }
        return tempAssetURL
    }

    public static func makeClipItem(from record: CKRecord, mediaDir: URL = TuckPaths.mediaDir) -> ClipItem? {
        guard let id = clipID(from: record.recordID),
              let kindRaw = record["kind"] as? String,
              let kind = ClipKind(rawValue: kindRaw) else {
            return nil
        }

        let createdAt = (record["createdAt"] as? Date) ?? record.creationDate ?? Date()
        let updatedAt = (record["updatedAt"] as? Date) ?? record.modificationDate ?? createdAt
        let contentHash = (record["contentHash"] as? String) ?? ""
        let title = (record["title"] as? String) ?? kind.label
        let textBody = record["textBody"] as? String
        let ocrText = record["ocrText"] as? String
        let sourceApp = record["sourceApp"] as? String
        let sourceBundle = record["sourceBundle"] as? String
        let colorHex = record["colorHex"] as? String
        let isPinned = ((record["isPinned"] as? Int64) ?? (record["isPinned"] as? Int).map(Int64.init) ?? 0) != 0
        var byteSize = (record["byteSize"] as? Int64) ?? Int64(textBody?.utf8.count ?? 0)
        let originDevice = record["originDevice"] as? String
        let originPlatform = record["originPlatform"] as? String

        var savedImageFilename: String? = record["imageFilename"] as? String
        if let asset = record["imageAsset"] as? CKAsset, let assetURL = asset.fileURL {
            let ext = (savedImageFilename as NSString?)?.pathExtension.isEmpty == false
                ? (savedImageFilename! as NSString).pathExtension
                : "png"
            let targetName = savedImageFilename?.isEmpty == false ? savedImageFilename! : "\(id.uuidString).\(ext)"
            let destURL = mediaDir.appendingPathComponent(targetName)
            try? FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
            if let data = try? Data(contentsOf: assetURL) {
                try? data.write(to: destURL, options: .atomic)
                savedImageFilename = targetName
                byteSize = Int64(data.count)
            }
        }

        return ClipItem(
            id: id,
            kind: kind,
            createdAt: createdAt,
            updatedAt: updatedAt,
            contentHash: contentHash,
            title: title,
            text: textBody,
            rtfData: nil,
            ocrText: ocrText,
            imageFilename: savedImageFilename,
            filePaths: [],
            sourceAppName: sourceApp,
            sourceBundleID: sourceBundle,
            colorHex: colorHex,
            isPinned: isPinned,
            isSecret: false,
            secretExpiresAt: nil,
            byteSize: byteSize,
            originDeviceName: originDevice,
            originPlatform: originPlatform
        )
    }

    /// Ensures image assets stay <= 15 MB so even giant 5K scrolling screenshots sync cleanly to iPhone.
    private static func prepareImageAssetURL(from sourceURL: URL, clipID: UUID) -> URL? {
        let size = (try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int) ?? 0
        if size > 0 && size <= maxImageAssetBytes {
            return sourceURL
        }
        guard let src = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3840
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let tmpURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("tuck-sync-\(clipID.uuidString).jpg")
        guard let dest = CGImageDestinationCreateWithURL(tmpURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: 0.84] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return tmpURL
    }
}

// MARK: - Crash-Proof Entitlement Inspector

public enum CloudEntitlementCheck {
    /// Checks whether the running process actually carries our CloudKit container entitlement so ad-hoc unsigned local builds never crash cloudd!
    public static var hasCloudKitEntitlement: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--demo-seed") || CommandLine.arguments.contains("--studio-demo") {
            return false
        }
        #endif
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let key = "com.apple.developer.icloud-container-identifiers" as CFString
        guard let val = SecTaskCopyValueForEntitlement(task, key, nil) else { return false }
        if let arr = val as? [String] {
            return arr.contains(TuckCloudSchema.containerIdentifier)
        }
        return false
        #elseif targetEnvironment(simulator)
        // Simulator only has active CloudKit when signed into an Apple Account AND built with entitlements
        return FileManager.default.ubiquityIdentityToken != nil
        #elseif os(iOS)
        return Bundle.main.bundleIdentifier?.hasPrefix("com.joewilson.tuckme") == true
        #else
        return false
        #endif
    }
}

// MARK: - Live Cross-Device CloudKit Sync Engine (`CKSyncEngine` Private DB)

@MainActor
public final class CloudSyncEngine: ObservableObject {
    public static let shared = CloudSyncEngine()

    @Published public private(set) var status: CloudSyncStatus = .idle
    @Published public private(set) var lastSyncedAt: Date?
    @Published public private(set) var syncedCount: Int = 0
    @Published public var isSyncEnabled: Bool {
        didSet {
            TuckPaths.sharedDefaults.set(isSyncEnabled, forKey: "tuckme.icloudSyncEnabled")
            if isSyncEnabled {
                Task { await startIfEligible() }
            } else {
                stopEngine()
                status = .disabled
            }
        }
    }
    @Published public var syncImagesEnabled: Bool {
        didSet {
            TuckPaths.sharedDefaults.set(syncImagesEnabled, forKey: "tuckme.icloudSyncImages")
        }
    }

    public var onRemoteUpsert: (@MainActor (ClipItem) -> Void)?
    public var onRemoteDelete: (@MainActor (UUID) -> Void)?

    private var db: ClipDatabase?
    private var container: CKContainer?
    private var engine: CKSyncEngine?
    private var delegateBridge: SyncDelegateBridge?
    private var hasStarted = false
    private let stateKey = "ck_sync_engine_state_v1"
    private let zoneCreatedKey = "ck_zone_created_v1"

    private init() {
        let d = TuckPaths.sharedDefaults
        self.isSyncEnabled = d.object(forKey: "tuckme.icloudSyncEnabled") as? Bool ?? true
        self.syncImagesEnabled = d.object(forKey: "tuckme.icloudSyncImages") as? Bool ?? true
        if !isSyncEnabled {
            status = .disabled
        }
    }

    public func configure(database: ClipDatabase) {
        self.db = database
        Task { await startIfEligible() }
    }

    public func startIfEligible() async {
        guard isSyncEnabled else {
            status = .disabled
            return
        }
        guard CloudEntitlementCheck.hasCloudKitEntitlement else {
            status = .unavailable("Sign with an Apple Developer iCloud profile to enable cross-device sync.")
            return
        }
        guard !hasStarted else {
            await fetchChangesNow()
            return
        }

        let ckContainer = CKContainer(identifier: TuckCloudSchema.containerIdentifier)
        self.container = ckContainer

        do {
            let acct = try await ckContainer.accountStatus()
            switch acct {
            case .available:
                break
            case .noAccount:
                status = .noAccount
                return
            case .restricted:
                status = .unavailable("iCloud is restricted on this device.")
                return
            case .couldNotDetermine, .temporarilyUnavailable:
                status = .error("iCloud temporarily unavailable — retrying automatically.")
                return
            @unknown default:
                status = .unavailable("iCloud account status unavailable.")
                return
            }
        } catch {
            status = .error(error.localizedDescription)
            return
        }

        let savedState: CKSyncEngine.State.Serialization? = db?.loadSyncBlob(key: stateKey).flatMap {
            try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0)
        }

        let bridge = SyncDelegateBridge(owner: self)
        self.delegateBridge = bridge

        let config = CKSyncEngine.Configuration(
            database: ckContainer.privateCloudDatabase,
            stateSerialization: savedState,
            delegate: bridge
        )
        let syncEngine = CKSyncEngine(config)
        self.engine = syncEngine
        self.hasStarted = true
        self.status = .syncing

        // Ensure custom zone exists and backfill existing local clips on first run!
        let isFirstBoot = (savedState == nil) || (db?.loadSyncBlob(key: zoneCreatedKey) == nil)
        if isFirstBoot {
            syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: TuckCloudSchema.zoneID))])
            db?.saveSyncBlob(key: zoneCreatedKey, data: Data([1]))
            enqueueInitialBackfill()
        }

        await fetchChangesNow()
    }

    private func stopEngine() {
        engine = nil
        delegateBridge = nil
        hasStarted = false
    }

    private func enqueueInitialBackfill() {
        guard let db, let engine else { return }
        let all = db.loadAll(limit: 160)
        let eligible = all.filter { TuckCloudSchema.shouldSync($0, includeImages: syncImagesEnabled) }
        guard !eligible.isEmpty else { return }
        let changes: [CKSyncEngine.PendingRecordZoneChange] = eligible.map {
            .saveRecord(TuckCloudSchema.recordID(for: $0.id))
        }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    public func enqueueSave(_ item: ClipItem) {
        guard isSyncEnabled, let engine else { return }
        guard TuckCloudSchema.shouldSync(item, includeImages: syncImagesEnabled) else { return }
        let rid = TuckCloudSchema.recordID(for: item.id)
        engine.state.add(pendingRecordZoneChanges: [.saveRecord(rid)])
    }

    public func enqueueDelete(id: UUID) {
        enqueueDelete(ids: [id])
    }

    public func enqueueDelete(ids: [UUID]) {
        guard isSyncEnabled, let engine, !ids.isEmpty else { return }
        let changes: [CKSyncEngine.PendingRecordZoneChange] = ids.map {
            .deleteRecord(TuckCloudSchema.recordID(for: $0))
        }
        for id in ids {
            db?.saveSyncBlob(key: systemFieldsKey(for: id), data: nil)
        }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    public func fetchChangesNow() async {
        guard isSyncEnabled else { return }
        if !hasStarted {
            await startIfEligible()
            return
        }
        guard let engine else { return }
        status = .syncing
        do {
            try await engine.fetchChanges()
            try await engine.sendChanges()
            let now = Date()
            lastSyncedAt = now
            status = .synced(now)
            refreshSyncedCount()
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    public func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) {
        guard isSyncEnabled, CKNotification(fromRemoteNotificationDictionary: userInfo) != nil else { return }
        Task { await fetchChangesNow() }
    }

    /// Lightweight one-shot push for iOS Share Extension so shared clips appear on your Mac in ~1 second even if the main iOS app isn't foregrounded!
    public static func pushSingleClipFromExtension(_ item: ClipItem, db: ClipDatabase) async {
        guard CloudEntitlementCheck.hasCloudKitEntitlement else { return }
        let syncOn = TuckPaths.sharedDefaults.object(forKey: "tuckme.icloudSyncEnabled") as? Bool ?? true
        let syncImg = TuckPaths.sharedDefaults.object(forKey: "tuckme.icloudSyncImages") as? Bool ?? true
        guard syncOn, TuckCloudSchema.shouldSync(item, includeImages: syncImg) else { return }

        let container = CKContainer(identifier: TuckCloudSchema.containerIdentifier)
        let privateDB = container.privateCloudDatabase
        do {
            let acct = try await container.accountStatus()
            guard acct == .available else { return }
            _ = try? await privateDB.save(CKRecordZone(zoneID: TuckCloudSchema.zoneID))
            let record = CKRecord(recordType: TuckCloudSchema.recordType, recordID: TuckCloudSchema.recordID(for: item.id))
            let tmp = TuckCloudSchema.populateRecord(record, from: item)
            defer { if let tmp { try? FileManager.default.removeItem(at: tmp) } }
            let saved = try await privateDB.save(record)
            db.saveSyncBlob(key: "ck_sys_\(item.id.uuidString)", data: TuckCloudSchema.encodeSystemFields(of: saved))
        } catch {
            // Main app's CKSyncEngine will cleanly sync on next wake if offline or throttled
        }
    }

    // MARK: - Internal Delegate Handlers

    fileprivate func systemFieldsKey(for id: UUID) -> String {
        "ck_sys_\(id.uuidString)"
    }

    fileprivate func handleSyncEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) {
        switch event {
        case .stateUpdate(let update):
            if let encoded = try? JSONEncoder().encode(update.stateSerialization) {
                db?.saveSyncBlob(key: stateKey, data: encoded)
            }

        case .accountChange(let change):
            switch change.changeType {
            case .signIn:
                status = .syncing
                enqueueInitialBackfill()
            case .signOut:
                db?.saveSyncBlob(key: stateKey, data: nil)
                db?.saveSyncBlob(key: zoneCreatedKey, data: nil)
                status = .noAccount
            case .switchAccounts:
                db?.saveSyncBlob(key: stateKey, data: nil)
                db?.saveSyncBlob(key: zoneCreatedKey, data: nil)
                status = .syncing
                enqueueInitialBackfill()
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let dbChanges):
            for del in dbChanges.deletions where del.zoneID == TuckCloudSchema.zoneID {
                db?.saveSyncBlob(key: zoneCreatedKey, data: nil)
            }

        case .fetchedRecordZoneChanges(let zoneChanges):
            for mod in zoneChanges.modifications {
                let record = mod.record
                guard record.recordType == TuckCloudSchema.recordType,
                      let remoteItem = TuckCloudSchema.makeClipItem(from: record) else {
                    continue
                }
                db?.saveSyncBlob(key: systemFieldsKey(for: remoteItem.id), data: TuckCloudSchema.encodeSystemFields(of: record))

                // Conflict check: keep newer updatedAt if local exists
                if let local = db?.load(id: remoteItem.id), local.updatedAt > remoteItem.updatedAt {
                    continue
                }
                // Content-hash dedup against another local UUID so copying the same clip on 2 Macs stays clean
                if let dup = db?.loadByContentHash(remoteItem.contentHash),
                   dup.id != remoteItem.id,
                   abs(dup.updatedAt.timeIntervalSince(remoteItem.updatedAt)) < 30 {
                    continue
                }
                db?.upsertAndWait(remoteItem)
                onRemoteUpsert?(remoteItem)
            }

            for del in zoneChanges.deletions {
                guard let id = TuckCloudSchema.clipID(from: del.recordID) else { continue }
                db?.saveSyncBlob(key: systemFieldsKey(for: id), data: nil)
                db?.deleteAndWait(id: id)
                onRemoteDelete?(id)
            }
            refreshSyncedCount()

        case .sentRecordZoneChanges(let sent):
            for saved in sent.savedRecords {
                if let id = TuckCloudSchema.clipID(from: saved.recordID) {
                    db?.saveSyncBlob(key: systemFieldsKey(for: id), data: TuckCloudSchema.encodeSystemFields(of: saved))
                }
            }
            for failed in sent.failedRecordSaves {
                let record = failed.record
                guard let id = TuckCloudSchema.clipID(from: record.recordID) else { continue }
                switch failed.error.code {
                case .serverRecordChanged:
                    if let serverRecord = failed.error.serverRecord {
                        db?.saveSyncBlob(key: systemFieldsKey(for: id), data: TuckCloudSchema.encodeSystemFields(of: serverRecord))
                        let serverUpdated = (serverRecord["updatedAt"] as? Date) ?? .distantPast
                        if let local = db?.load(id: id), local.updatedAt > serverUpdated {
                            syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                        } else if let remoteItem = TuckCloudSchema.makeClipItem(from: serverRecord) {
                            db?.upsertAndWait(remoteItem)
                            onRemoteUpsert?(remoteItem)
                        }
                    }
                case .zoneNotFound:
                    syncEngine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: TuckCloudSchema.zoneID))])
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                case .unknownItem:
                    db?.saveSyncBlob(key: systemFieldsKey(for: id), data: nil)
                    syncEngine.state.add(pendingRecordZoneChanges: [.saveRecord(record.recordID)])
                default:
                    break
                }
            }
            refreshSyncedCount()

        case .willFetchChanges, .willSendChanges:
            status = .syncing

        case .didFetchChanges, .didSendChanges:
            let now = Date()
            lastSyncedAt = now
            status = .synced(now)
            refreshSyncedCount()

        default:
            break
        }
    }

    fileprivate func buildNextBatch(context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let db else { return nil }
        let scope = context.options.scope
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { scope.contains($0) }
        guard !pending.isEmpty else { return nil }

        let includeImages = syncImagesEnabled
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            guard let id = TuckCloudSchema.clipID(from: recordID),
                  let item = db.load(id: id),
                  TuckCloudSchema.shouldSync(item, includeImages: includeImages) else {
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
                return nil
            }
            let record: CKRecord
            if let sysData = db.loadSyncBlob(key: "ck_sys_\(id.uuidString)"),
               let decoded = TuckCloudSchema.decodeRecord(fromSystemFields: sysData) {
                record = decoded
            } else {
                record = CKRecord(recordType: TuckCloudSchema.recordType, recordID: recordID)
            }
            _ = TuckCloudSchema.populateRecord(record, from: item)
            return record
        }
    }

    private func refreshSyncedCount() {
        guard let db else { return }
        syncedCount = db.loadAll(limit: 800).filter {
            TuckCloudSchema.shouldSync($0, includeImages: syncImagesEnabled)
        }.count
    }
}

private final class SyncDelegateBridge: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
    weak var owner: CloudSyncEngine?

    init(owner: CloudSyncEngine) {
        self.owner = owner
    }

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) {
        Task { @MainActor [weak owner] in
            owner?.handleSyncEvent(event, syncEngine: syncEngine)
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let owner else { return nil }
        return await owner.buildNextBatch(context: context, syncEngine: syncEngine)
    }
}
