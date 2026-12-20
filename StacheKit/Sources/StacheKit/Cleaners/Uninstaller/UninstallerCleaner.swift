import CoreServices
import Foundation

/// Removes apps together with their settings, caches and support files, and finds
/// files left behind by apps that are no longer installed.
///
/// It runs in two parts: `.apps` measures installed apps for the All Apps page, and
/// `.leftovers` is the App Leftovers page. `.both` does everything in one scan.
///
/// Files are matched to apps by bundle ID: `~/Library/Caches/com.example.App` belongs to
/// the app `com.example.App`, and so does `com.example.App.helper`, unless another
/// installed app has the longer ID. Folders named after the app (`Application Support/Example`)
/// are matched too, but only when removing that app, never as leftovers.
public struct UninstallerCleaner: Cleaner {
    public enum Part: Sendable {
        /// Installed apps, each with what removing it takes. Not clutter, so not counted as cleanable.
        case apps
        /// Files from apps that are no longer installed.
        case leftovers
        case both
    }

    public let part: Part
    public let relatedApps: [RelatedApp] = []

    public var id: String {
        switch part {
        case .apps: "apps"
        case .leftovers: "app-leftovers"
        case .both: "uninstaller"
        }
    }

    public var title: String {
        switch part {
        case .apps: "Apps"
        case .leftovers: "App Leftovers"
        case .both: "Uninstaller"
        }
    }

    public var symbol: String {
        switch part {
        case .apps: "app.dashed"
        case .leftovers: "questionmark.folder"
        case .both: "xmark.bin"
        }
    }

    public enum Category {
        public static let apps = "apps"
        public static let leftovers = "leftovers"
    }

    public var categories: [CleanCategory] {
        switch part {
        case .apps: Self.allCategories.filter { $0.id == Category.apps }
        case .leftovers: Self.allCategories.filter { $0.id == Category.leftovers }
        case .both: Self.allCategories
        }
    }

    static let allCategories = [
        CleanCategory(id: Category.apps, title: "Apps",
                      summary: "Each app is removed with its settings, caches and support files. Apps aren't counted as cleanable space.",
                      symbol: "app.dashed", countsAsCleanable: false),
        CleanCategory(id: Category.leftovers, title: "Leftovers",
                      summary: "Settings, caches and saved data from apps that are no longer installed.",
                      symbol: "questionmark.folder"),
    ]

    /// What the uninstaller asks of macOS. `live` in the app, fakes in tests.
    public struct System: Sendable {
        /// Bundle IDs of every app Spotlight knows about, anywhere on disk. Nil if Spotlight can't answer.
        public var installedBundleIDs: @Sendable () async -> Set<String>?
        /// Paths of running executables.
        public var runningExecutables: @Sendable () async -> [String]
        public var lastUsed: @Sendable (URL) -> Date?
        /// Whether Stache can read other apps' containers (needs Full Disk Access).
        public var canReadContainers: @Sendable () -> Bool
        /// Whether an app bundle can be moved. App Management access and ownership decide it.
        public var canModify: @Sendable (URL) -> Bool

        public init(
            installedBundleIDs: @escaping @Sendable () async -> Set<String>?,
            runningExecutables: @escaping @Sendable () async -> [String],
            lastUsed: @escaping @Sendable (URL) -> Date?,
            canReadContainers: @escaping @Sendable () -> Bool,
            canModify: @escaping @Sendable (URL) -> Bool
        ) {
            self.installedBundleIDs = installedBundleIDs
            self.runningExecutables = runningExecutables
            self.lastUsed = lastUsed
            self.canReadContainers = canReadContainers
            self.canModify = canModify
        }

        public static func live(home: URL) -> System {
            System(
                installedBundleIDs: { await Spotlight.appBundleIDs() },
                runningExecutables: { await RunningProcesses.executables() },
                lastUsed: Spotlight.lastUsed,
                // The Trash is protected the same way, and reading it never prompts.
                canReadContainers: { (try? FileManager.default.contentsOfDirectory(atPath: home.appending(path: ".Trash").path)) != nil },
                canModify: { access($0.path, W_OK) == 0 })
        }
    }

    let home: URL
    let applicationFolders: [URL]
    let system: System

    /// - Parameters:
    ///   - applicationFolders: Where apps are listed from. Defaults to `/Applications` and `~/Applications`.
    public init(_ part: Part = .both, home: URL = FileManager.default.homeDirectoryForCurrentUser,
                applicationFolders: [URL]? = nil, system: System? = nil) {
        self.part = part
        self.home = home
        self.applicationFolders = applicationFolders ?? [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
        self.system = system ?? .live(home: home)
    }

    private var library: URL { home.appending(path: "Library") }

    /// Bundle IDs that always count as installed: Stache itself, even when run from a build folder.
    static let alwaysInstalled: Set<String> = ["com.joeyscarim.stache"]

    public var allowedRoots: [URL] {
        (part == .leftovers ? [] : applicationFolders) + Self.locations.map { library.appending(path: $0.folder) }
    }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([ScanSource("apps", findings: { await findAll() })])
    }

    // MARK: Library locations

    enum Naming: Sendable {
        /// The name is the bundle ID: `Caches/com.example.App`.
        case bundleID
        /// `Preferences/ByHost/com.example.App.<hardware UUID>.plist`.
        case byHost
        /// May start with a team ID or "group.": `Group Containers/ABCDE12345.com.example`.
        case container
    }

    struct Location: Sendable {
        var folder: String
        var kind: String
        var naming: Naming = .bundleID
        /// Matched by app name too, like `Application Support/Example`, when removing an installed app.
        var byName = false
        /// Protected by macOS: only readable with Full Disk Access.
        var isProtected = false
    }

    static let locations: [Location] = [
        Location(folder: "Preferences", kind: "Preferences"),
        Location(folder: "Preferences/ByHost", kind: "Preferences", naming: .byHost),
        Location(folder: "Application Support", kind: "Application Support", byName: true),
        Location(folder: "Caches", kind: "Caches", byName: true),
        Location(folder: "Logs", kind: "Logs", byName: true),
        Location(folder: "Containers", kind: "Container", naming: .container, isProtected: true),
        Location(folder: "Group Containers", kind: "Group Container", naming: .container, isProtected: true),
        Location(folder: "Application Scripts", kind: "Scripts", naming: .container),
        Location(folder: "Saved Application State", kind: "Saved Windows"),
        Location(folder: "HTTPStorages", kind: "Web Data"),
        Location(folder: "WebKit", kind: "Web Data"),
        Location(folder: "Cookies", kind: "Cookies"),
        Location(folder: "LaunchAgents", kind: "Launch Agent"),
    ]

    /// A file or folder in `~/Library` named after a bundle ID (or an app's name).
    struct LibraryEntry {
        var url: URL
        var location: Location
        /// The bundle ID it's named after, if it's named after one.
        var key: String?
    }

    func libraryEntries() -> [LibraryEntry] {
        Self.locations.flatMap { location in
            LocalFiles.contents(of: library.appending(path: location.folder)).compactMap { url -> LibraryEntry? in
                // Preferences/ByHost is its own location.
                if location.folder == "Preferences", url.lastPathComponent == "ByHost" { return nil }
                let key = Self.bundleID(fromName: url.lastPathComponent, naming: location.naming)
                guard key != nil || location.byName else { return nil }
                return LibraryEntry(url: url, location: location, key: key)
            }
        }
    }

    /// "com.example.App.plist" → "com.example.App". Nil when the name isn't a bundle ID.
    static func bundleID(fromName name: String, naming: Naming) -> String? {
        var key = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where key.hasSuffix(suffix) {
            key = String(key.dropLast(suffix.count))
        }
        var parts = key.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        switch naming {
        case .bundleID:
            break
        case .byHost:
            guard parts.count > 1, parts.last?.wholeMatch(of: /[0-9A-Fa-f-]{12,36}/) != nil else { return nil }
            parts.removeLast()
        case .container:
            if parts.count >= 3, parts[0] == "group" || parts[0].wholeMatch(of: /[A-Z0-9]{10}/) != nil {
                parts.removeFirst()
            }
        }
        key = parts.joined(separator: ".")
        return isBundleID(key) ? key : nil
    }

    static func isBundleID(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+/) != nil
    }

    static func isApple(_ bundleID: String) -> Bool {
        bundleID.lowercased().hasPrefix("com.apple.")
    }

    /// The installed app a bundle-ID-named file belongs to: the longest installed ID that's
    /// the same as `key` or a dot-separated prefix of it.
    static func owner(of key: String, installed: Set<String>) -> String? {
        var candidate = key
        while true {
            if installed.contains(candidate) { return candidate }
            guard let dot = candidate.lastIndex(of: ".") else { return nil }
            candidate = String(candidate[..<dot])
        }
    }

    // MARK: Scanning

    func findAll() async -> ScanFindings {
        let apps = installedApps()
        async let spotlightIDs = system.installedBundleIDs()
        async let running = system.runningExecutables()
        let entries = libraryEntries()
        let canReadContainers = system.canReadContainers()
        let spotlight = await spotlightIDs
        let installed = Set(apps.map(\.bundleID)).union(spotlight ?? []).union(Self.alwaysInstalled)

        var notices: [String] = []
        var skippedContainers = false
        func removable(_ entries: [LibraryEntry]) -> [URL] {
            entries.compactMap { entry in
                if entry.location.isProtected && !canReadContainers {
                    skippedContainers = true
                    return nil
                }
                return entry.url
            }
        }

        // Apps
        let runningPaths = await running
        var needsAppManagement = false
        var candidates: [Candidate] = []
        let claimed = entriesByOwner(entries, installed: installed)
        for app in apps where part != .leftovers {
            let related = claimed[app.bundleID, default: []] + entriesByName(entries, app: app)
            let files = removable(related)
            var disabled: String?
            if Self.alwaysInstalled.contains(app.bundleID) {
                disabled = "This is Stache."
            } else if runningPaths.contains(where: { $0.hasPrefix(app.url.path + "/") }) {
                disabled = "Open. Quit it first."
            } else if !system.canModify(app.url) {
                if Self.isOwnedByRoot(app.url) {
                    disabled = "Installed for all users. Move it to the Trash in Finder, then remove its leftovers on App Leftovers."
                } else {
                    disabled = "Needs App Management access to remove apps."
                    needsAppManagement = true
                }
            }
            var badges: [Badge] = []
            if LocalFiles.exists(app.url.appending(path: "Contents/_MASReceipt")) {
                badges.append(Badge("App Store", help: "You can download it again from the App Store."))
            }
            let details = [app.version.map { "Version \($0)" },
                           files.isEmpty ? nil : (files.count == 1 ? "1 related item" : "\(files.count) related items")]
            candidates.append(Candidate(CleanableItem(
                id: app.url.path, categoryID: Category.apps,
                title: app.name, subtitle: details.compactMap { $0 }.joined(separator: " · "),
                symbol: "app", lastUsed: system.lastUsed(app.url), safety: .permanent, badges: badges,
                // The app goes first: if macOS refuses to move it, nothing else is touched.
                action: .files([app.url] + files), disabledReason: disabled)))
        }

        // Leftovers
        if part == .apps {
            // Left to the App Leftovers page.
        } else if spotlight == nil {
            notices.append("Spotlight isn't available, so leftovers from deleted apps weren't checked.")
        } else {
            candidates += leftovers(entries, installed: installed, removable: removable)
        }

        if needsAppManagement {
            notices.append("To remove apps, turn on \(PermissionHolder.name) in System Settings › Privacy & Security › App Management.")
        }
        if skippedContainers {
            notices.append("Apps' containers are left alone. Give \(PermissionHolder.name) Full Disk Access to remove them too.")
        }
        return ScanFindings(candidates, notices: notices)
    }

    /// Every file this page lists as a leftover of a deleted app, or nil if Spotlight can't
    /// say which apps are installed. The Maintenance page leaves these out of its caches and logs.
    public func leftoverFiles() async -> [URL]? {
        guard let spotlight = await system.installedBundleIDs() else { return nil }
        let installed = Set(installedApps().map(\.bundleID)).union(spotlight).union(Self.alwaysInstalled)
        return leftovers(libraryEntries(), installed: installed, removable: { $0.map(\.url) })
            .flatMap { candidate -> [URL] in
                if case .files(let urls) = candidate.item.action { return urls }
                return []
            }
    }

    // MARK: Apps

    public struct InstalledApp: Sendable, Hashable, Identifiable {
        /// The app's path, which is also its item's ID in the scan.
        public var id: String { url.path }
        public var url: URL
        public var bundleID: String
        public var name: String
        public var version: String?
    }

    /// Apps in the application folders, and one folder down (like `/Applications/Utilities`).
    /// Reads only Info.plists, so it's quick: the scan takes longer because it measures each app.
    public func installedApps() -> [InstalledApp] {
        func apps(in folder: URL, depth: Int) -> [URL] {
            LocalFiles.folders(in: folder).flatMap { url -> [URL] in
                if url.pathExtension == "app" { return [url] }
                return depth > 0 ? apps(in: url, depth: depth - 1) : []
            }
        }
        var seen = Set<String>()
        return applicationFolders.flatMap { apps(in: $0, depth: 1) }.compactMap { url in
            guard seen.insert(url.path).inserted,
                  let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist")),
                  let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
            return InstalledApp(url: url, bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent,
                                version: info["CFBundleShortVersionString"] as? String)
        }
    }

    private func entriesByOwner(_ entries: [LibraryEntry], installed: Set<String>) -> [String: [LibraryEntry]] {
        var byOwner: [String: [LibraryEntry]] = [:]
        for entry in entries {
            guard let key = entry.key, let owner = Self.owner(of: key, installed: installed) else { continue }
            byOwner[owner, default: []].append(entry)
        }
        return byOwner
    }

    /// Folders named exactly after the app, like `Application Support/Example`.
    private func entriesByName(_ entries: [LibraryEntry], app: InstalledApp) -> [LibraryEntry] {
        let name = app.name
        guard name.count >= 3 else { return [] }
        return entries.filter { $0.key == nil && $0.location.byName && $0.url.lastPathComponent == name }
    }

    static func isOwnedByRoot(_ url: URL) -> Bool {
        let owner = (try? FileManager.default.attributesOfItem(atPath: url.path)[.ownerAccountID]) as? NSNumber
        return owner?.intValue == 0 && getuid() != 0
    }

    // MARK: Leftovers

    /// Files named after bundle IDs that no installed app owns, grouped per app. A group is
    /// only listed when something shows it came from an app with windows (a container,
    /// saved window state, or window positions in its preferences), so files written by
    /// command-line tools and system services aren't mistaken for leftovers.
    func leftovers(_ entries: [LibraryEntry], installed: Set<String>, removable: ([LibraryEntry]) -> [URL]) -> [Candidate] {
        // Installed IDs and every dot-prefix of them, like "com.example" for "com.example.App".
        var installedPrefixes = Set<String>()
        for id in installed {
            var parts = id.split(separator: ".")
            while !parts.isEmpty {
                installedPrefixes.insert(parts.joined(separator: "."))
                parts.removeLast()
            }
        }

        let orphans = entries.filter { entry in
            guard let key = entry.key else { return false }
            return !Self.isApple(key) && Self.owner(of: key, installed: installed) == nil && !installedPrefixes.contains(key)
        }

        // Group "com.example.App.helper" under "com.example.App".
        var groups: [String: [LibraryEntry]] = [:]
        for entry in orphans.sorted(by: { $0.key!.count < $1.key!.count }) {
            let key = entry.key!
            let root = Self.owner(of: key, installed: Set(groups.keys)) ?? key
            groups[root, default: []].append(entry)
        }

        return groups.compactMap { bundleID, group in
            guard group.contains(where: Self.showsAnApp) else { return nil }
            let files = removable(group)
            guard !files.isEmpty else { return nil }
            let kinds = NSOrderedSet(array: Self.locations.map(\.kind).filter { kind in group.contains { $0.location.kind == kind } })
                .array as? [String] ?? []
            return Candidate(CleanableItem(
                id: "leftover:\(bundleID)", categoryID: Category.leftovers,
                title: Self.displayName(bundleID), subtitle: ([bundleID] + kinds).joined(separator: " · "),
                symbol: "questionmark.app.dashed", lastUsed: files.compactMap(LocalFiles.modificationDate).max(),
                safety: .permanent, action: .files(files)))
        }
    }

    static func showsAnApp(_ entry: LibraryEntry) -> Bool {
        switch entry.location.folder {
        case "Containers", "Saved Application State", "Application Scripts":
            return true
        case "Preferences":
            guard let prefs = NSDictionary(contentsOf: entry.url) as? [String: Any] else { return false }
            return prefs.keys.contains { key in
                key.hasPrefix("NSWindow Frame") || key.hasPrefix("NSSplitView Subview Frames")
                    || key.hasPrefix("NSToolbar Configuration") || key == "SUEnableAutomaticChecks" || key == "SULastCheckTime"
            }
        default:
            return false
        }
    }

    /// "com.hnc.Discord" → "Discord", "com.spotify.client" → "Spotify", "com.example.cypress" → "Cypress".
    static func displayName(_ bundleID: String) -> String {
        let parts = bundleID.split(separator: ".").map(String.init)
        let generic: Set<String> = ["app", "mac", "macos", "osx", "client", "desktop", "application", "main"]
        guard var name = parts.last else { return bundleID }
        if generic.contains(name.lowercased()), parts.count >= 2 {
            name = parts[parts.count - 2]
        }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

/// Spotlight lookups for apps.
public enum Spotlight {
    /// Bundle IDs of every app Spotlight has indexed, or nil if it can't answer.
    public static func appBundleIDs() async -> Set<String>? {
        await apps().map { Set($0.keys) }
    }

    /// Every app Spotlight has indexed, by bundle ID, or nil if it can't answer.
    public static func apps() async -> [String: URL]? {
        guard let output = try? await Shell.run("/usr/bin/mdfind", [
            "-attr", "kMDItemCFBundleIdentifier", "kMDItemContentType == \"com.apple.application-bundle\"",
        ]), output.status == 0 else { return nil }
        let apps = parseApps(output.text)
        return apps.isEmpty ? nil : apps
    }

    static func parseBundleIDs(_ text: String) -> Set<String> {
        Set(parseApps(text).keys)
    }

    /// Lines look like "/Applications/Example.app   kMDItemCFBundleIdentifier = com.example.App".
    /// When an app is installed twice, the one in /Applications wins.
    static func parseApps(_ text: String) -> [String: URL] {
        var apps: [String: URL] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let range = line.range(of: "kMDItemCFBundleIdentifier = ", options: .backwards) else { continue }
            let id = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
            let path = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !id.isEmpty, id != "(null)", !path.isEmpty else { continue }
            if apps[id] == nil || path.hasPrefix("/Applications/") {
                apps[id] = URL(fileURLWithPath: path)
            }
        }
        return apps
    }

    /// When an app was last opened, as Spotlight recorded it.
    public static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

public enum RunningProcesses {
    /// The executable path of every running process.
    public static func executables() async -> [String] {
        guard let output = try? await Shell.run("/bin/ps", ["-Axww", "-o", "comm="]), output.status == 0 else { return [] }
        return output.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Bundle IDs of running apps, and of apps whose helpers are running.
    public static func appBundleIDs() async -> Set<String> {
        Set(appPaths(in: await executables()).compactMap { path in
            NSDictionary(contentsOfFile: path + "/Contents/Info.plist")?["CFBundleIdentifier"] as? String
        })
    }

    /// "/Applications/A.app/Contents/Frameworks/B.app/Contents/MacOS/B" → both apps' paths.
    static func appPaths(in executables: [String]) -> Set<String> {
        var paths = Set<String>()
        for executable in executables {
            var searchStart = executable.startIndex
            while let range = executable.range(of: ".app/", range: searchStart..<executable.endIndex) {
                paths.insert(String(executable[..<range.lowerBound]) + ".app")
                searchStart = range.upperBound
            }
        }
        return paths
    }
}
