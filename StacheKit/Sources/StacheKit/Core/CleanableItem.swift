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
    /// Items with the same group are listed together under one row that opens to show
    /// them, like each npx package under "npx packages".
    public var group: ItemGroup?
    /// A picture shown in place of the symbol, like a project's app icon.
    public var icon: ImageIcon?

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
        isOlderVersion: Bool = false,
        group: ItemGroup? = nil,
        icon: ImageIcon? = nil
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
        self.group = group
        self.icon = icon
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
/// A row that holds several items of one category, like a folder of them.
public struct ItemGroup: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String?
    /// SF Symbol name.
    public var symbol: String
    /// A picture shown in place of the symbol, like a project's app icon.
    public var icon: ImageIcon?

    public init(id: String, title: String, subtitle: String? = nil, symbol: String = "folder", icon: ImageIcon? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.icon = icon
    }
}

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
    /// False for things that aren't clutter, like installed apps (behind the Apps page) or upkeep tasks.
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

// MARK: Reviewing before removal

extension CleanableItem {
    /// The files this item removes, or none if a tool removes it.
    public var files: [URL] {
        if case .files(let urls) = action { return urls }
        return []
    }

    /// Splits a file item when some of its files are kept: the part to remove, and the part
    /// that stays listed. `sizes` holds the measured size of individual files; the kept part's
    /// size is what's known of them, and the removed part gets the rest of the item's size.
    /// `removed` is nil when every file is kept, `kept` when none are.
    public func splitting(keeping kept: Set<URL>, sizes: [URL: DiskUsage]) -> (removed: CleanableItem?, kept: CleanableItem?) {
        let urls = files
        let keep = urls.filter(kept.contains)
        guard !keep.isEmpty else { return (self, nil) }
        let remove = urls.filter { !kept.contains($0) }

        let keptUsage = keep.reduce(DiskUsage.zero) { $0 + (sizes[$1] ?? .zero) }
        var keptItem = self
        keptItem.action = .files(keep)
        keptItem.usage = keptUsage
        guard !remove.isEmpty else { return (nil, keptItem) }

        var removedItem = self
        removedItem.action = .files(remove)
        removedItem.usage = DiskUsage(
            allocated: max(0, usage.allocated - keptUsage.allocated),
            reclaimable: max(0, usage.reclaimable - keptUsage.reclaimable),
            fileCount: max(0, usage.fileCount - keptUsage.fileCount))
        return (removedItem, keptItem)
    }
}

extension CleanAction {
    /// What runs, written the way you'd type it in Terminal: `xcrun simctl delete …`.
    /// Commands run as an administrator through `osascript` show the command itself.
    /// Nil for files.
    public var commandLine: String? {
        guard case .command(let executable, let arguments) = self else { return nil }
        if executable == "/usr/bin/osascript", arguments.count == 2, arguments[0] == "-e" {
            let script = arguments[1]
            if let match = script.firstMatch(of: /^do shell script "(.*)" with prompt ".*" with administrator privileges$/) {
                return String(match.1) + "   (as administrator)"
            }
            if script == "tell application \"Finder\" to empty trash" { return "Finder › Empty Trash" }
        }
        return ([executable] + arguments).map(Self.quoted).joined(separator: " ")
    }

    /// True for commands macOS runs as root after asking for an administrator password.
    public var needsAdministrator: Bool {
        guard case .command(let executable, let arguments) = self, executable == "/usr/bin/osascript" else { return false }
        return arguments.last?.hasSuffix("with administrator privileges") == true
    }

    /// Single-quotes an argument when the shell would split or expand it.
    static func quoted(_ argument: String) -> String {
        guard argument.isEmpty || argument.contains(where: { !($0.isLetter || $0.isNumber || "-_./:=@,+%".contains($0)) })
        else { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
