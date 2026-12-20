import AppKit

/// The icons Stache can wear in the Dock.
///
/// This folder is built into two things: the app, which offers the choice in
/// Settings, and its Dock tile plug-in, which keeps the choice on the Dock
/// while the app is closed. Each has its own copy of the pictures.
///
/// The pictures are drawn by `python3 scripts/app-icon.py choices`.
nonisolated enum MacAppIcon: String, CaseIterable, Identifiable, Sendable {
    case classic
    case forest
    case ember
    case violet

    /// The app's own icon, the one Finder shows.
    static let standard = MacAppIcon.classic

    var id: String { rawValue }

    var name: String {
        switch self {
        case .classic: "Classic"
        case .forest: "Forest"
        case .ember: "Ember"
        case .violet: "Violet"
        }
    }

    /// The picture's file in the bundle, or nil for the app's own icon, which
    /// the app and the Dock have already.
    var resourceName: String? {
        self == Self.standard ? nil : "DockIcon-\(name)"
    }

    /// The picture, from `bundle`. Nil for the app's own icon.
    func image(in bundle: Bundle) -> NSImage? {
        guard let resourceName else { return nil }
        return bundle.image(forResource: resourceName)
    }
}

/// What the app and the plug-in say to each other. They're two programs (the
/// Dock runs the plug-in), so they talk through notifications that carry
/// nothing but an icon's name.
nonisolated enum DockIconMessages {
    /// From the app, when an icon is chosen and each time it starts. The
    /// notification's object is the icon's `rawValue`.
    static let chosen = Notification.Name("com.joeyscarim.stache.dockIcon.chosen")

    /// From the plug-in, when the Dock loads it, so that an app that's
    /// already open says which icon it has.
    static let asked = Notification.Name("com.joeyscarim.stache.dockIcon.asked")
}
