import SwiftUI
import UIKit
import TuckMeCore

struct ClipDetailSheet: View {
    let item: ClipItem

    @ObservedObject var store = IOSClipStore.shared
    @ObservedObject var prefs = IOSPrefs.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var draftText: String = ""
    @State private var isEditing = false

    private var liveItem: ClipItem {
        store.items.first(where: { $0.id == item.id }) ?? item
    }

    var body: some View {
        NavigationStack {
            ZStack {
                SpatialAmbientBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        metadataStrip

                        if liveItem.kind == .image {
                            imageDetailSection
                        } else if liveItem.kind == .color {
                            colorDetailSection
                        } else {
                            textDetailSection
                        }

                        quickActionBar
                    }
                    .padding(16)
                }
            }
            .navigationTitle(liveItem.kind.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") {
                        commitEditIfNeeded()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if !liveItem.isSecret {
                            Button {
                                store.togglePin(id: liveItem.id)
                            } label: {
                                Image(systemName: liveItem.isPinned ? "pin.fill" : "pin")
                            }
                        }

                        if let shareItem = shareablePayload {
                            ShareLink(item: shareItem) {
                                Image(systemName: "square.and.arrow.up")
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            draftText = liveItem.text ?? ""
            if liveItem.kind == .note && draftText.isEmpty {
                isEditing = true
            }
        }
    }

    private var metadataStrip: some View {
        HStack(spacing: 8) {
            if let sym = liveItem.originSymbol, let dev = liveItem.originDeviceName {
                Label(dev, systemImage: sym)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(prefs.accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(prefs.accentColor.opacity(0.15)))
            }
            if let app = liveItem.sourceAppName, !app.isEmpty {
                Text(app)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(liveItem.updatedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var imageDetailSection: some View {
        if let url = liveItem.imageURL, let img = UIImage(contentsOfFile: url.path) {
            Image(uiImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                )
        }

        if let ocr = liveItem.ocrText, !ocr.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Recognized Text (Vision OCR)", systemImage: "text.viewfinder")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(prefs.accentColor)
                    Spacer()
                    Button("Copy OCR") {
                        store.copyToClipboard(liveItem, overrideText: ocr, label: "OCR Text Copied")
                    }
                    .font(.system(size: 12, weight: .bold))
                }

                Text(ocr)
                    .font(.system(size: 14))
                    .textSelection(.enabled)
            }
            .padding(14)
            .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var colorDetailSection: some View {
        let hex = liveItem.colorHex ?? "#38BDF8"
        return VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color(hex: hex))
                .frame(height: 150)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.45), lineWidth: 1.2)
                )
                .shadow(color: Color(hex: hex).opacity(0.45), radius: 18, y: 6)

            VStack(spacing: 8) {
                colorCopyRow(label: "HEX", value: hex)
                if let rgb = SmartTransforms.rgbString(from: hex) {
                    colorCopyRow(label: "RGB", value: rgb)
                }
                if let hsl = SmartTransforms.hslString(from: hex) {
                    colorCopyRow(label: "HSL", value: hsl)
                }
            }
        }
    }

    private func colorCopyRow(label: String, value: String) -> some View {
        Button {
            store.copyToClipboard(liveItem, overrideText: value, label: "\(label) Copied")
        } label: {
            HStack {
                Text(label)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .leading)
                Text(value)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
                Spacer()
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13))
                    .foregroundStyle(prefs.accentColor)
            }
            .padding(14)
            .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var textDetailSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !liveItem.isSecret {
                HStack {
                    Text(isEditing ? "Editing (syncs to Mac on save)" : "Clip Content")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(isEditing ? "Save" : "Edit") {
                        if isEditing {
                            commitEditIfNeeded()
                            isEditing = false
                        } else {
                            draftText = liveItem.text ?? ""
                            isEditing = true
                        }
                    }
                    .font(.system(size: 13, weight: .bold))
                }
            }

            if isEditing && !liveItem.isSecret {
                TextEditor(text: $draftText)
                    .font(liveItem.kind == .code ? .system(size: 14, design: .monospaced) : .system(size: 15.5))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 220)
                    .padding(12)
                    .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                Text(liveItem.displayPreviewText)
                    .font(liveItem.kind == .code ? .system(size: 13.5, design: .monospaced) : .system(size: 15.5))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var quickActionBar: some View {
        HStack(spacing: 10) {
            Button {
                commitEditIfNeeded()
                store.copyToClipboard(liveItem)
                dismiss()
            } label: {
                Label("Copy to Clipboard", systemImage: "doc.on.doc.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(prefs.accentColor.opacity(0.85)).interactive(), in: Capsule())

            Button(role: .destructive) {
                store.delete(id: liveItem.id)
                dismiss()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 48, height: 48)
            }
            .buttonStyle(.plain)
            .glassEffect(prefs.chromeGlass(for: colorScheme), in: Circle())
        }
        .padding(.top, 4)
    }

    private var shareablePayload: String? {
        if liveItem.isSecret { return nil }
        return liveItem.text ?? liveItem.ocrText ?? liveItem.colorHex
    }

    private func commitEditIfNeeded() {
        guard isEditing, !liveItem.isSecret else { return }
        if draftText != (liveItem.text ?? "") {
            store.updateText(id: liveItem.id, newText: draftText)
        }
    }
}
