import Foundation

/// Homebrew's download cache, old versions, unneeded dependencies, casks whose app was
/// deleted, and the formulae and casks you installed, with their sizes.
public struct HomebrewCleaner: Cleaner {
    public let id = "homebrew"
    public let title = "Homebrew"
    public let symbol = "mug"
    public let relatedApps: [RelatedApp] = []

    public enum Category {
        public static let deletedApps = "deleted-apps"
        public static let cleanup = "cleanup"
        public static let unneeded = "unneeded"
        public static let formulae = "formulae"
        public static let casks = "casks"
    }

    public let categories = [
        CleanCategory(id: Category.deletedApps, title: "Deleted Apps",
                      summary: "Apps installed with Homebrew and since deleted outside it. Homebrew still lists them, and brew upgrade tries to update them. Removed with brew uninstall --cask.",
                      symbol: "questionmark.app.dashed"),
        CleanCategory(id: Category.cleanup, title: "Cleanup",
                      summary: "Downloaded bottles and old versions Homebrew keeps around after upgrades.",
                      symbol: "sparkles"),
        CleanCategory(id: Category.unneeded, title: "Unneeded Dependencies",
                      summary: "Installed only for something you've since removed. Nothing uses them now.",
                      symbol: "link.badge.plus"),
        CleanCategory(id: Category.formulae, title: "Formulae",
                      summary: "Command-line tools you installed. Removed with brew uninstall.",
                      symbol: "terminal"),
        CleanCategory(id: Category.casks, title: "Casks",
                      summary: "Apps you installed with Homebrew. Removed with brew uninstall --cask.",
                      symbol: "macwindow"),
    ]

    let brew: HomebrewProviding

    public init(brew: HomebrewProviding = Brew()) {
        self.brew = brew
    }

    public var allowedRoots: [URL] { [brew.cache] }
    public var claimedPaths: [URL] { [brew.cache] }

    public func scan() -> AsyncStream<ScanEvent> {
        guard let executable = brew.executable else {
            return AsyncStream { continuation in
                continuation.yield(.notice("Homebrew isn't installed. Get it at brew.sh."))
                continuation.finish()
            }
        }
        return ScanStream.run([
            ScanSource("the download cache") { findDownloadCache() },
            ScanSource("installed packages") { try await findPackages(executable) },
            ScanSource("unneeded dependencies") { try await findUnneeded(executable) },
        ])
    }

    // MARK: Cleanup

    func findDownloadCache() -> [Candidate] {
        let entries = LocalFiles.contents(of: brew.cache)
        guard !entries.isEmpty else { return [] }
        return [Candidate(CleanableItem(
            id: brew.cache.path, categoryID: Category.cleanup,
            title: "Download cache", subtitle: "Bottles, casks and API data. Downloaded again when needed",
            symbol: "arrow.down.circle", lastUsed: LocalFiles.newestModification(in: brew.cache),
            safety: .redownloads, action: .files(entries)))]
    }

    // MARK: Packages

    func findPackages(_ executable: String) async throws -> [Candidate] {
        let inventory = try await brew.inventory()
        let cellar = brew.prefix.appending(path: "Cellar")
        let caskroom = brew.prefix.appending(path: "Caskroom")

        // How many installed formulae depend on each formula.
        var dependents: [String: Int] = [:]
        for formula in inventory.formulae {
            for dependency in formula.dependencies {
                let name = dependency.split(separator: "/").last.map(String.init) ?? dependency
                dependents[name, default: 0] += 1
            }
        }

        var candidates: [Candidate] = []
        for formula in inventory.formulae {
            let kegs = LocalFiles.folders(in: cellar.appending(path: formula.name))
            if let old = oldVersions(of: formula, kegs: kegs, executable: executable) {
                candidates.append(old)
            }
            guard formula.isInstalledOnRequest else { continue }

            var badges: [Badge] = []
            if formula.isOutdated {
                badges.append(Self.updateBadge(latest: formula.latestVersion))
            }
            if let count = dependents[formula.name], count > 0 {
                badges.append(Badge(count == 1 ? "Needed by 1" : "Needed by \(count)", tone: .warning,
                                    help: "Other installed formulae depend on this, so brew will refuse to remove it."))
            }
            let version = formula.linkedVersion ?? formula.installedVersions.last
            candidates.append(Candidate(CleanableItem(
                id: "formula:\(formula.name)", categoryID: Category.formulae,
                title: formula.name + (version.map { " \($0)" } ?? ""), subtitle: formula.summary,
                symbol: "terminal", safety: .redownloads, badges: badges,
                action: Brew.command(executable, ["uninstall", "--formula", formula.name])),
                measure: [cellar.appending(path: formula.name)]))
        }

        for cask in inventory.casks {
            let apps = cask.appPaths.filter(LocalFiles.exists)
            // The app is gone, so only Homebrew's record of it is left.
            let isDeleted = !cask.appPaths.isEmpty && apps.isEmpty
            var badges: [Badge] = []
            if cask.isOutdated && !isDeleted {
                badges.append(Self.updateBadge(latest: cask.latestVersion))
            }
            candidates.append(Candidate(CleanableItem(
                id: "cask:\(cask.token)", categoryID: isDeleted ? Category.deletedApps : Category.casks,
                title: cask.name + (cask.installedVersion.map { " \($0)" } ?? ""),
                subtitle: cask.summary ?? cask.token,
                symbol: isDeleted ? "questionmark.app.dashed" : "macwindow", lastUsed: apps.compactMap(Self.lastOpened).max(),
                safety: .redownloads, badges: badges,
                action: Brew.command(executable, ["uninstall", "--cask", cask.token])),
                measure: [caskroom.appending(path: cask.token)] + apps))
        }
        return candidates
    }

    /// Kegs other than the one in use, which `brew cleanup <name>` removes.
    private func oldVersions(of formula: BrewFormula, kegs: [URL], executable: String) -> Candidate? {
        guard kegs.count > 1 else { return nil }
        let keep = formula.linkedVersion
            ?? kegs.map(\.lastPathComponent).max { $0.compare($1, options: .numeric) == .orderedAscending }
        let old = kegs.filter { $0.lastPathComponent != keep }
        guard !old.isEmpty else { return nil }
        return Candidate(CleanableItem(
            id: "old:\(formula.name)", categoryID: Category.cleanup,
            title: "Old \(formula.name) versions",
            subtitle: old.map(\.lastPathComponent).joined(separator: ", ") + (keep.map { " (keeping \($0))" } ?? ""),
            symbol: "clock.arrow.circlepath", safety: .redownloads, badges: [Badge("Old version", tone: .good)],
            action: Brew.command(executable, ["cleanup", formula.name]), isOlderVersion: true),
            measure: old)
    }

    func findUnneeded(_ executable: String) async throws -> [Candidate] {
        let cellar = brew.prefix.appending(path: "Cellar")
        return try await brew.unneeded().map { name in
            Candidate(CleanableItem(
                id: "unneeded:\(name)", categoryID: Category.unneeded,
                title: name, subtitle: "Installed as a dependency", symbol: "shippingbox",
                safety: .redownloads, badges: [Badge("Not needed", tone: .good)],
                action: Brew.command(executable, ["uninstall", "--formula", name])),
                measure: [cellar.appending(path: name)])
        }
    }

    static func updateBadge(latest: String?) -> Badge {
        Badge("Update available", help: latest.map { "Latest version: \($0)" } ?? "A newer build is available.")
    }

    /// When an app was last opened, from Spotlight's metadata.
    static func lastOpened(_ app: URL) -> Date? {
        guard let item = MDItemCreate(nil, app.path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
