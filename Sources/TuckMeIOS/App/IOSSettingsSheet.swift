import SwiftUI
import UIKit
import TuckMeCore

struct IOSSettingsSheet: View {
    @ObservedObject var prefs = IOSPrefs.shared
    @ObservedObject var store = IOSClipStore.shared
    @ObservedObject var cloudSync = CloudSyncEngine.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            ZStack {
                SpatialAmbientBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        syncCard
                        glassStudioCard
                        extensionsGuideCard
                        storageCard
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Tuck Me")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    // MARK: - 1. iCloud Private Sync Card

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: cloudSync.status.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(cloudSync.status.isHealthy ? prefs.accentColor : Color.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("iCloud Sync · Mac & iPhone")
                        .font(.system(size: 15, weight: .bold))
                    Text(cloudSync.status.label)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Sync Now") {
                    IOSHaptics.light()
                    Task { await cloudSync.fetchChangesNow() }
                }
                .font(.system(size: 12.5, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(prefs.accentColor.opacity(0.18)))
                .foregroundStyle(prefs.accentColor)
                .disabled(!cloudSync.isSyncEnabled)
            }

            Divider()

            Toggle("Sync Clips via Private iCloud", isOn: $cloudSync.isSyncEnabled)
                .font(.system(size: 14.5, weight: .medium))

            Toggle("Sync Screenshots & Photos (≤15 MB)", isOn: $cloudSync.syncImagesEnabled)
                .font(.system(size: 14.5, weight: .medium))
                .disabled(!cloudSync.isSyncEnabled)

            Text("Zero third-party servers. Everything lives in your private Apple iCloud container. Passwords & detected secrets stay strictly on-device.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.20), lineWidth: 0.8))
    }

    // MARK: - 2. Liquid Glass Appearance Studio

    private var glassStudioCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Liquid Glass Studio")
                .font(.system(size: 15, weight: .bold))

            Picker("Glass Material", selection: $prefs.glassTheme) {
                ForEach(IOSGlassTheme.allCases) { t in
                    Text(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)

            Picker("Tint Mode", selection: $prefs.tintMode) {
                ForEach(IOSGlassTintMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 12) {
                ForEach(IOSPrefs.studioSwatches, id: \.hex) { swatch in
                    let isSelected = prefs.tintMode == .custom && prefs.tintHex.uppercased() == swatch.hex.uppercased()
                    Button {
                        IOSHaptics.selection()
                        prefs.tintMode = .custom
                        prefs.tintHex = swatch.hex
                    } label: {
                        Circle()
                            .fill(Color(hex: swatch.hex))
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .stroke(Color.white.opacity(isSelected ? 0.95 : 0.30), lineWidth: isSelected ? 2.5 : 0.8)
                            )
                            .scaleEffect(isSelected ? 1.14 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(swatch.name)
                }

                Spacer()

                ColorPicker("", selection: Binding(
                    get: { Color(hex: prefs.tintHex) },
                    set: { col in
                        prefs.tintMode = .custom
                        prefs.tintHex = UIColor(col).hexString
                    }
                ), supportsOpacity: false)
                .labelsHidden()
            }

            if prefs.tintMode != .none {
                HStack(spacing: 10) {
                    Text("Tint Strength")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $prefs.tintIntensity, in: 0.08...0.52)
                    Text("\(Int(round(prefs.tintIntensity * 100)))%")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
            }

            Toggle("Tactile Haptics", isOn: $prefs.hapticsEnabled)
                .font(.system(size: 14.5, weight: .medium))
        }
        .padding(16)
        .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.20), lineWidth: 0.8))
    }

    // MARK: - 3. iPhone Extensions (Keyboard, Share Sheet & Widgets)

    private var extensionsGuideCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Use Tuck Me Everywhere on iPhone")
                .font(.system(size: 15, weight: .bold))

            extensionRow(
                icon: "keyboard",
                title: "Tuck Me Keyboard",
                detail: "Paste any Mac clip directly inside Messages, Mail, Slack, or LinkedIn. Enable in Settings → Keyboards → Allow Full Access (reads local App Group only — zero keystroke logging)."
            )

            extensionRow(
                icon: "square.and.arrow.up",
                title: "Share Sheet — “Tuck to Tuck Me”",
                detail: "Tap Share on any Safari link, screenshot, photo, or text anywhere on iPhone to push it straight to your Mac’s edge shelf."
            )

            extensionRow(
                icon: "rectangle.grid.2x2",
                title: "Widgets & Control Center",
                detail: "Add Tuck Me to your Home Screen, Lock Screen, Control Center, or Action Button for instant 1-tap access."
            )

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Label("Open iOS Settings for Tuck Me Keyboard", systemImage: "gearshape.fill")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.tint(prefs.accentColor.opacity(0.82)).interactive(), in: Capsule())
        }
        .padding(16)
        .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.20), lineWidth: 0.8))
    }

    private func extensionRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(prefs.accentColor)
                .frame(width: 28, height: 28)
                .background(Circle().fill(prefs.accentColor.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 4. Storage & Maintenance

    private var storageCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(store.items.count) clips on this iPhone")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("v2.2.0 · Open-source MIT")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Clear Unpinned", role: .destructive) {
                store.clearUnpinned()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(16)
        .glassEffect(prefs.cardGlass(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.20), lineWidth: 0.8))
    }
}
