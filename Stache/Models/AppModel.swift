import Foundation
import Observation
import StacheKit

/// A page in the sidebar: the storage overview, a working cleaner, or one that's planned.
enum Page: Hashable, Identifiable {
    case overview
    case cleaner(String)
    case planned(PlannedPage)

    var id: String {
        switch self {
        case .overview: "overview"
        case .cleaner(let id): id
        case .planned(let page): page.id
        }
    }
}

/// A cleaner that isn't built yet, shown so the roadmap is visible in the app.
struct PlannedPage: Hashable, Identifiable {
    var id: String
    var title: String
    var symbol: String
    var summary: String
}

@Observable
final class AppModel {
    struct Group: Identifiable {
        var id: String { title }
        var title: String
        var pages: [Page]
    }

    let cleaners: [CleanerModel]
    var selectedPage: Page? = .overview

    // MARK: Storage

    private(set) var diskSpace: DiskSpace?
    /// Size of the Trash, or nil until measured or if macOS won't let Stache read it.
    private(set) var trashUsage: DiskUsage?
    private(set) var isEmptyingTrash = false
    let trash = Trash()

    /// Everything Stache has removed or moved to the Trash, across launches.
    private(set) var totalCleaned: Int64 = Int64(UserDefaults.standard.integer(forKey: "totalCleaned"))
    /// Removed or moved to the Trash since Stache was opened.
    private(set) var cleanedThisSession: Int64 = 0

    func refreshDiskSpace() {
        diskSpace = DiskSpace.current()
    }

    func refreshTrash() async {
        trashUsage = await trash.measure()
    }

    func emptyTrash() async -> CleanResult {
        isEmptyingTrash = true
        defer { isEmptyingTrash = false }
        let result = await trash.empty()
        await refreshTrash()
        refreshDiskSpace()
        return result
    }

    private func recordClean(_ result: CleanResult) {
        cleanedThisSession += result.bytes
        totalCleaned += result.bytes
        UserDefaults.standard.set(Int(totalCleaned), forKey: "totalCleaned")
        refreshDiskSpace()
        Task { await refreshTrash() }
    }

    // MARK: Scanning everything

    /// What every scanned page found that removing would actually free.
    var totalReclaimable: Int64 { cleaners.reduce(0) { $0 + $1.totalReclaimable } }
    var isScanningAny: Bool { cleaners.contains(where: \.isScanning) }
    var hasScannedAll: Bool { cleaners.allSatisfy(\.hasScanned) }

    /// Scans every page that hasn't been scanned yet. Scans only read, and take a couple of seconds.
    func scanEverythingIfNeeded() {
        for cleaner in cleaners { cleaner.scanIfNeeded() }
    }

    func scanEverything() {
        for cleaner in cleaners where !cleaner.isScanning { cleaner.scan() }
    }

    static let planned: [PlannedPage] = [
        PlannedPage(id: "android", title: "Android Studio", symbol: "candybarphone",
                    summary: "Gradle caches, emulators, SDK system images, and leftovers from old Android Studio versions."),
        PlannedPage(id: "package-caches", title: "Package Caches", symbol: "shippingbox",
                    summary: "npm, pnpm, Yarn, Bun, pip, uv, Cargo, Go and Docker caches."),
        PlannedPage(id: "maintenance", title: "Maintenance", symbol: "wrench.and.screwdriver",
                    summary: "Pick a set of safe cleanups from every page and run them in one go, plus macOS upkeep like rebuilding Launch Services and the Spotlight index."),
        PlannedPage(id: "sparkle", title: "Sparkle Updates", symbol: "sparkles",
                    summary: "Update downloads that apps using Sparkle leave behind."),
        PlannedPage(id: "uninstaller", title: "Uninstaller", symbol: "xmark.bin",
                    summary: "Remove an app along with its preferences, caches and support files, and find leftovers from apps you've already deleted."),
    ]

    /// Sidebar order. Cleaners and planned pages are placed by ID.
    private static let layout: [(title: String, ids: [String])] = [
        ("Developer", ["xcode", "android", "homebrew", "projects", "package-caches"]),
        ("AI", ["ai-agents"]),
        ("Mac", ["maintenance", "sparkle", "uninstaller"]),
    ]

    init(cleaners: [any Cleaner] = Cleaners.all()) {
        self.cleaners = cleaners.map(CleanerModel.init)
        for model in self.cleaners {
            model.onClean = { [weak self] result in self?.recordClean(result) }
        }
        refreshDiskSpace()
    }

    var groups: [Group] {
        Self.layout.map { group in
            Group(title: group.title, pages: group.ids.compactMap(page))
        }
    }

    private func page(_ id: String) -> Page? {
        if model(for: id) != nil { return .cleaner(id) }
        return Self.planned.first { $0.id == id }.map(Page.planned)
    }

    func model(for id: String) -> CleanerModel? {
        cleaners.first { $0.id == id }
    }
}
