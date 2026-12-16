import AppKit
import SwiftUI

/// A color theme for the whole app: the accent used for buttons, selection, the
/// "Cleanable" part of the storage bar and other highlights. The same set as unibrow's.
enum AppTheme: String, CaseIterable, Identifiable {
    case classic
    case midnight
    case violet
    case forest
    case ember
    case rose
    case ocean
    case mono
    case paper

    static let storageKey = "appTheme"
    /// Blue, to match the app icon.
    static let `default` = AppTheme.classic

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: "Classic"
        case .midnight: "Midnight"
        case .violet: "Violet"
        case .forest: "Forest"
        case .ember: "Ember"
        case .rose: "Rose"
        case .ocean: "Ocean"
        case .mono: "Mono"
        case .paper: "Paper"
        }
    }

    var accent: Color {
        switch self {
        case .classic: Color(nsColor: .systemBlue)
        case .midnight: Color(hex: 0x7C8CFF)
        case .violet: Color(hex: 0xB07CFF)
        case .forest: Color(hex: 0x34C77B)
        case .ember: Color(hex: 0xFF8A3D)
        case .rose: Color(hex: 0xFF5C8A)
        case .ocean: Color(hex: 0x22B8CF)
        case .mono: .primary
        case .paper: Color(hex: 0xC2410C)
        }
    }

    /// The storage bar's "Purgeable" color, picked to stay distinct from the accent.
    var purgeable: Color {
        switch self {
        case .ocean: Color(hex: 0x9B8CF0).opacity(0.7)
        case .forest: Color(hex: 0x5AA8E8).opacity(0.7)
        case .mono: Color.secondary.opacity(0.35)
        default: Color.teal.opacity(0.6)
        }
    }
}

/// Light or dark mode for the app, chosen in Settings.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    static let storageKey = "appAppearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// Applied to every window, Settings included.
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Environment

extension EnvironmentValues {
    @Entry var appTheme = AppTheme.default
}

/// Applies the chosen theme and appearance to a scene's content.
struct ThemedScene: ViewModifier {
    @AppStorage(AppTheme.storageKey) private var themeID = AppTheme.default.rawValue
    @AppStorage(AppAppearance.storageKey) private var appearanceID = AppAppearance.system.rawValue

    private var theme: AppTheme { AppTheme(rawValue: themeID) ?? .default }

    func body(content: Content) -> some View {
        content
            .environment(\.appTheme, theme)
            .tint(theme.accent)
            .onChange(of: appearanceID, initial: true) {
                NSApp?.appearance = (AppAppearance(rawValue: appearanceID) ?? .system).nsAppearance
            }
    }
}

extension View {
    func themed() -> some View { modifier(ThemedScene()) }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
