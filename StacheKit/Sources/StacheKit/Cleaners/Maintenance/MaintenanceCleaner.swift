import Foundation

/// General Mac upkeep, in the spirit of OnyX: the caches and logs in `~/Library` that no
/// other page covers, crash reports, and tasks that fix common macOS glitches, like
/// rebuilding the Launch Services database.
///
/// Anything another page lists (Homebrew's cache, Xcode's, an uninstalled app's leftovers)
/// is left out, so the Overview never counts the same folder twice.
public struct MaintenanceCleaner: Cleaner {
    public let id = "maintenance"
    public let title = "Maintenance"
    public let symbol = "wrench.and.screwdriver"
    public let relatedApps: [RelatedApp] = []

    public enum Category {
        public static let appCaches = "app-caches"
        public static let browserCaches = "browser-caches"
        public static let systemCaches = "system-caches"
        public static let logs = "logs"
        public static let crashReports = "crash-reports"
        public static let heldSpace = "held-space"
        public static let tasks = "tasks"
    }

    public let categories = [
        CleanCategory(id: Category.appCaches, title: "App Caches",
                      summary: "Caches apps and tools keep in your Library. They fill again as you use them.",
                      symbol: "square.stack.3d.up"),
        CleanCategory(id: Category.browserCaches, title: "Browser Caches",
                      summary: "Saved copies of web pages and images. Sign-ins, history and bookmarks are kept.",
                      symbol: "globe"),
        CleanCategory(id: Category.systemCaches, title: "System Caches",
                      summary: "Caches macOS and Apple's apps keep. They fill again on their own. Restart your Mac after clearing them.",
                      symbol: "apple.logo"),
        CleanCategory(id: Category.logs, title: "Logs",
                      summary: "Diagnostic logs apps write. Nothing needs them unless you're tracking down a problem.",
                      symbol: "doc.text"),
        CleanCategory(id: Category.crashReports, title: "Crash Reports",
                      summary: "Reports from apps that crashed or froze. Already sent to Apple and developers if you allowed it.",
                      symbol: "exclamationmark.bubble"),
        CleanCategory(id: Category.heldSpace, title: "Trash and Snapshots",
                      summary: "Space macOS holds on to: what's in the Trash, and Time Machine's local snapshots.",
                      symbol: "trash"),
        CleanCategory(id: Category.tasks, title: "Upkeep Tasks",
                      summary: "Fixes for common macOS glitches, like duplicate apps in Open With or missing search results. They free no space.",
                      symbol: "wrench.adjustable", countsAsCleanable: false),
    ]

    /// What the scan asks the Mac. Replaced in tests.
    public struct System: Sendable {
        /// Installed apps by bundle ID, or nil if Spotlight can't say.
        public var installedApps: @Sendable () async -> [String: URL]?
        /// Bundle IDs of running apps.
        public var runningApps: @Sendable () async -> Set<String>
        /// Files the Uninstaller lists as leftovers of deleted apps.
        public var uninstallerLeftovers: @Sendable () async -> [URL]
        /// Dates of Time Machine's local snapshots of the startup disk.
        public var localSnapshots: @Sendable () async -> [Date]

        public init(installedApps: @escaping @Sendable () async -> [String: URL]?,
                    runningApps: @escaping @Sendable () async -> Set<String>,
                    uninstallerLeftovers: @escaping @Sendable () async -> [URL],
                    localSnapshots: @escaping @Sendable () async -> [Date] = { [] }) {
            self.installedApps = installedApps
            self.runningApps = runningApps
            self.uninstallerLeftovers = uninstallerLeftovers
            self.localSnapshots = localSnapshots
        }

        public static func live(home: URL) -> System {
            System(installedApps: { await Spotlight.apps() },
                   runningApps: { await RunningProcesses.appBundleIDs() },
                   uninstallerLeftovers: { await UninstallerCleaner(home: home).leftoverFiles() ?? [] },
                   localSnapshots: {
                       guard let output = try? await Shell.run("/usr/bin/tmutil", ["listlocalsnapshots", "/"]),
                             output.status == 0 else { return [] }
                       return MaintenanceCleaner.snapshotDates(output.text)
                   })
        }
    }

    let home: URL
    /// Paths other pages list, asked for at scan time.
    let claimed: @Sendable () -> [URL]
    let system: System
    /// `/Library/Logs/DiagnosticReports`: crash reports from system processes and other users.
    let systemCrashReports: URL
    /// `/private/var/log`, where macOS keeps older system logs compressed.
    let systemLogs: URL

    /// - Parameters:
    ///   - claimed: Paths other pages list. They, and anything inside them, are left out.
    ///   - systemCrashReports, systemLogs: System folders. Tests point these at temporary folders.
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                claimed: @escaping @Sendable () -> [URL] = { [] }, system: System? = nil,
                systemCrashReports: URL = URL(fileURLWithPath: "/Library/Logs/DiagnosticReports"),
                systemLogs: URL = URL(fileURLWithPath: "/private/var/log")) {
        self.home = home
        self.claimed = claimed
        self.system = system ?? .live(home: home)
        self.systemCrashReports = systemCrashReports
        self.systemLogs = systemLogs
    }

    private var caches: URL { home.appending(path: "Library/Caches") }
    private var logs: URL { home.appending(path: "Library/Logs") }
    private var crashReports: URL { logs.appending(path: "DiagnosticReports") }

    private var trash: URL { home.appending(path: ".Trash") }

    public var allowedRoots: [URL] { [caches, logs, systemCrashReports] }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([
            ScanSource("caches and logs", findings: { await findCachesAndLogs() }),
            ScanSource("crash reports") { findCrashReports() + findSystemCrashReports() },
            ScanSource("system logs") { findSystemLogs() },
            ScanSource("Trash") { findTrash() },
            ScanSource("Time Machine snapshots") { await findLocalSnapshots() },
            ScanSource("upkeep tasks") { Self.tasks() },
        ])
    }

    // MARK: Caches and logs

    func findCachesAndLogs() async -> ScanFindings {
        async let appsResult = system.installedApps()
        async let runningResult = system.runningApps()
        async let leftoversResult = system.uninstallerLeftovers()
        let (apps, running, leftovers) = await (appsResult, runningResult, leftoversResult)

        // Browser folders are listed per browser, so they're kept out of App Caches too.
        let browserPaths = Self.browsers.flatMap { $0.paths.map { caches.appending(path: $0) } }
        let skipped = Skipped(claimed() + leftovers + browserPaths)

        var candidates = browserCandidates(running: running)
        for entry in entries(in: caches, skipping: skipped) {
            if let candidate = cacheCandidate(entry, apps: apps ?? [:], running: running) {
                candidates.append(candidate)
            }
        }
        for entry in entries(in: logs, skipping: skipped.adding([crashReports])) {
            if let candidate = logCandidate(entry) { candidates.append(candidate) }
        }

        var notices: [String] = []
        if apps == nil {
            notices.append("Spotlight isn't available, so app caches are listed by folder name.")
        }
        return ScanFindings(candidates, notices: notices)
    }

    /// Paths to leave out, along with everything inside them.
    struct Skipped {
        let paths: Set<String>

        init(_ urls: [URL]) {
            paths = Set(urls.map { PathGuard.canonical($0.standardizedFileURL.path) })
        }

        private init(paths: Set<String>) { self.paths = paths }

        func adding(_ urls: [URL]) -> Skipped {
            Skipped(paths: paths.union(Skipped(urls).paths))
        }

        func contains(_ url: URL) -> Bool {
            let path = PathGuard.canonical(url.path)
            return paths.contains { path == $0 || path.hasPrefix($0 + "/") }
        }

        /// True when something inside `url` is skipped, but not `url` itself.
        func isInside(_ url: URL) -> Bool {
            let path = PathGuard.canonical(url.path) + "/"
            return paths.contains { $0.hasPrefix(path) }
        }
    }

    /// The entries of a folder, leaving out what other pages list. A folder that holds
    /// something another page lists is opened and its other entries are listed instead,
    /// like `Caches/Google`, which holds both Chrome's cache and Android Studio's.
    func entries(in folder: URL, skipping skipped: Skipped) -> [URL] {
        LocalFiles.contents(of: folder).flatMap { entry -> [URL] in
            if skipped.contains(entry) { return [] }
            if skipped.isInside(entry) { return entries(in: entry, skipping: skipped) }
            return [entry]
        }
    }

    func cacheCandidate(_ entry: URL, apps: [String: URL], running: Set<String>) -> Candidate? {
        let name = entry.lastPathComponent
        let relative = String(entry.path.dropFirst(caches.path.count + 1))
        if Self.leftAlone.contains(relative) { return nil }

        if Self.isApple(name) {
            return Candidate(CleanableItem(
                id: entry.path, categoryID: Category.systemCaches, title: name,
                subtitle: LocalFiles.abbreviate(entry.path, home: home), symbol: "gearshape",
                lastUsed: LocalFiles.newestModification(in: entry), safety: .rebuilds, action: .files([entry])))
        }

        // "com.example.App.ShipIt" belongs to "com.example.App".
        let owner = UninstallerCleaner.owner(of: name, installed: Set(apps.keys))
        var title = owner.flatMap { apps[$0] }.map { $0.deletingPathExtension().lastPathComponent } ?? name
        var badges: [Badge] = []
        var safety = Safety.rebuilds
        if let app = Self.updateDownloadApp(name) {
            if owner == nil { title = app }
            badges.append(Badge("Update download", help: "An app update that was downloaded. If it hasn't been installed yet, the app downloads it again."))
            safety = .redownloads
        }
        let isRunning = UninstallerCleaner.owner(of: name, installed: running) != nil
        return Candidate(CleanableItem(
            id: entry.path, categoryID: Category.appCaches, title: title,
            subtitle: LocalFiles.abbreviate(entry.path, home: home), symbol: owner == nil ? "folder" : "app",
            lastUsed: LocalFiles.newestModification(in: entry), safety: safety, badges: badges,
            action: .files([entry]), disabledReason: isRunning ? "Open. Quit it first." : nil))
    }

    func logCandidate(_ entry: URL) -> Candidate? {
        let name = entry.lastPathComponent
        // Apple keeps a few settings files here; leave them be.
        if Self.isApple(name) || entry.pathExtension == "plist" { return nil }
        let title = entry.pathExtension == "log" ? entry.deletingPathExtension().lastPathComponent : name
        return Candidate(CleanableItem(
            id: entry.path, categoryID: Category.logs, title: title,
            subtitle: LocalFiles.abbreviate(entry.path, home: home), symbol: "doc.text",
            lastUsed: LocalFiles.newestModification(in: entry), safety: .permanent, action: .files([entry])))
    }

    // MARK: Browsers

    struct Browser: Sendable {
        var name: String
        var bundleIDs: [String]
        /// Folders in `~/Library/Caches`.
        var paths: [String]
    }

    static let browsers = [
        Browser(name: "Safari", bundleIDs: ["com.apple.Safari"], paths: ["com.apple.Safari"]),
        Browser(name: "Chrome", bundleIDs: ["com.google.Chrome"], paths: ["Google/Chrome", "com.google.Chrome"]),
        Browser(name: "Firefox", bundleIDs: ["org.mozilla.firefox"], paths: ["Firefox"]),
        Browser(name: "Brave", bundleIDs: ["com.brave.Browser"], paths: ["BraveSoftware", "com.brave.Browser"]),
        Browser(name: "Microsoft Edge", bundleIDs: ["com.microsoft.edgemac"], paths: ["Microsoft Edge", "com.microsoft.edgemac"]),
        Browser(name: "Arc", bundleIDs: ["company.thebrowser.Browser"], paths: ["Arc", "company.thebrowser.Browser"]),
        Browser(name: "Opera", bundleIDs: ["com.operasoftware.Opera"], paths: ["com.operasoftware.Opera"]),
        Browser(name: "Vivaldi", bundleIDs: ["com.vivaldi.Vivaldi"], paths: ["Vivaldi", "com.vivaldi.Vivaldi"]),
        Browser(name: "Chromium", bundleIDs: ["org.chromium.Chromium"], paths: ["Chromium", "org.chromium.Chromium"]),
        Browser(name: "LibreWolf", bundleIDs: ["org.mozilla.librewolf", "io.gitlab.librewolf-community"], paths: ["librewolf"]),
        Browser(name: "Zen", bundleIDs: ["app.zen-browser.zen"], paths: ["zen"]),
        Browser(name: "Orion", bundleIDs: ["com.kagi.kagimacOS"], paths: ["com.kagi.kagimacOS"]),
        Browser(name: "DuckDuckGo", bundleIDs: ["com.duckduckgo.macos.browser"], paths: ["com.duckduckgo.macos.browser"]),
    ]

    func browserCandidates(running: Set<String>) -> [Candidate] {
        let claimed = Skipped(claimed())
        return Self.browsers.compactMap { browser in
            let folders = browser.paths.map { caches.appending(path: $0) }
                .filter { LocalFiles.exists($0) && !claimed.contains($0) }
            guard !folders.isEmpty else { return nil }
            let isRunning = browser.bundleIDs.contains(where: running.contains)
            return Candidate(CleanableItem(
                id: "browser:\(browser.name)", categoryID: Category.browserCaches, title: browser.name,
                subtitle: folders.map { LocalFiles.abbreviate($0.path, home: home) }.joined(separator: ", "),
                symbol: "globe", lastUsed: folders.compactMap(LocalFiles.newestModification).max(),
                safety: .rebuilds, action: .files(folders),
                disabledReason: isRunning ? "Open. Quit it first." : nil))
        }
    }

    // MARK: Crash reports

    func findCrashReports() -> [Candidate] {
        let reports = LocalFiles.contents(of: crashReports)
        guard !reports.isEmpty else { return [] }
        let count = reports.filter { !LocalFiles.isFolder($0) }.count
        return [Candidate(CleanableItem(
            id: crashReports.path, categoryID: Category.crashReports, title: "Crash and hang reports",
            subtitle: count == 1 ? "1 report" : "\(count) reports", symbol: "exclamationmark.bubble",
            lastUsed: reports.compactMap(LocalFiles.modificationDate).max(), safety: .permanent,
            // What's inside: the folder itself belongs to macOS.
            action: .files(reports)))]
    }

    /// Reports from system processes, like `JetsamEvent` or `mds_stores`. Admins can usually
    /// remove them directly; otherwise macOS asks for a password.
    func findSystemCrashReports() -> [Candidate] {
        // The files, and what's in the folders macOS keeps there (`Retired`), never the folders.
        let reports = LocalFiles.contents(of: systemCrashReports).flatMap { entry in
            LocalFiles.isFolder(entry) ? LocalFiles.contents(of: entry) : [entry]
        }
        guard !reports.isEmpty else { return [] }
        let writable = FileManager.default.isWritableFile(atPath: systemCrashReports.path)
        guard let action = writable
            ? .files(reports)
            : Self.administratorRemove(reports, inside: systemCrashReports, prompt: "Stache wants to remove system crash reports.")
        else { return [] }
        return [Candidate(CleanableItem(
            id: systemCrashReports.path, categoryID: Category.crashReports, title: "System crash and hang reports",
            subtitle: (reports.count == 1 ? "1 report" : "\(reports.count) reports") + " from macOS and its services",
            symbol: "exclamationmark.bubble", lastUsed: reports.compactMap(LocalFiles.modificationDate).max(),
            safety: .permanent, badges: writable ? [] : [Self.passwordBadge], action: action),
            measure: reports)]
    }

    /// Older system logs macOS rotates and compresses, like `system.log.0.gz` and
    /// `wifi.log.3.bz2`. The current logs are left alone.
    func findSystemLogs() -> [Candidate] {
        let rotated = LocalFiles.contents(of: systemLogs).filter {
            $0.lastPathComponent.wholeMatch(of: /[A-Za-z0-9_.-]+\.\d+\.(gz|bz2)/) != nil && !LocalFiles.isFolder($0)
        }
        guard let action = Self.administratorRemove(rotated, inside: systemLogs, prompt: "Stache wants to remove old system logs.")
        else { return [] }
        return [Candidate(CleanableItem(
            id: systemLogs.path + "#rotated", categoryID: Category.logs, title: "Old system logs",
            subtitle: "\(rotated.count) compressed \(rotated.count == 1 ? "log" : "logs") in /var/log. Current logs are kept",
            symbol: "doc.text", lastUsed: rotated.compactMap(LocalFiles.modificationDate).max(),
            safety: .permanent, badges: [Self.passwordBadge], action: action),
            measure: rotated)]
    }

    /// Emptied by Finder, like choosing Empty Trash, which also empties the Trash on other disks.
    func findTrash() -> [Candidate] {
        let empty = CleanAction.command(executable: "/usr/bin/osascript",
                                        arguments: ["-e", "tell application \"Finder\" to empty trash"])
        let finderNote = Badge("Uses Finder", help: "Finder empties the Trash. The first time, macOS asks whether \(PermissionHolder.name) may control Finder.")
        func item(_ subtitle: String, badges: [Badge] = []) -> CleanableItem {
            CleanableItem(id: trash.path, categoryID: Category.heldSpace, title: "Trash", subtitle: subtitle,
                          symbol: "trash", lastUsed: LocalFiles.modificationDate(trash), safety: .permanent,
                          badges: badges + [finderNote], action: empty)
        }
        do {
            let entries = try FileManager.default.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != ".DS_Store" }
            guard !entries.isEmpty else { return [] }
            return [Candidate(item(entries.count == 1 ? "1 item" : "\(entries.count) items"), measure: entries)]
        } catch {
            // Without Full Disk Access, macOS hides what's in the Trash.
            guard LocalFiles.exists(trash) else { return [] }
            return [Candidate(item("Give \(PermissionHolder.name) Full Disk Access to see what's in it",
                                   badges: [Badge("Size unknown")]), measure: [])]
        }
    }

    /// Time Machine keeps hourly snapshots of the startup disk for about a day. macOS frees
    /// their space when it's needed, but until then it counts as used.
    func findLocalSnapshots() async -> [Candidate] {
        let dates = await system.localSnapshots()
        guard let newest = dates.max(), let oldest = dates.min() else { return [] }
        let format = Date.FormatStyle(date: .abbreviated, time: .shortened)
        let range = dates.count == 1 ? newest.formatted(format) : "\(oldest.formatted(format)) to \(newest.formatted(format))"
        return [Candidate(CleanableItem(
            id: "time-machine-snapshots", categoryID: Category.heldSpace, title: "Time Machine local snapshots",
            subtitle: (dates.count == 1 ? "1 snapshot, " : "\(dates.count) snapshots, ") + range,
            symbol: "clock.arrow.circlepath", lastUsed: newest, safety: .permanent,
            badges: [Self.passwordBadge,
                     Badge("Size unknown", help: "macOS doesn't say how much space each snapshot holds. Finder counts it as purgeable.")],
            action: Self.administrator("/usr/bin/tmutil deletelocalsnapshots /",
                                       prompt: "Stache wants to delete Time Machine's local snapshots.")),
            measure: [])]
    }

    /// `com.apple.TimeMachine.2026-12-15-093012.local` lines from `tmutil listlocalsnapshots /`.
    static func snapshotDates(_ text: String) -> [Date] {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd-HHmmss"
        return text.split(whereSeparator: \.isNewline).compactMap { line in
            line.firstMatch(of: /com\.apple\.TimeMachine\.(\d{4}-\d{2}-\d{2}-\d{6})/).flatMap { parser.date(from: String($0.1)) }
        }
    }

    // MARK: Tasks

    static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    static func tasks() -> [Candidate] {
        func task(_ id: String, _ title: String, _ subtitle: String, _ symbol: String,
                  _ action: CleanAction, badges: [Badge] = []) -> Candidate {
            Candidate(CleanableItem(
                id: "task:\(id)", categoryID: Category.tasks, title: title, subtitle: subtitle, symbol: symbol,
                safety: .rebuilds, badges: badges, action: action, isTask: true), measure: [])
        }
        let password = passwordBadge
        return [
            task("launch-services", "Rebuild Launch Services",
                 "Fixes duplicate apps in Open With and wrong default apps", "rectangle.stack.badge.person.crop",
                 .command(executable: lsregister, arguments: ["-gc", "-r", "-f", "-all", "local,system,user"])),
            task("quick-look", "Reset Quick Look thumbnails",
                 "Fixes file previews and icons that are missing or out of date", "eye",
                 .command(executable: "/usr/bin/qlmanage", arguments: ["-r", "cache"])),
            task("fonts", "Clear font caches",
                 "Fixes fonts that look wrong or won't show up", "textformat",
                 .command(executable: "/usr/bin/atsutil", arguments: ["databases", "-removeUser"]),
                 badges: [Badge("Restart after", help: "Restart your Mac afterwards so apps rebuild their font lists.")]),
            task("verify-disk", "Check the startup disk",
                 "Looks for file system errors. Changes nothing", "internaldrive",
                 .command(executable: "/usr/sbin/diskutil", arguments: ["verifyVolume", "/"])),
            task("dns", "Flush the DNS cache",
                 "Fixes sites that won't load after a network or DNS change", "network",
                 administrator("/usr/bin/dscacheutil -flushcache; /usr/bin/killall -HUP mDNSResponder",
                               prompt: "Stache wants to flush the DNS cache."),
                 badges: [password]),
            task("spotlight", "Rebuild the Spotlight index",
                 "Fixes missing or wrong search results. Search is slow for a while as it re-indexes", "magnifyingglass",
                 // Your files are on the Data volume, which `/` alone may not cover.
                 administrator("/usr/bin/mdutil -E / /System/Volumes/Data", prompt: "Stache wants to rebuild the Spotlight index."),
                 badges: [password, Badge("Takes a while", help: "Spotlight re-indexes the whole disk in the background, which can take an hour or more.")]),
        ]
    }

    static let passwordBadge = Badge("Asks for password", help: "macOS asks for an administrator password to run this.")

    /// Deletes `files` as root. Every file must be inside `folder`, and names that would need
    /// escaping in the shell command are left out. Nil when nothing's left to remove.
    static func administratorRemove(_ files: [URL], inside folder: URL, prompt: String) -> CleanAction? {
        let guardrail = PathGuard(allowedRoots: [folder])
        let paths = files.filter(guardrail.isAllowed).map(\.path)
            .filter { !$0.contains("'") && !$0.contains("\"") && !$0.contains("\\") }
        guard !paths.isEmpty else { return nil }
        return administrator("/bin/rm -rf -- " + paths.map { "'\($0)'" }.joined(separator: " "), prompt: prompt)
    }

    /// Runs a shell command as root, after macOS asks for an administrator password.
    static func administrator(_ command: String, prompt: String) -> CleanAction {
        .command(executable: "/usr/bin/osascript", arguments: Shell.administratorArguments(command, prompt: prompt))
    }

    // MARK: Names

    /// Apple's caches: `com.apple.*`, plus services that name their folder plainly.
    static func isApple(_ name: String) -> Bool {
        name.lowercased().hasPrefix("com.apple.") || appleNames.contains(name)
    }

    static let appleNames: Set<String> = [
        "AMSDataMigratorTool", "ARFileCache", "EnergyKit", "GameKit", "GeoServices", "LSMImageCache", "Maps",
        "PassKit", "PFSceneTaxonomyData.index", "SharedImageCache", "SiriEntityCache", "SiriTTS", "TrickPlay",
        "askpermissiond", "embeddedBinaryValidationUtility", "familycircled", "icloudmailagent", "knowledge-agent",
        "mbuseragent", "tvapp_bag", "walletAvailabilityCheckTool",
    ]

    /// Caches that hold more than throwaway data, or that macOS is using right now.
    static let leftAlone: Set<String> = [
        "CloudKit", "FamilyCircle", "TemporaryItems", "com.apple.bird", "com.apple.nsurlsessiond",
        "com.apple.HomeKit", "com.apple.homed", "com.apple.containermanagerd", "com.apple.akd",
    ]

    /// Updates apps downloaded with electron-updater (`notion-updater`) or Squirrel
    /// (`com.example.App.ShipIt`), with the app's name for the title.
    static func updateDownloadApp(_ name: String) -> String? {
        if name.hasSuffix("-updater"), name.count > "-updater".count {
            return String(name.dropLast("-updater".count))
                .split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
        if name.hasSuffix(".ShipIt") {
            return UninstallerCleaner.displayName(String(name.dropLast(".ShipIt".count)))
        }
        return nil
    }
}
