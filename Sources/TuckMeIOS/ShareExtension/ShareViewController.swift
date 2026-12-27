import UIKit
import SwiftUI
import UniformTypeIdentifiers
import Vision
import ImageIO
import WidgetKit
import TuckMeCore

@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private var hostingController: UIHostingController<ShareSheetCardView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        DeviceIdentity.cacheCurrentIOSDeviceInfo()
        beginIngest()
    }

    private func beginIngest() {
        let state = ShareSheetState()
        let rootView = ShareSheetCardView(state: state) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        self.hostingController = host

        Task { @MainActor in
            await processSharedItems(state: state)
        }
    }

    @MainActor
    private func processSharedItems(state: ShareSheetState) async {
        guard let inputItems = extensionContext?.inputItems as? [NSExtensionItem] else {
            state.phase = .failed("Nothing to tuck.")
            scheduleDismiss(after: 1.0)
            return
        }

        let providers = inputItems.flatMap { $0.attachments ?? [] }
        guard !providers.isEmpty else {
            state.phase = .failed("No supported content found.")
            scheduleDismiss(after: 1.0)
            return
        }

        let db = ClipDatabase()
        var savedItems: [ClipItem] = []

        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                if let item = await extractAndSaveImage(from: provider, db: db) {
                    savedItems.append(item)
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = await loadURL(from: provider), !url.isFileURL {
                    if let item = saveText(url.absoluteString, db: db) {
                        savedItems.append(item)
                    }
                } else if let text = await loadText(from: provider) {
                    if let item = saveText(text, db: db) {
                        savedItems.append(item)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                if let text = await loadText(from: provider) {
                    if let item = saveText(text, db: db) {
                        savedItems.append(item)
                    }
                }
            }
        }

        guard !savedItems.isEmpty else {
            state.phase = .failed("Couldn't read shared item.")
            scheduleDismiss(after: 1.1)
            return
        }

        TuckDarwinNotifier.postClipsChanged()
        WidgetCenter.shared.reloadAllTimelines()

        let preview = savedItems.first?.displayPreviewText ?? "Saved"
        let countLabel = savedItems.count == 1 ? "Tucked & Syncing to Mac" : "Tucked \(savedItems.count) Items"
        state.phase = .done(title: countLabel, preview: preview)

        // Best-effort fast CloudKit push (bounded at 1.4s so Share Sheet always dismisses snappily!)
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for item in savedItems {
                    await CloudSyncEngine.pushSingleClipFromExtension(item, db: db)
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
            }
            _ = await group.next()
            group.cancelAll()
        }

        scheduleDismiss(after: 0.45)
    }

    @MainActor
    private func scheduleDismiss(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }

    @MainActor
    private func saveText(_ raw: String, db: ClipDatabase) -> ClipItem? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let now = Date()
        let isSecret = SecretDetector.looksLikeSecret(raw)
        let (kind, hex, title) = isSecret ? (ClipKind.text, nil, "Protected Secret") : SmartClassifier.classify(text: raw)
        let item = ClipItem(
            id: UUID(), kind: kind, createdAt: now, updatedAt: now,
            contentHash: SmartTransforms.sha256(Data(raw.utf8)),
            title: title, text: raw, rtfData: nil, ocrText: nil,
            imageFilename: nil, filePaths: [],
            sourceAppName: "Share Sheet", sourceBundleID: nil,
            colorHex: hex, isPinned: false, isSecret: isSecret,
            secretExpiresAt: isSecret ? now.addingTimeInterval(60) : nil,
            byteSize: Int64(raw.utf8.count),
            originDeviceName: DeviceIdentity.liveName,
            originPlatform: DeviceIdentity.livePlatform
        )
        db.upsertAndWait(item)
        return item
    }

    @MainActor
    private func extractAndSaveImage(from provider: NSItemProvider, db: ClipDatabase) async -> ClipItem? {
        guard let imgData = await loadImageData(from: provider),
              let uiImage = UIImage(data: imgData) else { return nil }
        let pngData = uiImage.pngData() ?? imgData
        let now = Date()
        let id = UUID()
        let filename = "\(id.uuidString).png"
        let dst = TuckPaths.mediaDir.appendingPathComponent(filename)
        try? pngData.write(to: dst, options: .atomic)

        let ocrText = await quickOCR(url: dst)
        let item = ClipItem(
            id: id, kind: .image, createdAt: now, updatedAt: now,
            contentHash: SmartTransforms.sha256(pngData),
            title: "Shared Image", text: nil, rtfData: nil, ocrText: ocrText,
            imageFilename: filename, filePaths: [],
            sourceAppName: "Share Sheet", sourceBundleID: nil,
            colorHex: nil, isPinned: false, isSecret: false, secretExpiresAt: nil,
            byteSize: Int64(pngData.count),
            originDeviceName: DeviceIdentity.liveName,
            originPlatform: DeviceIdentity.livePlatform
        )
        db.upsertAndWait(item)
        return item
    }

    private func loadURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    cont.resume(returning: url)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8), let url = URL(string: str) {
                    cont.resume(returning: url)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadText(from provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                if let str = item as? String {
                    cont.resume(returning: str)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8) {
                    cont.resume(returning: str)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func loadImageData(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { cont in
            provider.loadItem(forTypeIdentifier: UTType.image.identifier, options: nil) { item, _ in
                if let url = item as? URL, let data = try? Data(contentsOf: url) {
                    cont.resume(returning: data)
                } else if let img = item as? UIImage, let data = img.pngData() {
                    cont.resume(returning: data)
                } else if let data = item as? Data {
                    cont.resume(returning: data)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
    }

    private func quickOCR(url: URL) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
                    cont.resume(returning: nil)
                    return
                }
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .fast
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                do {
                    try handler.perform([req])
                    let joined = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
                    cont.resume(returning: joined.isEmpty ? nil : joined)
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}

@MainActor
private final class ShareSheetState: ObservableObject {
    enum Phase {
        case saving
        case done(title: String, preview: String)
        case failed(String)
    }
    @Published var phase: Phase = .saving
}

private struct ShareSheetCardView: View {
    @ObservedObject var state: ShareSheetState
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(spacing: 14) {
                switch state.phase {
                case .saving:
                    ProgressView()
                        .controlSize(.large)
                    Text("Tucking to Tuck Me…")
                        .font(.system(size: 16, weight: .bold))
                case .done(let title, let preview):
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Color(hex: "#38BDF8"))
                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                    Text(preview.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                case .failed(let msg):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.orange)
                    Text(msg)
                        .font(.system(size: 15, weight: .semibold))
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: 300)
            .glassEffect(.regular.tint(Color(hex: "#38BDF8").opacity(0.22)), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .stroke(Color.white.opacity(0.32), lineWidth: 0.9)
            )
            .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
        }
    }
}
