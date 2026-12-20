import Foundation

public struct BrewFormula: Sendable, Hashable {
    public var name: String
    public var summary: String?
    public var installedVersions: [String]
    public var linkedVersion: String?
    public var latestVersion: String?
    public var isOutdated: Bool
    public var isInstalledOnRequest: Bool
    public var dependencies: [String]

    public init(name: String, summary: String? = nil, installedVersions: [String], linkedVersion: String? = nil,
                latestVersion: String? = nil, isOutdated: Bool = false, isInstalledOnRequest: Bool = true,
                dependencies: [String] = []) {
        self.name = name
        self.summary = summary
        self.installedVersions = installedVersions
        self.linkedVersion = linkedVersion
        self.latestVersion = latestVersion
        self.isOutdated = isOutdated
        self.isInstalledOnRequest = isInstalledOnRequest
        self.dependencies = dependencies
    }
}

public struct BrewCask: Sendable, Hashable {
    public var token: String
    public var name: String
    public var summary: String?
    public var installedVersion: String?
    public var latestVersion: String?
    public var isOutdated: Bool
    /// Where the cask's apps were installed, like /Applications/Ghostty.app.
    public var appPaths: [URL]
    /// The app updates itself, so `brew outdated` leaves it out.
    public var autoUpdates: Bool

    public init(token: String, name: String, summary: String? = nil, installedVersion: String? = nil,
                latestVersion: String? = nil, isOutdated: Bool = false, appPaths: [URL] = [], autoUpdates: Bool = false) {
        self.token = token
        self.name = name
        self.summary = summary
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.isOutdated = isOutdated
        self.appPaths = appPaths
        self.autoUpdates = autoUpdates
    }
}

public struct BrewInventory: Sendable {
    public var formulae: [BrewFormula]
    public var casks: [BrewCask]
}

/// What Homebrew has installed. `Brew` in the app, a fake in tests.
public protocol HomebrewProviding: Sendable {
    /// The `brew` executable, or nil if Homebrew isn't installed.
    var executable: String? { get }
    var prefix: URL { get }
    var cache: URL { get }
    func inventory() async throws -> BrewInventory
    /// Formulae installed only as dependencies that nothing needs anymore.
    func unneeded() async throws -> [String]
}

public struct Brew: HomebrewProviding {
    public let executable: String?
    public let prefix: URL
    public let cache: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let candidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
        let found = candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
        executable = found
        prefix = URL(fileURLWithPath: found.map { ($0 as NSString).deletingLastPathComponent } ?? "/opt/homebrew/bin")
            .deletingLastPathComponent()
        if let custom = ProcessInfo.processInfo.environment["HOMEBREW_CACHE"], !custom.isEmpty {
            cache = URL(fileURLWithPath: custom)
        } else {
            cache = home.appending(path: "Library/Caches/Homebrew")
        }
    }

    /// Runs brew without its auto-update, which can take a long time.
    public static func command(_ brew: String, _ arguments: [String]) -> CleanAction {
        .command(executable: "/usr/bin/env",
                 arguments: ["HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1", brew] + arguments)
    }

    func run(_ arguments: [String]) async throws -> Shell.Output {
        guard let executable else { throw BrewError.notInstalled }
        guard case .command(let env, let args) = Self.command(executable, arguments) else { fatalError() }
        let output = try await Shell.run(env, args)
        guard output.status == 0 else { throw BrewError.failed(output.errorText) }
        return output
    }

    public func inventory() async throws -> BrewInventory {
        try Self.parseInventory(try await run(["info", "--json=v2", "--installed"]).data)
    }

    public func unneeded() async throws -> [String] {
        Self.parseAutoremove(try await run(["autoremove", "--dry-run"]).text)
    }

    // MARK: Parsing

    public static func parseInventory(_ json: Data) throws -> BrewInventory {
        struct Info: Decodable {
            var formulae: [Formula]
            var casks: [Cask]
        }
        struct Formula: Decodable {
            struct Installed: Decodable {
                struct Dependency: Decodable { var full_name: String }
                var version: String
                var installed_on_request: Bool?
                var runtime_dependencies: [Dependency]?
            }
            struct Versions: Decodable { var stable: String? }
            var name: String
            var desc: String?
            var outdated: Bool?
            var installed: [Installed]
            var linked_keg: String?
            var versions: Versions?
        }
        struct Cask: Decodable {
            var token: String
            var name: [String]?
            var desc: String?
            var version: String?
            var installed: String?
            var outdated: Bool?
            var auto_updates: Bool?
            var artifacts: [Artifact]?
        }
        /// Cask artifacts are a mixed bag; only `{"app": [...], "target": "/Applications/X.app"}` matters here.
        struct Artifact: Decodable {
            var app: [AppName]?
            var target: String?
            enum AppName: Decodable {
                case name(String)
                case other
                init(from decoder: Decoder) throws {
                    let container = try decoder.singleValueContainer()
                    self = (try? container.decode(String.self)).map(AppName.name) ?? .other
                }
            }
        }

        let info = try JSONDecoder().decode(Info.self, from: json)
        let formulae = info.formulae.map { formula in
            BrewFormula(
                name: formula.name,
                summary: formula.desc,
                installedVersions: formula.installed.map(\.version),
                linkedVersion: formula.linked_keg,
                latestVersion: formula.versions?.stable,
                isOutdated: formula.outdated ?? false,
                isInstalledOnRequest: formula.installed.contains { $0.installed_on_request ?? false },
                dependencies: Array(Set(formula.installed.flatMap { ($0.runtime_dependencies ?? []).map(\.full_name) })))
        }
        let casks = info.casks.map { cask in
            let apps = (cask.artifacts ?? []).compactMap { artifact -> URL? in
                guard artifact.app != nil else { return nil }
                if let target = artifact.target { return URL(fileURLWithPath: target) }
                if case .name(let name)? = artifact.app?.first { return URL(fileURLWithPath: "/Applications/\(name)") }
                return nil
            }
            return BrewCask(
                token: cask.token, name: cask.name?.first ?? cask.token, summary: cask.desc,
                installedVersion: cask.installed, latestVersion: cask.version,
                isOutdated: cask.outdated ?? false, appPaths: apps, autoUpdates: cask.auto_updates ?? false)
        }
        return BrewInventory(formulae: formulae, casks: casks)
    }

    /// `brew autoremove --dry-run` prints a "==> Would autoremove N unneeded formulae:" heading,
    /// then one name per line.
    public static func parseAutoremove(_ text: String) -> [String] {
        text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("==>") && !$0.contains(" ") }
    }
}

public enum BrewError: LocalizedError {
    case notInstalled
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: "Homebrew isn't installed."
        case .failed(let message): message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
