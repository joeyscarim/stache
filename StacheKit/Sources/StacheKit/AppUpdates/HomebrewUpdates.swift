import Foundation

/// An app (cask) or command-line tool (formula) that `brew upgrade` would update.
public struct BrewUpdate: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable { case formula, cask }

    public var id: String { "\(kind.rawValue):\(name)" }
    public var kind: Kind
    /// The formula's name or the cask's token, as brew knows it.
    public var name: String
    /// The cask's app name, like "Zulu JDK 17", or the formula's name.
    public var title: String
    public var summary: String?
    public var installedVersion: String
    public var latestVersion: String
    /// Pinned formulae are left alone by `brew upgrade` until unpinned.
    public var isPinned = false
    /// A formula installed only because another one needs it.
    public var isDependency = false
    /// Where the cask's app is, for its icon and to quit it before updating.
    public var appURL: URL?
    /// The cask runs an installer package, which brew runs with `sudo`.
    public var needsPassword = false

    public init(kind: Kind, name: String, title: String? = nil, summary: String? = nil,
                installedVersion: String, latestVersion: String) {
        self.kind = kind
        self.name = name
        self.title = title ?? name
        self.summary = summary
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
    }

    public var upgradeArguments: [String] { ["upgrade", kind == .cask ? "--cask" : "--formula", name] }
    /// What to run in Terminal, like `brew upgrade --cask zulu@17`.
    public var commandLine: String { (["brew"] + upgradeArguments).joined(separator: " ") }
}

/// What `brew upgrade` or `brew uninstall` did.
public enum BrewRunResult: Sendable, Equatable {
    case done
    /// brew needed `sudo`, which can't ask for a password without a terminal.
    case needsPassword
    case failed(String)
}

/// Asks Homebrew which installed apps and tools have updates, and upgrades them.
///
/// Checking runs `brew update` to refresh Homebrew's package list, then `brew outdated`,
/// so the answer is exactly Homebrew's own. Casks that update themselves (`auto_updates`)
/// are left out, as `brew outdated` does by default; the Apps page updates them through Sparkle instead.
public struct HomebrewUpdates: Sendable {
    let brew: Brew
    /// An app's version, from its Info.plist. Replaceable in tests.
    let appVersion: @Sendable (URL) -> String?

    public init(brew: Brew = Brew(), appVersion: (@Sendable (URL) -> String?)? = nil) {
        self.brew = brew
        self.appVersion = appVersion ?? { url in
            let info = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
            return info?["CFBundleShortVersionString"] as? String
        }
    }

    public var isInstalled: Bool { brew.executable != nil }

    /// `brew update`. Returns why it failed, or nil. A failed update still leaves the last list to check against.
    public func refresh() async -> String? {
        guard let executable = brew.executable else { return BrewError.notInstalled.localizedDescription }
        do {
            let output = try await Shell.run("/usr/bin/env", ["HOMEBREW_NO_ENV_HINTS=1", executable, "update", "--quiet"],
                                             timeout: .seconds(180))
            guard output.status != 0 else { return nil }
            return Self.errorLine(output.errorText) ?? "brew update stopped with error \(output.status)."
        } catch {
            return error.localizedDescription
        }
    }

    /// What `brew outdated` lists, with names and descriptions from `brew info`.
    public func outdated() async throws -> [BrewUpdate] {
        let outdated = try Self.parseOutdated(try await brew.run(["outdated", "--json=v2"]).data)
        guard !outdated.isEmpty else { return [] }
        let formulae = outdated.filter { $0.kind == .formula }.map(\.name)
        let casks = outdated.filter { $0.kind == .cask }.map(\.name)
        var info = Info(formulae: [:], casks: [:])
        if !formulae.isEmpty {
            info.merge(try Self.parseInfo(try await brew.run(["info", "--json=v2", "--formula"] + formulae).data))
        }
        if !casks.isEmpty {
            info.merge(try Self.parseInfo(try await brew.run(["info", "--json=v2", "--cask"] + casks).data))
        }
        return Self.updates(outdated, info: info, appVersion: appVersion)
    }

    /// Runs `brew upgrade` for one app or tool, or for several formulae at once.
    public func upgrade(_ kind: BrewUpdate.Kind, _ names: [String]) async -> BrewRunResult {
        // Just updated by the check, so brew needn't update itself again.
        await perform(["upgrade", kind == .cask ? "--cask" : "--formula"] + names)
    }

    /// Installed casks that put an app somewhere, like Ghostty in /Applications. Reads only
    /// Homebrew's own records, so it's quick and makes no network requests.
    public func caskApps() async throws -> [BrewCask] {
        try Brew.parseInventory(try await brew.run(["info", "--json=v2", "--installed", "--cask"]).data)
            .casks.filter { !$0.appPaths.isEmpty }
    }

    /// `brew uninstall --cask`, so Homebrew stops listing an app that's been removed. Run after
    /// Stache has moved the app away: brew skips an app that's already gone, but still runs the
    /// cask's own uninstall steps and forgets it. Not `--zap`: Stache removes the app's files itself.
    public func uninstallCask(_ token: String) async -> BrewRunResult {
        await perform(["uninstall", "--cask", token])
    }

    private func perform(_ arguments: [String]) async -> BrewRunResult {
        guard let executable = brew.executable else { return .failed(BrewError.notInstalled.localizedDescription) }
        do {
            let output = try await Shell.run("/usr/bin/env", ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1",
                                                              executable] + arguments)
            if output.status == 0 { return .done }
            if Self.askedForPassword(output.errorText + output.text) { return .needsPassword }
            return .failed(Self.errorLine(output.errorText) ?? "brew \(arguments[0]) stopped with error \(output.status).")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: Parsing

    struct Outdated: Equatable {
        var kind: BrewUpdate.Kind
        var name: String
        var installed: String
        var latest: String
        var isPinned: Bool
    }

    struct Info {
        struct Formula { var summary: String?; var isDependency: Bool }
        struct Cask { var title: String?; var summary: String?; var apps: [URL]; var hasInstaller: Bool }
        var formulae: [String: Formula]
        var casks: [String: Cask]

        mutating func merge(_ other: Info) {
            formulae.merge(other.formulae) { $1 }
            casks.merge(other.casks) { $1 }
        }
    }

    static func parseOutdated(_ json: Data) throws -> [Outdated] {
        struct Package: Decodable {
            var name: String
            var installed_versions: [String]
            var current_version: String
            var pinned: Bool?
        }
        struct List: Decodable { var formulae: [Package]; var casks: [Package] }
        let list = try JSONDecoder().decode(List.self, from: json)
        func items(_ packages: [Package], _ kind: BrewUpdate.Kind) -> [Outdated] {
            packages.map { Outdated(kind: kind, name: $0.name, installed: $0.installed_versions.last ?? "",
                                    latest: $0.current_version, isPinned: $0.pinned ?? false) }
        }
        return items(list.formulae, .formula) + items(list.casks, .cask)
    }

    static func parseInfo(_ json: Data) throws -> Info {
        struct Formula: Decodable {
            struct Installed: Decodable { var installed_on_request: Bool? }
            var name: String
            var desc: String?
            var installed: [Installed]
        }
        /// Cask artifacts are a mixed bag; only apps and installers matter here.
        struct Artifact: Decodable {
            var app: [Name]?
            var target: String?
            var pkg: [Name]?
            var installer: [Name]?
            enum Name: Decodable {
                case name(String)
                case other
                init(from decoder: Decoder) throws {
                    self = (try? decoder.singleValueContainer().decode(String.self)).map(Name.name) ?? .other
                }
            }
        }
        struct Cask: Decodable {
            var token: String
            var name: [String]?
            var desc: String?
            var artifacts: [Artifact]?
        }
        struct List: Decodable { var formulae: [Formula]?; var casks: [Cask]? }
        let list = try JSONDecoder().decode(List.self, from: json)

        var info = Info(formulae: [:], casks: [:])
        for formula in list.formulae ?? [] {
            info.formulae[formula.name] = .init(
                summary: formula.desc,
                isDependency: !formula.installed.contains { $0.installed_on_request ?? false })
        }
        for cask in list.casks ?? [] {
            let artifacts = cask.artifacts ?? []
            let apps = artifacts.compactMap { artifact -> URL? in
                guard artifact.app != nil else { return nil }
                if let target = artifact.target { return URL(fileURLWithPath: target) }
                if case .name(let name)? = artifact.app?.first { return URL(fileURLWithPath: "/Applications/\(name)") }
                return nil
            }
            info.casks[cask.token] = .init(
                title: cask.name?.first, summary: cask.desc, apps: apps,
                hasInstaller: artifacts.contains { $0.pkg != nil || $0.installer != nil })
        }
        return info
    }

    /// Joins `brew outdated` with `brew info`, and drops casks whose record is stale: the
    /// app was deleted, or it already updated itself to the new version.
    static func updates(_ outdated: [Outdated], info: Info, appVersion: (URL) -> String?) -> [BrewUpdate] {
        outdated.compactMap { item in
            var update = BrewUpdate(kind: item.kind, name: item.name, installedVersion: item.installed, latestVersion: item.latest)
            update.isPinned = item.isPinned
            switch item.kind {
            case .formula:
                let formula = info.formulae[item.name]
                update.summary = formula?.summary
                update.isDependency = formula?.isDependency ?? false
            case .cask:
                let cask = info.casks[item.name]
                update.title = cask?.title ?? item.name
                update.summary = cask?.summary
                update.needsPassword = cask?.hasInstaller ?? false
                if let apps = cask?.apps, !apps.isEmpty {
                    guard let app = apps.first(where: LocalFiles.exists) else { return nil }
                    update.appURL = app
                    // Cask versions can carry a build after a comma: "3.4.1,2025".
                    let latest = String(item.latest.split(separator: ",").first ?? "")
                    if let current = appVersion(app), !latest.isEmpty,
                       SparkleVersion.compare(current, latest) != .orderedAscending { return nil }
                }
            }
            return update
        }
    }

    /// brew runs `sudo` for installer packages; without a terminal it can't ask for the password.
    static func askedForPassword(_ output: String) -> Bool {
        let text = output.lowercased()
        return text.contains("sudo") && (text.contains("password") || text.contains("terminal is required")
                                         || text.contains("askpass"))
    }

    /// brew's "Error: …" line, or the last line it printed.
    static func errorLine(_ text: String) -> String? {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let line = lines.first { $0.hasPrefix("Error:") } ?? lines.last
        return line.map { $0.hasPrefix("Error: ") ? String($0.dropFirst("Error: ".count)) : $0 }
    }
}
