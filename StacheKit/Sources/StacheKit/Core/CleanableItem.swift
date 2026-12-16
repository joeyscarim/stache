import Foundation

/// Something a cleaner found that can be removed: a folder, a group of files,
/// or a thing that a tool removes for us (a simulator, a runtime).
public struct CleanableItem: Identifiable, Sendable, Hashable {
    public let id: String
    /// The `CleanCategory.id` this item is listed under.
    public var categoryID: String
    public var title: String
    public var subtitle: String?
    /// SF Symbol name.
    public var symbol: String
    public var usage: DiskUsage
    public var lastUsed: Date?
    public var safety: Safety
    public var badges: [Badge]
    public var action: CleanAction
    /// When set, the item is shown but can't be selected, and this says why.
    public var disabledReason: String?
    /// A job to run rather than something to remove, like rebuilding the Launch Services
    /// database. Its `.command` action runs it. It frees no space and stays listed after it runs.
    public var isTask: Bool
    /// A newer version of the same thing is on disk too, like an older iOS device support
    /// folder or Gradle version. "Select Older Versions" picks these.
    public var isOlderVersion: Bool

    public init(
        id: String,
        categoryID: String,
        title: String,
        subtitle: String? = nil,
        symbol: String = "folder",
        usage: DiskUsage = .zero,
        lastUsed: Date? = nil,
        safety: Safety,
        badges: [Badge] = [],
        action: CleanAction,
        disabledReason: String? = nil,
        isTask: Bool = false,
        isOlderVersion: Bool = false
    ) {
        self.id = id
        self.categoryID = categoryID
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.usage = usage
        self.lastUsed = lastUsed
        self.safety = safety
        self.badges = badges
        self.action = action
        self.disabledReason = disabledReason
        self.isTask = isTask
        self.isOlderVersion = isOlderVersion
    }

    public var isSelectable: Bool { disabledReason == nil }

    /// The file or folder to reveal in Finder, if the item is one.
    public var revealURL: URL? {
        if case .files(let urls) = action { return urls.first }
        return nil
    }
}

/// What happens after an item is removed.
public enum Safety: String, Sendable, Hashable, CaseIterable, Comparable {
    /// Rebuilt automatically the next time it's needed (build products, caches).
    case rebuilds
    /// Downloaded or copied again when needed, which takes time (runtimes, device support).
    case redownloads
    /// Gone for good (archives, simulator data).
    case permanent

    public var label: String {
        switch self {
        case .rebuilds: "Rebuilds automatically"
        case .redownloads: "Downloads again when needed"
        case .permanent: "Can't be recovered"
        }
    }

    private var rank: Int {
        switch self {
        case .rebuilds: 0
        case .redownloads: 1
        case .permanent: 2
        }
    }

    public static func < (lhs: Safety, rhs: Safety) -> Bool { lhs.rank < rhs.rank }
}

/// A short tag shown next to an item, like "Project deleted" or "Unavailable".
public struct Badge: Sendable, Hashable {
    public enum Tone: Sendable, Hashable { case neutral, good, warning }

    public var text: String
    public var tone: Tone
    /// A longer explanation, shown as a tooltip.
    public var help: String?

    public init(_ text: String, tone: Tone = .neutral, help: String? = nil) {
        self.text = text
        self.tone = tone
        self.help = help
    }
}

/// How an item is removed.
public enum CleanAction: Sendable, Hashable {
    /// Move these files or folders to the Trash, or delete them, depending on the
    /// removal mode. Every path must be inside one of the cleaner's allowed roots.
    case files([URL])
    /// Run a tool that removes the item itself (like `xcrun simctl delete`).
    /// These ignore the removal mode: the tool deletes for good.
    case command(executable: String, arguments: [String])

    public var isCommand: Bool {
        if case .command = self { return true }
        return false
    }
}

/// A heading that groups a cleaner's items, like "Derived Data" or "Archives".
public struct CleanCategory: Identifiable, Sendable, Hashable {
    public let id: String
    public var title: String
    public var summary: String
    public var symbol: String
    /// False for things that aren't clutter, like installed apps on the Uninstaller page.
    /// Their size is shown on the page but left out of the cleanable totals.
    public var countsAsCleanable: Bool

    public init(id: String, title: String, summary: String, symbol: String, countsAsCleanable: Bool = true) {
        self.id = id
        self.title = title
        self.summary = summary
        self.symbol = symbol
        self.countsAsCleanable = countsAsCleanable
    }
}
