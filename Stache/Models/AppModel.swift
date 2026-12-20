import Foundation
import Observation
import StacheKit

/// A page in the sidebar: the storage overview, a working cleaner, one that's planned, or the roadmap.
enum Page: Hashable, Identifiable {
    case overview
    case cleaner(String)
    case planned(PlannedPage)
    case appleIntelligence
    case allApps
    case roadmap

    var id: String {
        switch self {
        case .overview: "overview"
        case .cleaner(let id): id
        case .planned(let page): page.id
        case .appleIntelligence: "apple-intelligence"
        case .allApps: "all-apps"
        case .roadmap: "roadmap"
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
    /// Installed apps and what removing each takes, for All Apps. Not a page of its own, so it's
    /// not among `cleaners` and stays out of the Overview.
    let appsCleaner: CleanerModel
    let appleIntelligence = AppleIntelligenceModel()
    let appUpdates = AppUpdatesModel()
    let appStoreUpdates = AppStoreUpdatesModel()
    let homebrewUpdates = HomebrewUpdatesModel()
    let dockIcon = DockIconController()
    let commandLineTool = CommandLineToolModel()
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
        for cleaner in cleaners + [appsCleaner] { cleaner.scanIfNeeded() }
    }

    func scanEverything() {
        for cleaner in cleaners + [appsCleaner] where !cleaner.isScanning { cleaner.scan() }
    }

    static let planned: [PlannedPage] = []

    /// Sidebar order. Cleaners and planned pages are placed by ID.
    private static let layout: [(title: String, ids: [String])] = [
        ("Developer", ["xcode", "android", "homebrew", "projects", "package-caches"]),
        ("AI", ["apple-intelligence", "ai-agents"]),
        ("Mac", ["maintenance"]),
        ("Apps", ["all-apps", "app-leftovers"]),
    ]

    init(cleaners: [any Cleaner] = Cleaners.all(), apps: any Cleaner = UninstallerCleaner(.apps)) {
        self.cleaners = cleaners.map(CleanerModel.init)
        self.appsCleaner = CleanerModel(cleaner: apps)
        for model in self.cleaners + [appsCleaner] {
            model.onClean = { [weak self] result in self?.recordClean(result) }
        }
        // Upgrades change what the Homebrew page lists: new versions, and old ones left to clean up.
        homebrewUpdates.onFinished = { [weak self] in
            self?.model(for: HomebrewCleaner().id)?.scan()
        }
        refreshDiskSpace()
    }

    var groups: [Group] {
        Self.layout.map { group in
            Group(title: group.title, pages: group.ids.compactMap(page))
        }
    }

    /// The page with this ID, like "xcode", "roadmap" or "overview".
    func page(_ id: String) -> Page? {
        if id == Page.overview.id { return .overview }
        if id == Page.roadmap.id { return .roadmap }
        if id == Page.appleIntelligence.id { return .appleIntelligence }
        if id == Page.allApps.id { return .allApps }
        if model(for: id) != nil { return .cleaner(id) }
        return Self.planned.first { $0.id == id }.map(Page.planned)
    }

    func model(for id: String) -> CleanerModel? {
        cleaners.first { $0.id == id }
    }
}
