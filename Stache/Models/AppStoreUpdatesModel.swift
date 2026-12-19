import AppKit
import Observation
import StacheKit

/// What the App Store Updates page shows: apps from the Mac App Store, and which have a newer
/// version listed. Nothing is checked until asked. Updates install in the App Store app.
@Observable
final class AppStoreUpdatesModel {
    private let store: AppStoreUpdates
    private(set) var apps: [AppStoreApp] = []
    private(set) var hasFoundApps = false
    private(set) var statuses: [AppStoreApp.ID: AppStoreStatus] = [:]
    private(set) var isChecking = false
    private(set) var lastChecked: Date?
    /// Apps sent to the App Store to update, so the page can notice when they have.
    private(set) var sentToStore: Set<AppStoreApp.ID> = []
    /// Apps that had an update when checked and have it now. They stay under Updates Available, marked Updated.
    private(set) var updated: Set<AppStoreApp.ID> = []

    init(store: AppStoreUpdates = AppStoreUpdates()) {
        self.store = store
    }

    // MARK: Lists

    var available: [AppStoreApp] { apps.filter { statuses[$0.id]?.isAvailable == true || updated.contains($0.id) } }
    var upToDate: [AppStoreApp] {
        apps.filter {
            guard !updated.contains($0.id) else { return false }
            return switch statuses[$0.id] {
            case .upToDate?, .needsNewerMacOS?, .notListed?: true
            default: false
            }
        }
    }
    var unavailable: [AppStoreApp] {
        apps.filter { if case .unavailable = statuses[$0.id] { true } else { false } }
    }
    var notChecked: [AppStoreApp] { apps.filter { statuses[$0.id] == nil } }

    var updateCount: Int { apps.filter { statuses[$0.id]?.isAvailable == true }.count }

    /// Why the check failed, when it failed the same way for every app.
    var problem: String? {
        let reasons = Set(unavailable.compactMap { app -> String? in
            if case .unavailable(let reason)? = statuses[app.id] { return reason }
            return nil
        })
        return reasons.count == 1 && unavailable.count == apps.count ? reasons.first : nil
    }

    // MARK: Finding and checking

    /// Lists the apps. Reads only Info.plists and receipts, so it's quick and makes no network requests.
    func findApps() async {
        let store = store
        let found = await Task.detached(priority: .userInitiated) { store.storeApps() }.value
        let ids = Set(found.map(\.id))
        statuses = statuses.filter { ids.contains($0.key) }
        apps = found
        hasFoundApps = true
    }

    func findAppsIfNeeded() async {
        if !hasFoundApps { await findApps() }
    }

    /// Asks the App Store about every app at once.
    func checkForUpdates() {
        guard !isChecking else { return }
        Task {
            isChecking = true
            defer { isChecking = false }
            await findApps()
            statuses = [:]
            sentToStore = []
            updated = []
            statuses = await store.check(apps)
            lastChecked = .now
        }
    }

    /// Reads installed versions again, after the App Store may have updated some, and compares
    /// them with what the App Store listed. Makes no network requests.
    func refreshInstalledVersions() async {
        guard lastChecked != nil, !isChecking else { return }
        let listings = statuses.compactMapValues(\.listing)
        await findApps()
        for app in apps {
            guard let listing = listings[app.id] else { continue }
            guard !SparkleVersion.isNewer(listing.version, than: app.version) else { continue }
            if statuses[app.id]?.isAvailable == true { updated.insert(app.id) }
            statuses[app.id] = .upToDate
        }
    }

    // MARK: Updating

    /// Opens the app's page in the App Store, where its Update button is.
    func openInStore(_ app: AppStoreApp) {
        guard let listing = statuses[app.id]?.listing else { return }
        sentToStore.insert(app.id)
        NSWorkspace.shared.open(listing.storeURL)
    }

    /// Opens the App Store's Updates page, which has Update All.
    func openUpdatesPage() {
        sentToStore.formUnion(available.map(\.id))
        NSWorkspace.shared.open(AppStoreUpdates.updatesPageURL)
    }
}
