import AppKit
import Observation
import StacheKit

/// What `brew upgrade` would update, and upgrades in progress. Nothing is checked until asked.
/// The Homebrew page's Updates section shows command-line tools and casks without an app
/// (runtimes, SDKs, fonts); apps from casks are on the Apps page, with every other app.
@Observable
final class HomebrewUpdatesModel {
    enum State: Equatable {
        case waiting
        case upgrading
        case updated
        /// brew needed an administrator password, which it can only ask for in Terminal.
        case needsPassword
        case failed(String)

        var isActive: Bool { self == .waiting || self == .upgrading }
    }

    private let homebrew: HomebrewUpdates
    private(set) var updates: [BrewUpdate] = []
    private(set) var states: [BrewUpdate.ID: State] = [:]
    private(set) var isChecking = false
    private(set) var isRefreshing = false
    private(set) var lastChecked: Date?
    /// Why `brew update` or `brew outdated` failed, if it did.
    private(set) var problem: String?
    private var queue: [Job] = []
    private var isUpgrading = false
    /// Called when the last queued upgrade finishes, to scan the Homebrew page again.
    var onFinished: (() -> Void)?

    private enum Job {
        case one(BrewUpdate)
        /// Formulae installed as dependencies, upgraded together after everything else.
        case dependencies([BrewUpdate])
    }

    init(homebrew: HomebrewUpdates = HomebrewUpdates()) {
        self.homebrew = homebrew
    }

    var isInstalled: Bool { homebrew.isInstalled }

    // MARK: Lists

    /// Casks that installed an app, which the Apps page shows.
    var apps: [BrewUpdate] { updates.filter { $0.kind == .cask && $0.appURL != nil } }
    /// Casks with no app, like a JDK or an SDK.
    var otherCasks: [BrewUpdate] { updates.filter { $0.kind == .cask && $0.appURL == nil } }
    var tools: [BrewUpdate] { updates.filter { $0.kind == .formula && !$0.isDependency } }
    var dependencies: [BrewUpdate] { updates.filter { $0.kind == .formula && $0.isDependency && !$0.isPinned } }
    /// Dependencies still waiting, for the note under the tools.
    var dependenciesLeft: [BrewUpdate] { dependencies.filter { states[$0.id] != .updated } }

    /// Everything brew can upgrade on its own right now: not pinned, no password, not already done.
    var upgradable: [BrewUpdate] {
        (apps + otherCasks + tools).filter(canUpgrade)
    }

    /// What the Homebrew page's Update All upgrades: everything but apps.
    var upgradableOnPage: [BrewUpdate] {
        (otherCasks + tools).filter(canUpgrade)
    }

    private func canUpgrade(_ item: BrewUpdate) -> Bool {
        !item.isPinned && !item.needsPassword && states[item.id].map { !$0.isActive && $0 != .updated } ?? true
    }

    /// Updates on the Homebrew page: command-line tools and casks without an app.
    var updateCount: Int {
        (otherCasks + tools).filter { !$0.isPinned && states[$0.id] != .updated }.count
    }

    /// Updates for apps from casks, for the Apps page.
    var appUpdateCount: Int {
        apps.filter { !$0.isPinned && states[$0.id] != .updated }.count
    }

    // MARK: Checking

    /// `brew update`, then `brew outdated`.
    func checkForUpdates() {
        guard !isChecking, !isUpgrading else { return }
        Task {
            isChecking = true
            isRefreshing = true
            problem = nil
            defer { isChecking = false }
            let refreshProblem = await homebrew.refresh()
            isRefreshing = false
            do {
                updates = try await homebrew.outdated()
                states = [:]
                if let refreshProblem {
                    problem = "brew update didn't finish, so this is Homebrew's last list. \(refreshProblem)"
                }
            } catch {
                problem = error.localizedDescription
            }
            lastChecked = .now
        }
    }

    // MARK: Apps installed with Homebrew

    /// Installed casks that have an app, by the app's path. For the Apps page.
    private(set) var caskApps: [String: BrewCask] = [:]
    /// Casks whose app was deleted outside Homebrew, which Homebrew still lists.
    private(set) var deletedCaskApps: [BrewCask] = []

    /// Reads Homebrew's records of installed casks. Quick, and makes no network requests.
    func findCaskApps() async {
        guard homebrew.isInstalled, let casks = try? await homebrew.caskApps() else {
            caskApps = [:]
            deletedCaskApps = []
            return
        }
        var byPath: [String: BrewCask] = [:]
        var deleted: [BrewCask] = []
        for cask in casks {
            let present = cask.appPaths.filter(LocalFiles.exists)
            if present.isEmpty { deleted.append(cask) }
            for url in present { byPath[url.standardizedFileURL.path] = cask }
        }
        caskApps = byPath
        deletedCaskApps = deleted.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The update `brew upgrade` would install for the cask that put this app here, if any.
    func update(forAppAt url: URL) -> BrewUpdate? {
        let path = url.standardizedFileURL.path
        return apps.first { $0.appURL?.standardizedFileURL.path == path }
    }

    /// `brew uninstall --cask`, after the app has been moved away, so Homebrew stops listing it.
    func forget(_ cask: BrewCask) async -> BrewRunResult {
        let result = await homebrew.uninstallCask(cask.token)
        if result == .done {
            updates.removeAll { $0.kind == .cask && $0.name == cask.token }
        }
        await findCaskApps()
        return result
    }

    // MARK: Updating

    func isRunning(_ update: BrewUpdate) -> Bool {
        guard let app = update.appURL else { return false }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == app.standardizedFileURL }
    }

    func update(_ items: [BrewUpdate]) {
        for item in items where states[item.id]?.isActive != true && !item.isPinned && !item.needsPassword {
            states[item.id] = .waiting
            queue.append(.one(item))
        }
        Task { await upgradeNext() }
    }

    /// Every tool and cask on the Homebrew page, then the dependencies nothing upgraded
    /// along the way. Apps are left for the Apps page.
    func updateAll() {
        update(upgradableOnPage)
        let dependencies = dependenciesLeft.filter { states[$0.id]?.isActive != true }
        guard !dependencies.isEmpty else { return }
        for item in dependencies { states[item.id] = .waiting }
        queue.append(.dependencies(dependencies))
        Task { await upgradeNext() }
    }

    func dismissFailure(for item: BrewUpdate) {
        switch states[item.id] {
        case .failed?, .needsPassword?: states[item.id] = nil
        default: break
        }
    }

    /// One at a time: brew locks its own folders while it works.
    private func upgradeNext() async {
        guard !isUpgrading, !queue.isEmpty else { return }
        isUpgrading = true
        let job = queue.removeFirst()
        switch job {
        case .one(let item):
            states[item.id] = .upgrading
            let reopen = isRunning(item) ? item.appURL : nil
            if reopen != nil, !(await quit(item)) {
                states[item.id] = .failed("\(item.title) didn't quit, so it wasn't updated.")
            } else {
                record(await homebrew.upgrade(item.kind, [item.name]), for: [item])
                if let reopen { _ = try? await NSWorkspace.shared.openApplication(at: reopen, configuration: .init()) }
            }
        case .dependencies(let items):
            for item in items { states[item.id] = .upgrading }
            record(await homebrew.upgrade(.formula, items.map(\.name)), for: items)
        }
        isUpgrading = false
        if queue.isEmpty { onFinished?() }
        await upgradeNext()
    }

    private func record(_ result: BrewRunResult, for items: [BrewUpdate]) {
        for item in items {
            switch result {
            case .done: states[item.id] = .updated
            case .needsPassword: states[item.id] = .needsPassword
            case .failed(let message): states[item.id] = .failed(message)
            }
        }
    }

    /// Asks the app to quit, as the Dock's Quit does, and waits up to 20 seconds.
    private func quit(_ item: BrewUpdate) async -> Bool {
        guard let app = item.appURL else { return true }
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.standardizedFileURL == app.standardizedFileURL }
        for process in running { process.terminate() }
        for _ in 0..<40 {
            if running.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return false
    }
}
