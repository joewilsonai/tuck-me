import SwiftUI
import UIKit
import TuckMeCore

// MARK: - iOS 27 Liquid Glass Material & Tint Engine (Twin of macOS Tuck Me)

enum IOSGlassTheme: String, CaseIterable, Identifiable {
    case obsidian = "Obsidian"
    case airy = "Ultra-Airy"
    case adaptive = "System"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .obsidian: return "moon.stars.fill"
        case .airy: return "sparkles"
        case .adaptive: return "circle.lefthalf.filled"
        }
    }

    var subtitle: String {
        switch self {
        case .obsidian: return "Smoked nocturnal glass with prismatic specular rims"
        case .airy: return "Luminous daylight lensing with weightless refraction"
        case .adaptive: return "Follows iOS system appearance automatically"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .obsidian: return .dark
        case .airy: return .light
        case .adaptive: return nil
        }
    }
}

enum IOSGlassTintMode: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case none = "Clear"
    case custom = "Custom"
    var id: String { rawValue }
}

@MainActor
final class IOSPrefs: ObservableObject {
    static let shared = IOSPrefs()

    static let studioSwatches: [(name: String, hex: String)] = [
        ("Sapphire", "#38BDF8"),
        ("Indigo", "#818CF8"),
        ("Emerald", "#34D399"),
        ("Rose", "#FB7185"),
        ("Amber", "#FBBF24"),
        ("Violet", "#C084FC")
    ]

    @Published var glassTheme: IOSGlassTheme {
        didSet { TuckPaths.sharedDefaults.set(glassTheme.rawValue, forKey: "ios.glassTheme") }
    }
    @Published var tintMode: IOSGlassTintMode {
        didSet { TuckPaths.sharedDefaults.set(tintMode.rawValue, forKey: "ios.tintMode") }
    }
    @Published var tintHex: String {
        didSet { TuckPaths.sharedDefaults.set(tintHex, forKey: "ios.tintHex") }
    }
    @Published var tintIntensity: Double {
        didSet { TuckPaths.sharedDefaults.set(tintIntensity, forKey: "ios.tintIntensity") }
    }
    @Published var hapticsEnabled: Bool {
        didSet { TuckPaths.sharedDefaults.set(hapticsEnabled, forKey: "ios.hapticsEnabled") }
    }
    @Published var retentionDays: Int {
        didSet { TuckPaths.sharedDefaults.set(retentionDays, forKey: "ios.retentionDays") }
    }

    private init() {
        let d = TuckPaths.sharedDefaults
        glassTheme = IOSGlassTheme(rawValue: d.string(forKey: "ios.glassTheme") ?? "") ?? .obsidian
        tintMode = IOSGlassTintMode(rawValue: d.string(forKey: "ios.tintMode") ?? "") ?? .auto
        tintHex = d.string(forKey: "ios.tintHex") ?? "#38BDF8"
        tintIntensity = d.object(forKey: "ios.tintIntensity") as? Double ?? 0.24
        hapticsEnabled = d.object(forKey: "ios.hapticsEnabled") as? Bool ?? true
        retentionDays = d.object(forKey: "ios.retentionDays") as? Int ?? 30
    }

    var resolvedTintColor: Color? {
        switch tintMode {
        case .none: return nil
        case .auto: return Color(hex: "#38BDF8")
        case .custom: return Color(hex: tintHex)
        }
    }

    var accentColor: Color {
        resolvedTintColor ?? Color(hex: "#38BDF8")
    }

    func cardGlass(for colorScheme: ColorScheme, accentOverride: Color? = nil) -> Glass {
        let tint = accentOverride ?? resolvedTintColor
        let s = tintIntensity
        let isDark = (glassTheme == .obsidian) || (glassTheme == .adaptive && colorScheme == .dark)

        if let accentOverride {
            return .regular.tint(accentOverride.opacity(isDark ? 0.34 : 0.26)).interactive()
        }
        if isDark {
            if let tint {
                return .regular.tint(tint.opacity(s * 0.45)).interactive()
            }
            return .regular.tint(Color(red: 0.06, green: 0.09, blue: 0.17).opacity(0.68)).interactive()
        } else {
            if let tint {
                return .regular.tint(tint.opacity(s * 0.36)).interactive()
            }
            return .regular.interactive()
        }
    }

    func chromeGlass(for colorScheme: ColorScheme) -> Glass {
        let tint = resolvedTintColor
        let s = tintIntensity
        let isDark = (glassTheme == .obsidian) || (glassTheme == .adaptive && colorScheme == .dark)
        if isDark {
            if let tint {
                return .regular.tint(tint.opacity(s * 0.52)).interactive()
            }
            return .regular.interactive()
        } else {
            if let tint {
                return .regular.tint(tint.opacity(s * 0.40)).interactive()
            }
            return .regular.interactive()
        }
    }
}

// MARK: - Ambient Optical Spatial Canvas (Gives Liquid Glass True Depth & Specular Refraction)

struct SpatialAmbientBackdrop: View {
    @ObservedObject var prefs = IOSPrefs.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var isDark: Bool {
        (prefs.glassTheme == .obsidian) || (prefs.glassTheme == .adaptive && colorScheme == .dark)
    }

    var body: some View {
        let tint = prefs.accentColor
        ZStack {
            if isDark {
                LinearGradient(
                    colors: [
                        Color(red: 0.025, green: 0.035, blue: 0.075),
                        Color(red: 0.04, green: 0.055, blue: 0.11),
                        Color(red: 0.02, green: 0.03, blue: 0.065)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.94, green: 0.96, blue: 0.995),
                        Color(red: 0.90, green: 0.94, blue: 0.99),
                        Color(red: 0.96, green: 0.97, blue: 0.995)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }

            if !reduceTransparency {
                GeometryReader { geo in
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    tint.opacity(isDark ? 0.24 : 0.22),
                                    tint.opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: geo.size.width * 0.72
                            )
                        )
                        .frame(width: geo.size.width * 1.15, height: geo.size.width * 1.15)
                        .offset(x: -geo.size.width * 0.25, y: -geo.size.height * 0.18)

                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    Color.indigo.opacity(isDark ? 0.22 : 0.14),
                                    Color.purple.opacity(0.0)
                                ],
                                center: .center,
                                startRadius: 10,
                                endRadius: geo.size.width * 0.68
                            )
                        )
                        .frame(width: geo.size.width * 1.05, height: geo.size.width * 1.05)
                        .offset(x: geo.size.width * 0.32, y: geo.size.height * 0.56)
                }
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Synchronized iOS Haptics

enum IOSHaptics {
    @MainActor
    static func light() {
        guard IOSPrefs.shared.hapticsEnabled else { return }
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    @MainActor
    static func medium() {
        guard IOSPrefs.shared.hapticsEnabled else { return }
        let gen = UIImpactFeedbackGenerator(style: .medium)
        gen.impactOccurred()
    }

    @MainActor
    static func success() {
        guard IOSPrefs.shared.hapticsEnabled else { return }
        let gen = UINotificationFeedbackGenerator()
        gen.notificationOccurred(.success)
    }

    @MainActor
    static func selection() {
        guard IOSPrefs.shared.hapticsEnabled else { return }
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }
}
