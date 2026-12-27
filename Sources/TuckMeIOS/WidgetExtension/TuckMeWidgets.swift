import WidgetKit
import SwiftUI
import AppIntents
import TuckMeCore

// MARK: - Timeline Provider Reading Shared App Group SQLite DB

struct TuckShelfEntry: TimelineEntry {
    let date: Date
    let clips: [ClipItem]
}

struct TuckShelfProvider: TimelineProvider {
    func placeholder(in context: Context) -> TuckShelfEntry {
        TuckShelfEntry(date: .now, clips: Self.sampleClips)
    }

    func getSnapshot(in context: Context, completion: @escaping (TuckShelfEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TuckShelfEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now.addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> TuckShelfEntry {
        let db = ClipDatabase()
        let all = db.loadAll(limit: 12).filter { !$0.isSecret }
        return TuckShelfEntry(date: .now, clips: all)
    }

    private static var sampleClips: [ClipItem] {
        let now = Date()
        return [
            ClipItem(
                id: UUID(), kind: .text, createdAt: now, updatedAt: now,
                contentHash: "w1", title: "Synced from MacBook Pro",
                text: "Copy anything on your Mac and tap here on iPhone.",
                rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Notes", sourceBundleID: nil, colorHex: nil,
                isPinned: true, isSecret: false, secretExpiresAt: nil, byteSize: 48,
                originDeviceName: "MacBook Pro", originPlatform: "mac"
            ),
            ClipItem(
                id: UUID(), kind: .link, createdAt: now, updatedAt: now,
                contentHash: "w2", title: "tuckme.joewilson.ai",
                text: "https://tuckme.joewilson.ai",
                rtfData: nil, ocrText: nil, imageFilename: nil, filePaths: [],
                sourceAppName: "Safari", sourceBundleID: nil, colorHex: nil,
                isPinned: false, isSecret: false, secretExpiresAt: nil, byteSize: 27,
                originDeviceName: "MacBook Pro", originPlatform: "mac"
            )
        ]
    }
}

// MARK: - Home Screen & Lock Screen Widget View

struct TuckShelfWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TuckShelfEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "paperclip")
                    .font(.system(size: 20, weight: .bold))
            }
            .widgetURL(URL(string: "tuckme://sync"))

        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 10, weight: .bold))
                    Text("TUCK ME")
                        .font(.system(size: 10, weight: .bold))
                    Spacer()
                }
                if let first = entry.clips.first {
                    Text(first.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(2)
                } else {
                    Text("Tap to open synced clips")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
            .widgetURL(entry.clips.first.flatMap { URL(string: "tuckme://clip/\($0.id.uuidString)") } ?? URL(string: "tuckme://sync"))

        case .systemSmall:
            smallHomeWidget

        default:
            mediumHomeWidget
        }
    }

    private var smallHomeWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "paperclip")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(hex: "#38BDF8"))
                Text("Tuck Me")
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                Image(systemName: "icloud.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(hex: "#38BDF8").opacity(0.85))
            }

            if let first = entry.clips.first {
                Text(first.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                HStack(spacing: 4) {
                    if let sym = first.originSymbol {
                        Image(systemName: sym)
                            .font(.system(size: 9.5))
                    }
                    Text(first.originDeviceName ?? first.kind.label)
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(first.relativeTime)
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
            } else {
                Spacer()
                Text("Tap to tuck or sync from Mac")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(2)
        .widgetURL(entry.clips.first.flatMap { URL(string: "tuckme://clip/\($0.id.uuidString)") } ?? URL(string: "tuckme://sync"))
    }

    private var mediumHomeWidget: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(hex: "#38BDF8"))
                    Text("Tuck Me")
                        .font(.system(size: 13.5, weight: .bold))
                }
                Spacer()
                Label("Mac & iPhone", systemImage: "icloud.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "#38BDF8"))
            }

            if entry.clips.isEmpty {
                Spacer()
                Text("Copy on any Mac or tuck from iPhone — your latest clips appear here automatically.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(spacing: 6) {
                    ForEach(entry.clips.prefix(3)) { clip in
                        Link(destination: URL(string: "tuckme://clip/\(clip.id.uuidString)")!) {
                            HStack(spacing: 8) {
                                Image(systemName: clip.isPinned ? "pin.fill" : clip.kind.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color(hex: "#38BDF8"))
                                    .frame(width: 20)
                                Text(clip.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                if let sym = clip.originSymbol {
                                    Image(systemName: sym)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                Text(clip.relativeTime)
                                    .font(.system(size: 10.5, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                        }
                    }
                }
            }
        }
        .padding(2)
    }
}

struct TuckMeShelfWidget: Widget {
    let kind: String = "TuckMeShelfWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TuckShelfProvider()) { entry in
            TuckShelfWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Tuck Me Shelf")
        .description("Instant glance & 1-tap copy for clips synced from your Macs and iPhone.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

// MARK: - Control Center & Action Button Quick-Launch Control

struct OpenTuckMeControlIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Tuck Me"
    static var description = IntentDescription("Opens Tuck Me to access or tuck synced clips.")
    static var openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        return .result()
    }
}

struct TuckMeControlCenterButton: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.joewilson.tuckme.ControlOpen") {
            ControlWidgetButton(action: OpenTuckMeControlIntent()) {
                Label("Tuck Me", systemImage: "paperclip")
            }
        }
        .displayName("Open Tuck Me")
        .description("Jump straight to your synced Mac & iPhone clipboard shelf.")
    }
}

@main
struct TuckMeWidgetBundle: WidgetBundle {
    var body: some Widget {
        TuckMeShelfWidget()
        TuckMeControlCenterButton()
    }
}
