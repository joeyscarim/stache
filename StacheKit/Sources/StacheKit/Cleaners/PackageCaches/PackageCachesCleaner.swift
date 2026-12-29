import Foundation

/// Download caches kept by package managers and build tools: npm, pnpm, Yarn, Bun, Deno,
/// pip, uv, Poetry, Cargo, Go, Maven, Composer, Bundler and more, the browsers Playwright,
/// Puppeteer and Cypress download, and Docker's images and build cache.
///
/// Caches other pages own are left to them: SwiftPM and CocoaPods (Xcode), Gradle
/// (Android Studio), Hugging Face (AI Agents), Homebrew, and folders inside projects.
public struct PackageCachesCleaner: Cleaner {
    public let id = "package-caches"
    public let title = "Package Caches"
    public let symbol = "shippingbox"
    public let relatedApps: [RelatedApp] = []

    public enum Category {
        public static let javascript = "javascript"
        public static let python = "python"
        public static let rust = "rust"
        public static let go = "go"
        public static let other = "other"
        public static let browsers = "browsers"
        public static let docker = "docker"
    }

    public let categories = [
        CleanCategory(id: Category.javascript, title: "JavaScript",
                      summary: "npm, pnpm, Yarn, Bun and Deno downloads. Installed again on the next install.",
                      symbol: "curlybraces"),
        CleanCategory(id: Category.python, title: "Python",
                      summary: "pip, uv and Poetry downloads and built wheels.",
                      symbol: "chevron.left.forwardslash.chevron.right"),
        CleanCategory(id: Category.rust, title: "Rust",
                      summary: "Crates Cargo downloaded and unpacked for every project.",
                      symbol: "gearshape.2"),
        CleanCategory(id: Category.go, title: "Go",
                      summary: "Downloaded modules and the build cache.",
                      symbol: "hare"),
        CleanCategory(id: Category.other, title: "Other Languages",
                      summary: "Maven, Composer, Bundler, Dart, Hex, Zig and Carthage caches.",
                      symbol: "shippingbox"),
        CleanCategory(id: Category.browsers, title: "Browsers and Tools",
                      summary: "Browsers test tools download, plus Electron and native-module downloads.",
                      symbol: "globe"),
        CleanCategory(id: Category.docker, title: "Docker",
                      summary: "Unused images, stopped containers and build cache. Docker Desktop can take a while to give the space back to macOS.",
                      symbol: "shippingbox.and.arrow.backward"),
    ]

    let home: URL
    let environment: [String: String]
    let tools: Tools

    /// Command-line tools the page uses. `live` in the app, fakes in tests.
    public struct Tools: Sendable {
        /// The `go` executable, used to remove the read-only module cache.
        public var go: String?
        /// The `pnpm` executable, used to prune packages no project uses.
        public var pnpm: String?
        /// Docker's disk usage, or nil if Docker isn't installed.
        public var docker: @Sendable () async -> DockerStatus?

        public init(go: String?, pnpm: String? = nil, docker: @escaping @Sendable () async -> DockerStatus?) {
            self.go = go
            self.pnpm = pnpm
            self.docker = docker
        }

        public static func live(home: URL) -> Tools {
            let environment = ProcessInfo.processInfo.environment
            return Tools(go: Executables.find("go", home: home, extra: ["/usr/local/go/bin"]),
                         pnpm: Executables.find("pnpm", home: home, extra: [
                             environment["PNPM_HOME"], home.appending(path: "Library/pnpm").path,
                             home.appending(path: ".local/share/pnpm").path,
                         ].compactMap { $0 }),
                         docker: { await Docker.status(home: home) })
        }
    }

    /// - Parameters:
    ///   - environment: Read for cache locations like `CARGO_HOME`, `GOPATH` and `XDG_CACHE_HOME`.
    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                environment: [String: String] = ProcessInfo.processInfo.environment,
                tools: Tools? = nil) {
        self.home = home
        self.environment = environment
        self.tools = tools ?? .live(home: home)
    }

    // MARK: Locations

    private func folder(_ key: String) -> URL? {
        guard let value = environment[key], !value.isEmpty else { return nil }
        return URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
    }

    private var caches: URL { home.appending(path: "Library/Caches") }
    private var xdgCache: URL { folder("XDG_CACHE_HOME") ?? home.appending(path: ".cache") }
    private var npm: URL { folder("npm_config_cache") ?? home.appending(path: ".npm") }
    private var pnpmStores: [URL] {
        [folder("XDG_DATA_HOME").map { $0.appending(path: "pnpm/store") } ?? home.appending(path: "Library/pnpm/store"),
         home.appending(path: ".local/share/pnpm/store"), home.appending(path: ".pnpm-store")]
    }
    private var bun: URL { (folder("BUN_INSTALL") ?? home.appending(path: ".bun")).appending(path: "install") }
    private var cargo: URL { folder("CARGO_HOME") ?? home.appending(path: ".cargo") }
    private var goPath: URL { folder("GOPATH") ?? home.appending(path: "go") }
    var goModules: URL { folder("GOMODCACHE") ?? goPath.appending(path: "pkg/mod") }
    private var goBuild: URL { folder("GOCACHE") ?? caches.appending(path: "go-build") }

    /// A cache folder and the folder it sits in, which is what the remover allows.
    struct Place {
        var category: String
        var title: String
        var subtitle: String
        var url: URL
        var symbol: String = "shippingbox"
        var safety: Safety = .redownloads
    }

    var places: [Place] {
        let C = Category.self
        var places: [Place] = [
            // JavaScript
            Place(category: C.javascript, title: "npm cache", subtitle: "Packages npm downloaded", url: npm.appending(path: "_cacache")),
            Place(category: C.javascript, title: "npm logs", subtitle: "Logs from npm commands", url: npm.appending(path: "_logs"), symbol: "doc.text", safety: .permanent),
            Place(category: C.javascript, title: "pnpm metadata cache", subtitle: "Package information pnpm downloaded", url: caches.appending(path: "pnpm")),
            Place(category: C.javascript, title: "Yarn cache", subtitle: "Packages Yarn 1 downloaded", url: caches.appending(path: "Yarn")),
            Place(category: C.javascript, title: "Yarn cache", subtitle: "Packages Yarn 2+ downloaded", url: home.appending(path: ".yarn/berry/cache")),
            Place(category: C.javascript, title: "Bun cache", subtitle: "Packages Bun downloaded", url: bun.appending(path: "cache")),
            Place(category: C.javascript, title: "Deno cache", subtitle: "Modules Deno downloaded", url: caches.appending(path: "deno")),
            Place(category: C.javascript, title: "Corepack", subtitle: "Package manager versions Corepack downloaded", url: xdgCache.appending(path: "node/corepack")),
            Place(category: C.javascript, title: "Expo Go downloads", subtitle: "Expo Go app builds for simulators and emulators",
                  url: home.appending(path: ".expo/expo-go"), symbol: "iphone"),
            Place(category: C.javascript, title: "Expo Android builds", subtitle: "Android app builds Expo installed on emulators",
                  url: home.appending(path: ".expo/android-apk-cache"), symbol: "iphone"),
            Place(category: C.javascript, title: "Expo templates", subtitle: "Project templates `create-expo-app` downloaded",
                  url: home.appending(path: ".expo/template-cache")),
            Place(category: C.javascript, title: "TypeScript type downloads", subtitle: "Types your editor fetched for JavaScript files", url: caches.appending(path: "typescript")),
            // Python
            Place(category: C.python, title: "pip cache", subtitle: "Packages and wheels pip downloaded", url: caches.appending(path: "pip")),
            Place(category: C.python, title: "pip cache", subtitle: "Packages and wheels pip downloaded", url: xdgCache.appending(path: "pip")),
            Place(category: C.python, title: "uv cache", subtitle: "Packages uv downloaded and built", url: folder("UV_CACHE_DIR") ?? xdgCache.appending(path: "uv")),
            Place(category: C.python, title: "Poetry cache", subtitle: "Packages Poetry downloaded", url: caches.appending(path: "pypoetry/cache")),
            Place(category: C.python, title: "Poetry downloads", subtitle: "Built and downloaded package files", url: caches.appending(path: "pypoetry/artifacts")),
            Place(category: C.python, title: "Poetry environments", subtitle: "Virtual environments Poetry made. Recreated by `poetry install`",
                  url: caches.appending(path: "pypoetry/virtualenvs"), symbol: "cube.box", safety: .rebuilds),
            Place(category: C.python, title: "Pipenv cache", subtitle: "Packages Pipenv downloaded", url: caches.appending(path: "pipenv")),
            Place(category: C.python, title: "pre-commit environments", subtitle: "Hook environments pre-commit installed", url: xdgCache.appending(path: "pre-commit")),
            // Rust
            Place(category: C.rust, title: "Cargo registry", subtitle: "Crates downloaded and unpacked from crates.io", url: cargo.appending(path: "registry")),
            Place(category: C.rust, title: "Cargo git dependencies", subtitle: "Crates fetched from git repositories", url: cargo.appending(path: "git")),
            Place(category: C.rust, title: "sccache", subtitle: "Shared compiler cache", url: caches.appending(path: "Mozilla.sccache"), symbol: "hammer", safety: .rebuilds),
            // Go
            Place(category: C.go, title: "Go build cache", subtitle: "Compiled packages, reused between builds", url: goBuild, symbol: "hammer", safety: .rebuilds),
            // Other languages
            Place(category: C.other, title: "Maven repository", subtitle: "Java libraries Maven downloaded", url: home.appending(path: ".m2/repository")),
            Place(category: C.other, title: "Composer cache", subtitle: "PHP packages Composer downloaded", url: caches.appending(path: "composer")),
            Place(category: C.other, title: "Composer cache", subtitle: "PHP packages Composer downloaded", url: home.appending(path: ".composer/cache")),
            Place(category: C.other, title: "Bundler cache", subtitle: "Ruby gems Bundler downloaded", url: home.appending(path: ".bundle/cache")),
            Place(category: C.other, title: "Dart and Flutter packages", subtitle: "Packages `pub get` downloaded", url: home.appending(path: ".pub-cache/hosted")),
            Place(category: C.other, title: "Hex packages", subtitle: "Elixir packages Hex downloaded", url: home.appending(path: ".hex/packages")),
            Place(category: C.other, title: "Zig cache", subtitle: "Zig's global build cache", url: xdgCache.appending(path: "zig"), symbol: "hammer", safety: .rebuilds),
            Place(category: C.other, title: "Carthage cache", subtitle: "Dependencies Carthage downloaded", url: caches.appending(path: "org.carthage.CarthageKit")),
            // Browsers and tools
            Place(category: C.browsers, title: "Puppeteer browsers", subtitle: "Chrome builds Puppeteer downloaded", url: xdgCache.appending(path: "puppeteer"), symbol: "globe"),
            Place(category: C.browsers, title: "Electron downloads", subtitle: "Electron builds downloaded for packaging apps", url: caches.appending(path: "electron"), symbol: "atom"),
            Place(category: C.browsers, title: "electron-builder downloads", subtitle: "Signing and packaging tools", url: caches.appending(path: "electron-builder"), symbol: "atom"),
            Place(category: C.browsers, title: "node-gyp headers", subtitle: "Node.js headers for building native modules", url: caches.appending(path: "node-gyp"), symbol: "cpu"),
        ]
        // A pip or Composer cache can be found twice if XDG_CACHE_HOME points into Library/Caches.
        var seen = Set<String>()
        places.removeAll { !seen.insert($0.url.standardizedFileURL.path).inserted }
        return places
    }

    private var npx: URL { npm.appending(path: "_npx") }

    /// Folders whose subfolders are listed one by one, like each Playwright browser.
    private var versionedParents: [URL] {
        pnpmStores + [npx, caches.appending(path: "ms-playwright"), caches.appending(path: "Cypress")]
    }

    public var allowedRoots: [URL] {
        // Each cache's own parent folder. Go modules are removed by `go`, so they aren't here.
        Array(Set(places.map { $0.url.deletingLastPathComponent().standardizedFileURL } + versionedParents))
    }

    public var claimedPaths: [URL] { places.map(\.url) + versionedParents }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([
            ScanSource("package caches") { findPlaces() },
            ScanSource("pnpm stores") { findPnpmStores() },
            ScanSource("npx packages") { findNpxPackages() },
            ScanSource("browsers") { findBrowsers() },
            ScanSource("Go modules") { findGoModules() },
            ScanSource("Docker", findings: { await findDocker() }),
        ])
    }

    // MARK: Caches

    func findPlaces() -> [Candidate] {
        places.filter { LocalFiles.exists($0.url) }.map { place in
            Candidate(CleanableItem(
                id: place.url.path, categoryID: place.category, title: place.title, subtitle: place.subtitle,
                symbol: place.symbol, lastUsed: LocalFiles.newestModification(in: place.url),
                safety: place.safety, action: .files([place.url])))
        }
    }

    /// pnpm keeps one store per layout version (`v3`, `v10`, …). Only the newest is used.
    /// On APFS pnpm clones files into projects, so removing the store frees only what
    /// isn't shared, which is what's measured.
    func findPnpmStores() -> [Candidate] {
        pnpmStores.flatMap { store -> [Candidate] in
            let versions = LocalFiles.folders(in: store).filter { $0.lastPathComponent.wholeMatch(of: /v\d+/) != nil }
            let newest = versions.map(\.lastPathComponent).max { $0.compare($1, options: .numeric) == .orderedAscending }
            let prune = versions.first { $0.lastPathComponent == newest }.flatMap { pnpmPrune(store: store, version: $0) }
            var candidates = [prune].compactMap { $0 } + versions.map { version in
                let isOld = versions.count > 1 && version.lastPathComponent != newest
                return Candidate(CleanableItem(
                    id: version.path, categoryID: Category.javascript,
                    title: "pnpm store \(version.lastPathComponent)",
                    subtitle: isOld ? "Used by an older pnpm" : "Packages pnpm installs into projects from",
                    symbol: "shippingbox", lastUsed: LocalFiles.modificationDate(version), safety: .redownloads,
                    badges: isOld ? [Badge("Old version", tone: .good, help: "Newer pnpm versions use \(newest ?? "a newer store").")] : [],
                    action: .files([version]), isOlderVersion: isOld))
            }
            // Pruning has no size, so it would sort far from the store: keep them together.
            if candidates.count > 1 {
                let group = ItemGroup(id: store.path, title: "pnpm store",
                                      subtitle: "Packages pnpm installs into projects from", symbol: "shippingbox")
                for index in candidates.indices {
                    candidates[index].item.group = group
                    // "pnpm store v11" under "pnpm store" says it twice; this sets it apart from pruning.
                    candidates[index].item.title = candidates[index].item.title.replacingOccurrences(of: "pnpm store ", with: "Whole store ")
                }
            }
            return candidates
        }
    }

    /// npx installs each tool it runs into its own folder, named by a hash of what was asked
    /// for: `npx next@canary` and `npx next@16` get separate copies. Each folder's
    /// package.json names the packages, so each is listed as its own row.
    func findNpxPackages() -> [Candidate] {
        let found = LocalFiles.folders(in: npx).map { folder -> (folder: URL, package: NpxPackage, lastUsed: Date?) in
            (folder, NpxPackage(folder: folder), LocalFiles.newestModification(in: folder))
        }
        let copies = Dictionary(grouping: found, by: \.package.title)
        let group = ItemGroup(id: npx.path, title: "npx packages", subtitle: "Tools run with npx", symbol: "shippingbox")
        return found.map { folder, package, lastUsed in
            let others = copies[package.title, default: []].filter { $0.folder != folder }
            // A copy is a duplicate when another copy of the same package changed more recently.
            let isDuplicate = others.contains { ($0.lastUsed ?? .distantPast, $0.folder.path) > (lastUsed ?? .distantPast, folder.path) }
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.javascript,
                title: package.title, subtitle: package.subtitle,
                symbol: "shippingbox", lastUsed: lastUsed, safety: .redownloads,
                badges: isDuplicate ? [Badge("Duplicate", tone: .good,
                                             help: "npx downloaded \(package.title) \(others.count + 1) times, for different versions or tags. The copy changed most recently isn't marked.")] : [],
                action: .files([folder]), isOlderVersion: isDuplicate, group: group))
        }
    }

    /// pnpm links each project that installs from the store in its `projects` folder.
    /// When projects are deleted, the packages only they used stay in the store until
    /// `pnpm store prune` removes them. pnpm doesn't say how much that frees.
    func pnpmPrune(store: URL, version: URL) -> Candidate? {
        let projects = LocalFiles.contents(of: version.appending(path: "projects"))
        // A link whose project folder was deleted no longer leads anywhere.
        let gone = projects.filter { !LocalFiles.exists($0) }.count
        guard gone > 0 else { return nil }
        let action: CleanAction = .command(executable: tools.pnpm ?? "/usr/bin/false",
                                           arguments: ["store", "prune", "--store-dir", store.path])
        return Candidate(CleanableItem(
            id: version.path + "#prune", categoryID: Category.javascript,
            title: "Unused pnpm packages",
            subtitle: Self.pruneSubtitle(gone: gone, kept: projects.count - gone),
            symbol: "scissors", safety: .redownloads,
            badges: [Badge("Size unknown", help: "pnpm doesn't say how much pruning frees until it's done. The store keeps what the remaining projects use.")],
            action: action, disabledReason: tools.pnpm == nil ? "pnpm isn't installed, so its store can't be pruned." : nil),
            measure: [])
    }

    /// "Left behind by 32 deleted projects. Your 5 other projects keep theirs."
    static func pruneSubtitle(gone: Int, kept: Int) -> String {
        let left = "Left behind by \(gone) deleted \(gone == 1 ? "project" : "projects")."
        switch kept {
        case 0: return left
        case 1: return left + " Your 1 other project keeps its own."
        default: return left + " Your \(kept) other projects keep theirs."
        }
    }

        /// Playwright keeps `chromium-1243`, `firefox-1543`, …; Cypress keeps one folder per version.
    /// Older revisions are left behind after upgrades.
    func findBrowsers() -> [Candidate] {
        let playwright = LocalFiles.folders(in: caches.appending(path: "ms-playwright")).compactMap { folder -> (URL, String, String)? in
            guard let match = folder.lastPathComponent.wholeMatch(of: /(.+)-(\d+)/) else { return nil }
            return (folder, String(match.1), String(match.2))
        }
        let newestRevision = Dictionary(grouping: playwright, by: \.1).mapValues { $0.map(\.2).max { Int($0)! < Int($1)! } }
        var candidates = playwright.map { folder, browser, revision in
            let isOld = newestRevision[browser] != revision
            let names = ["webkit": "WebKit", "ffmpeg": "FFmpeg", "chromium_headless_shell": "Chromium Headless Shell"]
            let name = names[browser] ?? browser.replacingOccurrences(of: "_", with: " ").capitalized
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.browsers,
                title: "Playwright \(name)", subtitle: "Revision \(revision)",
                symbol: "globe", lastUsed: LocalFiles.modificationDate(folder), safety: .redownloads,
                badges: isOld ? [Badge("Old version", tone: .good, help: "A newer revision is installed.")] : [],
                action: .files([folder]), isOlderVersion: isOld))
        }

        let cypress = LocalFiles.folders(in: caches.appending(path: "Cypress"))
            .filter { $0.lastPathComponent.first?.isNumber == true }
        let newestCypress = cypress.map(\.lastPathComponent).max { $0.compare($1, options: .numeric) == .orderedAscending }
        candidates += cypress.map { folder in
            let isNewest = cypress.count > 1 && folder.lastPathComponent == newestCypress
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.browsers,
                title: "Cypress \(folder.lastPathComponent)", subtitle: "The Cypress app, downloaded per version",
                symbol: "testtube.2", lastUsed: LocalFiles.modificationDate(folder), safety: .redownloads,
                badges: isNewest ? [Badge("Newest", help: "The newest Cypress version downloaded.")] : [],
                action: .files([folder]), isOlderVersion: cypress.count > 1 && !isNewest))
        }
        return candidates
    }

    /// Go makes its module cache read-only, so `go clean -modcache` removes it.
    func findGoModules() -> [Candidate] {
        guard LocalFiles.exists(goModules) else { return [] }
        let action: CleanAction = .command(executable: tools.go ?? "/usr/bin/false", arguments: ["clean", "-modcache"])
        return [Candidate(CleanableItem(
            id: goModules.path, categoryID: Category.go,
            title: "Go modules", subtitle: "Modules downloaded for every project, removed with `go clean -modcache`",
            symbol: "shippingbox", lastUsed: LocalFiles.newestModification(in: goModules), safety: .redownloads,
            action: action, disabledReason: tools.go == nil ? "Go isn't installed, so its read-only files can't be removed." : nil),
            measure: [goModules])]
    }

    // MARK: Docker

    func findDocker() async -> ScanFindings {
        guard let status = await tools.docker() else { return ScanFindings([]) }
        guard let rows = status.rows else {
            return ScanFindings([], notices: ["Docker isn't running, so its images and build cache weren't checked."])
        }
        let docker = status.executable
        let candidates = rows.compactMap { row -> Candidate? in
            guard row.reclaimable > 0 else { return nil }
            let unused = max(0, row.total - row.active)
            let item: CleanableItem
            switch row.type {
            case "Images":
                item = CleanableItem(
                    id: "docker:images", categoryID: Category.docker, title: "Unused images",
                    subtitle: "\(unused) of \(row.total) images aren't used by a container", symbol: "square.stack.3d.up",
                    usage: DiskUsage(bytes: row.reclaimable), safety: .redownloads,
                    action: .command(executable: docker, arguments: ["image", "prune", "--all", "--force"]))
            case "Containers":
                item = CleanableItem(
                    id: "docker:containers", categoryID: Category.docker, title: "Stopped containers",
                    subtitle: "\(unused) of \(row.total) containers aren't running", symbol: "shippingbox",
                    usage: DiskUsage(bytes: row.reclaimable), safety: .permanent,
                    action: .command(executable: docker, arguments: ["container", "prune", "--force"]))
            case "Local Volumes":
                item = CleanableItem(
                    id: "docker:volumes", categoryID: Category.docker, title: "Unused volumes",
                    subtitle: "\(unused) of \(row.total) volumes aren't used by a container", symbol: "externaldrive",
                    usage: DiskUsage(bytes: row.reclaimable), safety: .permanent,
                    badges: [Badge("May hold data", tone: .warning, help: "Volumes can hold databases and other data you can't get back.")],
                    action: .command(executable: docker, arguments: ["volume", "prune", "--all", "--force"]))
            case "Build Cache":
                item = CleanableItem(
                    id: "docker:build-cache", categoryID: Category.docker, title: "Build cache",
                    subtitle: "Layers reused between `docker build` runs", symbol: "hammer",
                    usage: DiskUsage(bytes: row.reclaimable), safety: .rebuilds,
                    action: .command(executable: docker, arguments: ["builder", "prune", "--all", "--force"]))
            default:
                return nil
            }
            return Candidate(item, measure: [])
        }
        return ScanFindings(candidates)
    }
}

// MARK: - npx

/// What an npx folder holds, read from its package.json: `{"dependencies": {"next": "^16"},
/// "_npx": {"packages": ["next@canary"]}}`.
struct NpxPackage {
    var title: String
    var subtitle: String

    init(folder: URL) {
        let json = (try? Data(contentsOf: folder.appending(path: "package.json")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let names = ((json?["dependencies"] as? [String: Any])?.keys).map { $0.sorted() } ?? []
        let asked = ((json?["_npx"] as? [String: Any])?["packages"] as? [String]) ?? []
        guard let first = names.first else {
            title = "npx package"
            subtitle = "An npx download that didn't finish"
            return
        }
        title = names.joined(separator: ", ")

        var parts: [String] = []
        if names.count == 1, let version = Self.version(of: first, in: folder) {
            parts.append("Version \(version)")
        }
        // Show what was typed when it says more than the name, like `next@canary`.
        let typed = asked.filter { !names.contains($0) }
        parts.append(typed.isEmpty ? "run with npx" : "run as `npx \(typed.joined(separator: " "))`")
        let joined = parts.joined(separator: ", ")
        subtitle = joined.prefix(1).uppercased() + joined.dropFirst()
    }

    private static func version(of name: String, in folder: URL) -> String? {
        let url = folder.appending(path: "node_modules").appending(path: name).appending(path: "package.json")
        return (try? Data(contentsOf: url))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["version"] as? String
    }
}

// MARK: - Docker

public struct DockerStatus: Sendable {
    public var executable: String
    /// Rows from `docker system df`, or nil if the Docker daemon isn't running.
    public var rows: [DockerUsageRow]?

    public init(executable: String, rows: [DockerUsageRow]?) {
        self.executable = executable
        self.rows = rows
    }
}

public struct DockerUsageRow: Sendable, Equatable {
    /// "Images", "Containers", "Local Volumes" or "Build Cache".
    public var type: String
    public var total: Int
    public var active: Int
    public var reclaimable: Int64

    public init(type: String, total: Int, active: Int, reclaimable: Int64) {
        self.type = type
        self.total = total
        self.active = active
        self.reclaimable = reclaimable
    }
}

public enum Docker {
    static func executable(home: URL) -> String? {
        Executables.find("docker", home: home, extra: [
            home.appending(path: ".docker/bin").path, home.appending(path: ".orbstack/bin").path,
            "/Applications/Docker.app/Contents/Resources/bin", "/Applications/OrbStack.app/Contents/MacOS/xbin",
        ])
    }

    public static func status(home: URL) async -> DockerStatus? {
        guard let docker = executable(home: home) else { return nil }
        let output = try? await Shell.run(docker, ["system", "df", "--format", "{{json .}}"], timeout: .seconds(15))
        guard let output, output.status == 0 else { return DockerStatus(executable: docker, rows: nil) }
        return DockerStatus(executable: docker, rows: parseSystemDF(output.text))
    }

    /// Each line is JSON like {"Type":"Images","TotalCount":"10","Active":"2","Reclaimable":"1.2GB (45%)", …}.
    static func parseSystemDF(_ text: String) -> [DockerUsageRow] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = line.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = json["Type"] as? String else { return nil }
            func int(_ key: String) -> Int { Int("\(json[key] ?? "0")") ?? 0 }
            let reclaimable = (json["Reclaimable"] as? String).flatMap(parseSize) ?? 0
            return DockerUsageRow(type: type, total: int("TotalCount"), active: int("Active"), reclaimable: reclaimable)
        }
    }

    /// "1.2GB (45%)" → 1_200_000_000. Docker uses powers of 1000.
    static func parseSize(_ text: String) -> Int64? {
        guard let match = text.firstMatch(of: /([0-9.]+)\s*([kKMGTP]?B)/), let value = Double(match.1) else { return nil }
        let scale: Double = switch match.2.uppercased() {
        case "KB": 1e3
        case "MB": 1e6
        case "GB": 1e9
        case "TB": 1e12
        case "PB": 1e15
        default: 1
        }
        return Int64(value * scale)
    }
}

/// Finds command-line tools in the usual places, since apps opened from the Dock
/// don't get the shell's PATH.
enum Executables {
    static func find(_ name: String, home: URL, extra: [String] = []) -> String? {
        let folders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"] + extra
            + [home.appending(path: ".local/bin").path]
        return folders.map { ($0 as NSString).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
