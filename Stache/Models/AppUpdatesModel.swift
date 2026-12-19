import AppKit
import Observation
import StacheKit

/// What the App Updates page shows: apps that update with Sparkle, what checking their
/// feeds found, and updates being installed. Nothing is checked until asked.
@Observable
final class AppUpdatesModel {
    enum InstallState: Equatable {
        case waiting
        /// Download progress from 0 to 1, or nil until the size is known.
        case downloading(Double?)
        case extracting(Double)
        case installing
        case updated
        case failed(String)

        var isActive: Bool {
            switch self {
            case .waiting, .downloading, .extracting, .installing: true
            case .updated, .failed: false
            }
        }
    }

    private let checker: AppUpdates
    private(set) var apps: [SparkleApp] = []
    private(set) var hasFoundApps = false
    private(set) var statuses: [SparkleApp.ID: UpdateStatus] = [:]
    private(set) var installs: [SparkleApp.ID: InstallState] = [:]
    private(set) var isChecking = false
    private(set) var lastChecked: Date?
    private var queue: [(app: SparkleApp, release: SparkleRelease)] = []
    private var isInstalling = false
    private var checkTask: Task<Void, Never>?

    /// Stable offers what each app's own updater offers; Beta adds the betas apps publish
    /// for testing. Changing it checks again if the page has checked already.
    var channel: ReleaseChannel = ReleaseChannel(rawValue: UserDefaults.standard.string(forKey: "appUpdatesChannel") ?? "") ?? .stable {
        didSet {
            guard channel != oldValue else { return }
            UserDefaults.standard.set(channel.rawValue, forKey: "appUpdatesChannel")
            if lastChecked != nil { checkForUpdates() }
        }
    }

    init(checker: AppUpdates = AppUpdates()) {
        self.checker = checker
    }

    // MARK: Lists

    var available: [SparkleApp] { apps.filter { statuses[$0.id]?.release != nil || installs[$0.id] != nil } }
    var upToDate: [SparkleApp] {
        apps.filter { if case .upToDate = statuses[$0.id], installs[$0.id] == nil { true } else { false } }
    }
    var unavailable: [SparkleApp] {
        apps.filter { if case .unavailable = statuses[$0.id] { true } else { false } }
    }
    var notChecked: [SparkleApp] { apps.filter { statuses[$0.id] == nil && installs[$0.id] == nil } }

    /// Updates that can be installed now: found, not information-only, not already running.
    var installable: [SparkleApp] {
        available.filter { app in
            guard let release = statuses[app.id]?.release else { return false }
            return !release.isInformationOnly(installedVersion: app.version) && installs[app.id]?.isActive != true
        }
    }

    var updateCount: Int { apps.filter { statuses[$0.id]?.release != nil }.count }
    var isInstallingAny: Bool { installs.values.contains(where: \.isActive) }

    // MARK: Finding and checking

    /// Lists the apps. Reads only Info.plists, so it's quick and makes no network requests.
    func findApps() async {
        let checker = checker
        let found = await Task.detached(priority: .userInitiated) { checker.sparkleApps() }.value
        // Keep what's known about apps that are still there.
        let ids = Set(found.map(\.id))
        statuses = statuses.filter { ids.contains($0.key) }
        apps = found
        hasFoundApps = true
    }

    func findAppsIfNeeded() async {
        if !hasFoundApps { await findApps() }
    }

    /// Reads every app's update feed. Each result shows up as it arrives.
    func checkForUpdates() {
        guard !isChecking else { return }
        checkTask = Task {
            isChecking = true
            defer { isChecking = false }
            await findApps()
            for app in apps where installs[app.id]?.isActive != true {
                statuses[app.id] = nil
                installs[app.id] = nil
            }
            let checker = checker
            let targets = apps.filter { installs[$0.id]?.isActive != true }
            await checker.checkAll(targets, channel: channel) { app, status in
                await self.record(app, status)
            }
            lastChecked = .now
        }
    }

    private func record(_ app: SparkleApp, _ status: UpdateStatus) {
        statuses[app.id] = status
    }

    // MARK: Updating

    /// Whether the app is open, so updating it quits it first.
    func isRunning(_ app: SparkleApp) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .contains { $0.bundleURL?.standardizedFileURL == app.url.standardizedFileURL }
    }

    func update(_ apps: [SparkleApp]) {
        for app in apps {
            guard let release = statuses[app.id]?.release, installs[app.id]?.isActive != true else { continue }
            installs[app.id] = .waiting
            queue.append((app, release))
        }
        Task { await installNext() }
    }

    /// One at a time: each update may quit and reopen an app.
    private func installNext() async {
        guard !isInstalling, !queue.isEmpty else { return }
        isInstalling = true
        let (app, release) = queue.removeFirst()
        let installer = SparkleInstaller(app: app, release: release, relaunch: isRunning(app)) { [weak self] event in
            self?.handle(event, for: app)
        }
        await installer.run()
        isInstalling = false
        await installNext()
    }

    private func handle(_ event: SparkleInstaller.Event, for app: SparkleApp) {
        switch event {
        case .downloading(let progress): installs[app.id] = .downloading(progress)
        case .extracting(let progress): installs[app.id] = .extracting(progress)
        case .installing: installs[app.id] = .installing
        case .failed(let message): installs[app.id] = .failed(message)
        case .finished:
            installs[app.id] = .updated
            // Read the app again for its new version.
            if let updated = checker.sparkleApp(at: app.url), let index = apps.firstIndex(where: { $0.id == app.id }) {
                apps[index] = updated
                if let release = statuses[app.id]?.release {
                    statuses[app.id] = SparkleVersion.isNewer(release.version, than: updated.version) ? .available(release) : .upToDate(latest: release)
                }
            }
        }
    }

    func dismissFailure(for app: SparkleApp) {
        if case .failed = installs[app.id] { installs[app.id] = nil }
    }
}
