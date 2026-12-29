import Darwin
import Foundation

/// Like npkill, for every ecosystem: walks your code folders and lists the
/// dependency and build folders inside each project (node_modules, Rust target/,
/// SwiftPM .build, Pods, virtual environments, Gradle, framework caches…).
///
/// A folder only counts when the project marker it belongs to sits next to it,
/// like `package.json` beside `node_modules` or `Cargo.toml` beside `target`, so an
/// unrelated folder that happens to be called `build` or `target` is left alone.
public struct ProjectsCleaner: Cleaner {
    public let id = "projects"
    public let title = "Projects"
    public let symbol = "folder.badge.gearshape"
    public let relatedApps: [RelatedApp] = []

    public enum Category {
        public static let javascript = "javascript"
        public static let apple = "apple"
        public static let rust = "rust"
        public static let python = "python"
        public static let android = "android"
        public static let other = "other"
    }

    public let categories = [
        CleanCategory(id: Category.javascript, title: "JavaScript",
                      summary: "node_modules and framework caches. Run your package manager's install to get them back.",
                      symbol: "curlybraces"),
        CleanCategory(id: Category.apple, title: "Swift and Xcode",
                      summary: "SwiftPM .build folders, CocoaPods, and Xcode build folders kept inside projects.",
                      symbol: "swift"),
        CleanCategory(id: Category.rust, title: "Rust",
                      summary: "Cargo target folders. Rebuilt on the next cargo build.",
                      symbol: "gearshape.2"),
        CleanCategory(id: Category.python, title: "Python",
                      summary: "Virtual environments and tool caches. Recreate environments from your requirements.",
                      symbol: "chevron.left.forwardslash.chevron.right"),
        CleanCategory(id: Category.android, title: "Android, Gradle and Flutter",
                      summary: "Gradle and Flutter build output and caches. Rebuilt on the next build.",
                      symbol: "candybarphone"),
        CleanCategory(id: Category.other, title: "Other",
                      summary: "Elixir, Zig and Terraform build folders and caches.",
                      symbol: "shippingbox"),
    ]

    /// Folders to search. Read each scan, so changes in Settings apply on the next one.
    let roots: @Sendable () -> [URL]
    let home: URL

    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        roots: (@Sendable () -> [URL])? = nil
    ) {
        self.home = home
        self.roots = roots ?? { ProjectFolders.current(home: home) }
    }

    public var allowedRoots: [URL] { roots() }

    public func scan() -> AsyncStream<ScanEvent> {
        let roots = ProjectFolders.unique(roots())
        guard !roots.isEmpty else {
            return AsyncStream { continuation in
                continuation.yield(.notice("No project folders to search. Add yours in Settings → Projects."))
                continuation.finish()
            }
        }
        return ScanStream.run(roots.map { root in
            ScanSource(LocalFiles.abbreviate(root.path, home: home)) { findArtifacts(in: root) }
        })
    }

    // MARK: Finding

    func findArtifacts(in root: URL) -> [Candidate] {
        var found: [Candidate] = []
        var pending: [(path: String, depth: Int)] = [(root.path, 0)]
        while let (directory, depth) = pending.popLast() {
            let entries = Self.listDirectory(directory)
            let names = Set(entries.map(\.name))
            for entry in entries where entry.isDirectory {
                let path = directory + "/" + entry.name
                if let rule = ArtifactRule.match(entry.name, siblings: names, path: path) {
                    found += candidates(for: URL(fileURLWithPath: path), rule: rule, siblings: entries)
                } else if depth < Self.maxDepth, Self.shouldDescend(into: entry.name) {
                    pending.append((path, depth + 1))
                }
            }
        }
        return found
    }

    static let maxDepth = 12

    /// Hidden folders, git data, and bundles never hold projects worth searching.
    static func shouldDescend(into name: String) -> Bool {
        guard !name.hasPrefix(".") else { return false }
        let skippedExtensions = ["app", "xcodeproj", "xcworkspace", "xcassets", "framework", "bundle", "photoslibrary"]
        if let dot = name.lastIndex(of: "."), skippedExtensions.contains(String(name[name.index(after: dot)...])) {
            return false
        }
        return name != "Library"
    }

    /// An Xcode `build` folder often holds one DerivedData per kind of build, like
    /// `build/sim`, `build/device` and `build/unit`, each with its own copy of the Swift
    /// packages. Those are listed one by one under the project, so a stale one can go alone.
    private func candidates(for url: URL, rule: ArtifactRule, siblings: [DirectoryEntry]) -> [Candidate] {
        var whole = candidate(for: url, rule: rule, siblings: siblings)
        // Xcode projects show their app icon, so they're easy to tell apart.
        let icon = rule.category == Category.apple ? ProjectIcon.find(in: url.deletingLastPathComponent()) : nil
        whole.item.icon = icon
        guard rule.splitsIntoParts else { return [whole] }
        let entries = Self.listDirectory(url.path).filter { $0.name != ".DS_Store" }
        let folders = entries.filter(\.isDirectory).map { url.appending(path: $0.name) }
        guard folders.count > 1 else { return [whole] }

        let group = ItemGroup(id: url.path, title: whole.item.title, subtitle: whole.item.subtitle, symbol: whole.item.symbol,
                              icon: icon)
        func part(id: String, title: String, subtitle: String, symbol: String, lastUsed: Date?,
                  badges: [Badge], files: [URL], safety: Safety? = nil) -> Candidate {
            Candidate(CleanableItem(id: id, categoryID: rule.category, title: title, subtitle: subtitle, symbol: symbol,
                                    lastUsed: lastUsed, safety: safety ?? rule.safety, badges: badges, action: .files(files), group: group))
        }
        // "Untouched" describes the project, so each part keeps it; "Recently used" is each part's own.
        let projectBadges = whole.item.badges.filter { $0.text != "Recently used" }
        var parts = folders.map { folder in
            let lastBuilt = Self.lastBuilt(folder)
            let kind = BuildPart(folder)
            return part(id: folder.path, title: folder.lastPathComponent,
                        subtitle: [kind.description, "\(url.lastPathComponent)/\(folder.lastPathComponent)"].compactMap(\.self).joined(separator: " · "),
                        symbol: kind.symbol ?? rule.symbol, lastUsed: lastBuilt,
                        badges: projectBadges + Self.recentlyUsedBadge(lastBuilt), files: [folder], safety: kind.safety)
        }
        // Logs and other loose files at the top of the folder.
        let files = entries.filter { !$0.isDirectory }.map { url.appending(path: $0.name) }
        if !files.isEmpty {
            parts.append(part(
                id: url.path + "#files",
                title: files.count == 1 ? files[0].lastPathComponent : "\(files.count) other files",
                subtitle: files.count == 1 ? url.lastPathComponent : files.map(\.lastPathComponent).sorted().joined(separator: ", "),
                symbol: "doc", lastUsed: files.compactMap(LocalFiles.modificationDate).max(), badges: [], files: files))
        }
        return parts
    }

    /// What a folder inside an Xcode `build` folder holds, when it isn't a build.
    struct BuildPart {
        var description: String?
        var symbol: String?
        var safety: Safety?

        init(_ folder: URL) {
            let names = LocalFiles.contents(of: folder).map(\.lastPathComponent)
            if folder.lastPathComponent == "SourcePackages" || names.contains("workspace-state.json") {
                // Shared by builds through -clonedSourcePackagesDirPath.
                self.init(description: "Swift packages", symbol: "shippingbox", safety: .redownloads)
            } else if !names.isEmpty, names.allSatisfy({ $0.hasSuffix(".xcresult") }) {
                self.init(description: "Test results", symbol: "checklist", safety: .permanent)
            } else {
                self.init(description: nil, symbol: nil, safety: nil)
            }
        }

        init(description: String?, symbol: String?, safety: Safety?) {
            self.description = description
            self.symbol = symbol
            self.safety = safety
        }
    }

    /// When a build folder was last built into: xcodebuild adds a log to `Logs/Build`
    /// on every build, and the folder's own entries change as it writes.
    static func lastBuilt(_ folder: URL) -> Date? {
        let roots = [folder, folder.appending(path: "DerivedData")]
        let logs = roots.map { $0.appending(path: "Logs/Build") }
        return (roots.compactMap(LocalFiles.newestModification) + logs.compactMap(LocalFiles.modificationDate)).max()
    }

    static func recentlyUsedBadge(_ date: Date?) -> [Badge] {
        guard let date, date > Date.now.addingTimeInterval(-recentlyUsedInterval) else { return [] }
        return [Badge("Recently used", tone: .warning,
                      help: "This was built in the last hour. Stop any build using it before cleaning.")]
    }

    private func candidate(for url: URL, rule: ArtifactRule, siblings: [DirectoryEntry]) -> Candidate {
        let project = url.deletingLastPathComponent()
        // When the project itself was last worked on, ignoring generated folders.
        let lastModified = siblings
            .filter { !ArtifactRule.names.contains($0.name) && $0.name != ".DS_Store" }
            .compactMap { LocalFiles.modificationDate(project.appending(path: $0.name)) }
            .max()

        var badges: [Badge] = []
        if let lastModified, let months = Calendar.current.dateComponents([.month], from: lastModified, to: .now).month,
           months >= 3 {
            badges.append(Badge(months >= 12 ? "Untouched \(months / 12)y+" : "Untouched \(months) months", tone: .good,
                                help: "Nothing in this project has changed since \(lastModified.formatted(date: .abbreviated, time: .omitted))."))
        }
        // A build folder written to in the last hour likely belongs to a running dev server or build.
        let artifactModified = LocalFiles.modificationDate(url)
        if let recent = [lastModified, artifactModified].compactMap({ $0 }).max(),
           recent > Date.now.addingTimeInterval(-Self.recentlyUsedInterval) {
            badges.append(Badge("Recently used", tone: .warning,
                                help: "This project changed in the last hour. Stop any dev server or build using it before cleaning."))
        }
        return Candidate(CleanableItem(
            id: url.path, categoryID: rule.category,
            title: Self.projectName(project),
            subtitle: "\(url.lastPathComponent) · \(LocalFiles.abbreviate(project.path, home: home))",
            symbol: rule.symbol, lastUsed: lastModified, safety: rule.safety, badges: badges,
            action: .files([url])))
    }

    static let recentlyUsedInterval: TimeInterval = 60 * 60

    /// Folder names too generic to identify a project on their own.
    static let genericNames: Set<String> = [
        "ios", "android", "macos", "app", "apps", "web", "www", "client", "server", "frontend", "backend",
        "mobile", "api", "src", "site", "docs", "example", "examples", "demo",
    ]

    /// "lookify-app/ios" rather than just "ios".
    static func projectName(_ project: URL) -> String {
        let name = project.lastPathComponent
        guard genericNames.contains(name.lowercased()) else { return name }
        return project.deletingLastPathComponent().lastPathComponent + "/" + name
    }

    // MARK: Listing

    struct DirectoryEntry {
        var name: String
        var isDirectory: Bool
    }

    /// Lists a folder with `readdir`, which reports each entry's type without a
    /// `stat` call. Symlinks are reported as not-directories, so they're never followed.
    static func listDirectory(_ path: String) -> [DirectoryEntry] {
        guard let dir = opendir(path) else { return [] }
        defer { closedir(dir) }
        var entries: [DirectoryEntry] = []
        while let entry = readdir(dir) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            guard name != ".", name != ".." else { continue }
            entries.append(DirectoryEntry(name: name, isDirectory: entry.pointee.d_type == DT_DIR))
        }
        return entries
    }
}

/// A kind of generated folder, and the marker that proves it belongs to a project.
struct ArtifactRule: Sendable {
    var name: String
    /// Files, any of which must sit next to the folder. Empty means the name alone is enough.
    var markers: [String] = []
    /// Extensions, any of which must appear next to the folder (like `xcodeproj`).
    var markerExtensions: [String] = []
    /// A file that must exist inside the folder (like `pyvenv.cfg` in a virtual environment).
    var contains: String?
    var category: String
    var symbol: String
    var safety: Safety
    /// List each folder inside separately, like the DerivedData folders in an Xcode `build`.
    var splitsIntoParts = false

    static let javascript = ["package.json"]
    static let gradle = ["build.gradle", "build.gradle.kts", "settings.gradle", "settings.gradle.kts"]
    static let python = ["pyproject.toml", "requirements.txt", "setup.py", "Pipfile", "uv.lock"]

    typealias C = ProjectsCleaner.Category

    static let all: [ArtifactRule] = [
        ArtifactRule(name: "node_modules", markers: javascript, category: C.javascript, symbol: "shippingbox", safety: .redownloads),
        ArtifactRule(name: ".pnpm-store", category: C.javascript, symbol: "shippingbox", safety: .redownloads),
        ArtifactRule(name: ".next", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".nuxt", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".svelte-kit", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".turbo", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".parcel-cache", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".angular", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".expo", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),
        ArtifactRule(name: ".docusaurus", markers: javascript, category: C.javascript, symbol: "bolt", safety: .rebuilds),

        ArtifactRule(name: ".build", markers: ["Package.swift"], category: C.apple, symbol: "swift", safety: .rebuilds),
        ArtifactRule(name: "Pods", markers: ["Podfile"], category: C.apple, symbol: "shippingbox", safety: .redownloads),
        ArtifactRule(name: "DerivedData", category: C.apple, symbol: "hammer", safety: .rebuilds),
        ArtifactRule(name: "build", markerExtensions: ["xcodeproj", "xcworkspace"], category: C.apple, symbol: "hammer", safety: .rebuilds,
                     splitsIntoParts: true),

        ArtifactRule(name: "target", markers: ["Cargo.toml"], category: C.rust, symbol: "gearshape.2", safety: .rebuilds),

        ArtifactRule(name: ".venv", contains: "pyvenv.cfg", category: C.python, symbol: "cube", safety: .redownloads),
        ArtifactRule(name: "venv", contains: "pyvenv.cfg", category: C.python, symbol: "cube", safety: .redownloads),
        ArtifactRule(name: ".tox", markers: python, category: C.python, symbol: "cube", safety: .rebuilds),
        ArtifactRule(name: ".pytest_cache", category: C.python, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: ".mypy_cache", category: C.python, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: ".ruff_cache", category: C.python, symbol: "tray", safety: .rebuilds),

        ArtifactRule(name: "build", markers: gradle, category: C.android, symbol: "hammer", safety: .rebuilds),
        ArtifactRule(name: ".gradle", markers: gradle, category: C.android, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: ".cxx", markers: gradle, category: C.android, symbol: "cpu", safety: .rebuilds),
        ArtifactRule(name: ".externalNativeBuild", markers: gradle, category: C.android, symbol: "cpu", safety: .rebuilds),
        ArtifactRule(name: ".kotlin", markers: gradle, category: C.android, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: ".dart_tool", markers: ["pubspec.yaml"], category: C.android, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: "build", markers: ["pubspec.yaml"], category: C.android, symbol: "hammer", safety: .rebuilds),

        ArtifactRule(name: "_build", markers: ["mix.exs"], category: C.other, symbol: "hammer", safety: .rebuilds),
        ArtifactRule(name: "deps", markers: ["mix.exs"], category: C.other, symbol: "shippingbox", safety: .redownloads),
        ArtifactRule(name: ".zig-cache", markers: ["build.zig"], category: C.other, symbol: "tray", safety: .rebuilds),
        ArtifactRule(name: "zig-out", markers: ["build.zig"], category: C.other, symbol: "hammer", safety: .rebuilds),
        ArtifactRule(name: ".terraform", category: C.other, symbol: "shippingbox", safety: .redownloads),
    ]

    static let names = Set(all.map(\.name))

    /// The first rule whose name and marker match, if any.
    static func match(_ name: String, siblings: Set<String>, path: String) -> ArtifactRule? {
        guard names.contains(name) else { return nil }
        return all.first { rule in
            guard rule.name == name else { return false }
            if !rule.markers.isEmpty, !rule.markers.contains(where: siblings.contains) { return false }
            if !rule.markerExtensions.isEmpty,
               !siblings.contains(where: { sibling in rule.markerExtensions.contains { sibling.hasSuffix("." + $0) } }) {
                return false
            }
            if let inside = rule.contains, !FileManager.default.fileExists(atPath: path + "/" + inside) { return false }
            return true
        }
    }
}

/// Where Projects searches: your choice in Settings, or common code folders found automatically.
public enum ProjectFolders {
    /// Shared by the app and the `stache` CLI. (Not the app's bundle ID: macOS ignores
    /// a suite named after the app itself.)
    public static var defaults: UserDefaults { UserDefaults(suiteName: "com.joeyscarim.stache.shared") ?? .standard }
    public static let key = "projectFolders"

    static let commonNames = [
        "projects", "Developer", "code", "src", "dev", "repos", "git", "GitHub",
        "Documents/GitHub", "Sites", "workspace", "work",
    ]

    /// Code folders that exist in the home folder.
    public static func detected(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        unique(commonNames.map { home.appending(path: $0) }.filter(LocalFiles.isFolder))
    }

    /// The folders chosen in Settings, or the detected ones if none were chosen.
    public static func current(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        if let saved = defaults.stringArray(forKey: key) {
            return saved.map { URL(fileURLWithPath: $0) }
        }
        return detected(home: home)
    }

    public static func save(_ folders: [URL]?) {
        if let folders {
            defaults.set(folders.map(\.path), forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    /// Drops folders that are the same on disk (like ~/projects and ~/Projects on a
    /// case-insensitive volume) or inside another folder in the list.
    public static func unique(_ folders: [URL]) -> [URL] {
        let resolved = folders.map { URL(fileURLWithPath: PathGuard.canonical($0.path)) }
        var seen = Set<String>()
        let distinct = resolved.filter { seen.insert($0.path.lowercased()).inserted }
        return distinct.filter { folder in
            !distinct.contains { other in
                other != folder && folder.path.lowercased().hasPrefix(other.path.lowercased() + "/")
            }
        }
    }
}
