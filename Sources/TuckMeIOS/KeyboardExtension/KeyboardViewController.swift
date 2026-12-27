import UIKit
import SwiftUI
import TuckMeCore

@objc(KeyboardViewController)
open class KeyboardViewController: UIInputViewController {
    private let viewModel = TuckKeyboardViewModel()
    private var hostingController: UIHostingController<TuckKeyboardRootView>?

    open override func viewDidLoad() {
        super.viewDidLoad()

        let rootView = TuckKeyboardRootView(
            viewModel: viewModel,
            needsGlobeKey: needsInputModeSwitchKey,
            onInsert: { [weak self] text in
                self?.textDocumentProxy.insertText(text)
            },
            onBackspace: { [weak self] in
                self?.textDocumentProxy.deleteBackward()
            },
            onReturn: { [weak self] in
                self?.textDocumentProxy.insertText("\n")
            },
            onSpace: { [weak self] in
                self?.textDocumentProxy.insertText(" ")
            },
            onNextKeyboard: { [weak self] in
                self?.advanceToNextInputMode()
            }
        )

        let host = UIHostingController(rootView: rootView)
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)

        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.heightAnchor.constraint(equalToConstant: 264)
        ])
        host.didMove(toParent: self)
        self.hostingController = host
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        viewModel.refresh(hasFullAccess: hasFullAccess)
    }
}

@MainActor
private final class TuckKeyboardViewModel: ObservableObject {
    enum KeyboardFilter: String, CaseIterable, Identifiable {
        case recent = "Recent"
        case pinned = "Pinned"
        case links = "Links"
        case code = "Code"
        var id: String { rawValue }
    }

    @Published var hasFullAccess: Bool = false
    @Published var clips: [ClipItem] = []
    @Published var activeFilter: KeyboardFilter = .recent
    @Published var insertedLabel: String?

    private var db: ClipDatabase?

    func refresh(hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
        guard hasFullAccess else {
            clips = []
            return
        }
        if db == nil {
            db = ClipDatabase()
        }
        let all = db?.loadAll(limit: 80) ?? []
        clips = all.filter { !$0.isSecret && ($0.text != nil || $0.ocrText != nil || $0.colorHex != nil) }
    }

    var filteredClips: [ClipItem] {
        switch activeFilter {
        case .recent: return clips
        case .pinned: return clips.filter(\.isPinned)
        case .links: return clips.filter { $0.kind == .link }
        case .code: return clips.filter { $0.kind == .code }
        }
    }

    func flashInserted(_ title: String) {
        insertedLabel = "Inserted: \(String(title.prefix(24)))"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.insertedLabel = nil
        }
    }
}

private struct TuckKeyboardRootView: View {
    @ObservedObject var viewModel: TuckKeyboardViewModel
    let needsGlobeKey: Bool
    let onInsert: (String) -> Void
    let onBackspace: () -> Void
    let onReturn: () -> Void
    let onSpace: () -> Void
    let onNextKeyboard: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 8) {
            // Top Utility & Filter Bar
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color(hex: "#38BDF8"))
                    if let flash = viewModel.insertedLabel {
                        Text(flash)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color(hex: "#38BDF8"))
                            .lineLimit(1)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(TuckKeyboardViewModel.KeyboardFilter.allCases) { f in
                                    let active = viewModel.activeFilter == f
                                    Button {
                                        viewModel.activeFilter = f
                                    } label: {
                                        Text(f.rawValue)
                                            .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .foregroundStyle(active ? Color.white : .primary)
                                            .background(
                                                Capsule().fill(active ? Color(hex: "#38BDF8") : Color.primary.opacity(0.08))
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                Button {
                    viewModel.refresh(hasFullAccess: viewModel.hasFullAccess)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            // Main Clip Deck Area
            if !viewModel.hasFullAccess {
                VStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color(hex: "#38BDF8"))
                    Text("Allow Full Access to Read Your Local Clips")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Open iOS Settings → Tuck Me → Keyboards → Allow Full Access. Zero keystroke logging — this keyboard only reads your local Tuck Me App Group.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.filteredClips.isEmpty {
                VStack(spacing: 4) {
                    Text("No clips in \(viewModel.activeFilter.rawValue) yet")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Copy on your Mac or tuck in the Tuck Me app.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 7) {
                        ForEach(viewModel.filteredClips.prefix(30)) { clip in
                            Button {
                                if let payload = clip.text ?? clip.ocrText ?? clip.colorHex {
                                    onInsert(payload)
                                    viewModel.flashInserted(clip.title)
                                }
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: clip.isPinned ? "pin.fill" : clip.kind.symbol)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Color(hex: "#38BDF8"))
                                        .frame(width: 24, height: 24)
                                        .background(Circle().fill(Color(hex: "#38BDF8").opacity(0.14)))

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(clip.displayPreviewText.replacingOccurrences(of: "\n", with: " "))
                                            .font(clip.kind == .code ? .system(size: 12, design: .monospaced) : .system(size: 13, weight: .medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)

                                        HStack(spacing: 5) {
                                            if let sym = clip.originSymbol, let dev = clip.originDeviceName {
                                                Image(systemName: sym)
                                                    .font(.system(size: 9))
                                                Text(dev)
                                                    .font(.system(size: 10, weight: .medium))
                                            }
                                            Text("· \(clip.relativeTime)")
                                                .font(.system(size: 10))
                                        }
                                        .foregroundStyle(.secondary)
                                    }

                                    Spacer(minLength: 4)

                                    Image(systemName: "arrow.up.left")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.85))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }

            // Bottom Standard Navigation Row (Apple App Store Guideline Compliant)
            HStack(spacing: 8) {
                if needsGlobeKey {
                    keyCap(width: 46, action: onNextKeyboard) {
                        Image(systemName: "globe")
                            .font(.system(size: 16, weight: .medium))
                    }
                } else {
                    keyCap(width: 56, action: onNextKeyboard) {
                        Text("ABC")
                            .font(.system(size: 13, weight: .semibold))
                    }
                }

                keyCap(width: nil, action: onSpace) {
                    Text("space")
                        .font(.system(size: 13.5, weight: .medium))
                }

                keyCap(width: 50, action: onBackspace) {
                    Image(systemName: "delete.left")
                        .font(.system(size: 15, weight: .medium))
                }

                keyCap(width: 68, accent: true, action: onReturn) {
                    Text("return")
                        .font(.system(size: 13.5, weight: .semibold))
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }

    private func keyCap<Label: View>(width: CGFloat?, accent: Bool = false, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(accent ? Color.white : .primary)
                .frame(maxWidth: width == nil ? .infinity : width, minHeight: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent ? Color(hex: "#38BDF8") : (colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.92)))
                )
                .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
        }
        .buttonStyle(.plain)
    }
}
