import Foundation

/// Emulators, SDK system images and packages, Gradle's caches and downloads, and
/// Android Studio's caches plus the settings older versions leave behind.
public struct AndroidCleaner: Cleaner {
    public let id = "android"
    public let title = "Android Studio"
    public let symbol = "candybarphone"

    public let relatedApps = [
        RelatedApp(bundleID: "com.google.android.studio", name: "Android Studio"),
        RelatedApp(bundleID: "com.google.android.studio-EAP", name: "Android Studio Preview"),
    ]

    public enum Category {
        public static let emulators = "emulators"
        public static let systemImages = "system-images"
        public static let sdkPackages = "sdk-packages"
        public static let gradle = "gradle"
        public static let caches = "caches"
    }

    public let categories = [
        CleanCategory(id: Category.emulators, title: "Emulators",
                      summary: "Virtual devices, with the apps and data installed on them.",
                      symbol: "candybarphone"),
        CleanCategory(id: Category.systemImages, title: "System Images",
                      summary: "The Android versions emulators run. Android Studio downloads them again when you need one.",
                      symbol: "square.stack.3d.up"),
        CleanCategory(id: Category.sdkPackages, title: "SDK Packages",
                      summary: "Build tools, platforms, NDKs and CMake versions. Downloaded again when a project needs one.",
                      symbol: "shippingbox"),
        CleanCategory(id: Category.gradle, title: "Gradle",
                      summary: "Downloaded dependencies, build caches, Gradle versions and JDKs. Gradle rebuilds or downloads them on the next build.",
                      symbol: "hammer"),
        CleanCategory(id: Category.caches, title: "Caches and Logs",
                      summary: "Android Studio's indexes, caches and logs, plus settings left by older versions.",
                      symbol: "tray.full"),
    ]

    let home: URL
    let sdk: URL
    let androidUserHome: URL
    let avdHome: URL
    let gradleHome: URL
    let processes: @Sendable () async -> AndroidProcesses

    /// - Parameters:
    ///   - home: The home folder to look in. Tests point this at a temporary folder.
    ///   - environment: Read for `ANDROID_HOME`, `ANDROID_SDK_ROOT`, `ANDROID_USER_HOME`,
    ///     `ANDROID_AVD_HOME` and `GRADLE_USER_HOME`. Tests pass an empty one.
    ///   - processes: Which emulators and Gradle daemons are running.
    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        processes: @escaping @Sendable () async -> AndroidProcesses = AndroidProcesses.current
    ) {
        func folder(_ key: String) -> URL? {
            guard let value = environment[key], !value.isEmpty else { return nil }
            return URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
        }
        self.home = home
        sdk = folder("ANDROID_HOME") ?? folder("ANDROID_SDK_ROOT") ?? home.appending(path: "Library/Android/sdk")
        androidUserHome = folder("ANDROID_USER_HOME") ?? home.appending(path: ".android")
        avdHome = folder("ANDROID_AVD_HOME") ?? androidUserHome.appending(path: "avd")
        gradleHome = folder("GRADLE_USER_HOME") ?? home.appending(path: ".gradle")
        self.processes = processes
    }

    private var library: URL { home.appending(path: "Library") }
    private var konan: URL { home.appending(path: ".konan") }

    /// Android Studio keeps one folder per version in each of these.
    private var studioCaches: URL { library.appending(path: "Caches/Google") }
    private var studioSettings: URL { library.appending(path: "Application Support/Google") }
    private var studioLogs: URL { library.appending(path: "Logs/Google") }

    public var allowedRoots: [URL] {
        [sdk, avdHome, androidUserHome, gradleHome, konan, studioCaches, studioSettings, studioLogs]
    }

    /// Android Studio's version folders in Caches and Logs. The rest of those `Google`
    /// folders (Chrome's cache, for one) is left to the Maintenance page.
    public var claimedPaths: [URL] {
        [studioCaches, studioLogs].flatMap { folder in
            LocalFiles.folders(in: folder).filter { StudioVersion($0.lastPathComponent) != nil }
        }
    }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([
            ScanSource("emulators") { await findEmulators() },
            ScanSource("system images") { findSystemImages() },
            ScanSource("SDK packages") { findSDKPackages() },
            ScanSource("Gradle") { await findGradle() },
            ScanSource("Android Studio caches") { findCaches() },
        ])
    }

    // MARK: Emulators

    struct VirtualDevice {
        /// The name `emulator -avd` takes, like `Pixel_9`.
        var name: String
        var folder: URL
        var ini: URL?
        var config: [String: String]

        var displayName: String { config["avd.ini.displayname"] ?? name.replacingOccurrences(of: "_", with: " ") }
        /// Like `system-images/android-37.0/google_apis_playstore/arm64-v8a`, relative to the SDK.
        var systemImage: String? { config["image.sysdir.1"].map(AndroidCleaner.trimSlashes) }
    }

    func virtualDevices() -> [VirtualDevice] {
        LocalFiles.folders(in: avdHome).filter { $0.pathExtension == "avd" }.map { folder in
            let name = folder.deletingPathExtension().lastPathComponent
            let ini = avdHome.appending(path: "\(name).ini")
            return VirtualDevice(name: name, folder: folder, ini: LocalFiles.exists(ini) ? ini : nil,
                                 config: Self.properties(folder.appending(path: "config.ini")))
        }
    }

    func findEmulators() async -> [Candidate] {
        let devices = virtualDevices()
        guard !devices.isEmpty else { return [] }
        let running = await processes().emulators
        let canCheckImages = LocalFiles.exists(sdk.appending(path: "system-images"))

        return devices.map { device in
            var badges: [Badge] = []
            if canCheckImages, let image = device.systemImage, !LocalFiles.exists(sdk.appending(path: image)) {
                badges.append(Badge("System image missing", tone: .good,
                                    help: "The system image it runs isn't installed, so it can't start."))
            }
            // The emulator writes hardware-qemu.ini each time it starts.
            if !LocalFiles.exists(device.folder.appending(path: "hardware-qemu.ini")) {
                badges.append(Badge("Never started", tone: .good))
            }
            let version = device.config["target"].map { AndroidVersion($0).name }
            let subtitle = [version, device.config["tag.display"]].compactMap { $0 }.joined(separator: " · ")
            return Candidate(CleanableItem(
                id: device.folder.path, categoryID: Category.emulators,
                title: device.displayName, subtitle: subtitle.isEmpty ? nil : subtitle,
                symbol: Self.deviceSymbol(device.config["tag.id"] ?? "", name: device.displayName),
                lastUsed: LocalFiles.newestModification(in: device.folder), safety: .permanent, badges: badges,
                action: .files([device.folder] + (device.ini.map { [$0] } ?? [])),
                disabledReason: running.contains(device.name) ? "Running. Close the emulator first." : nil))
        }
    }

    // MARK: System images

    /// One item per `system-images/<api>/<tag>/<abi>`.
    func findSystemImages() -> [Candidate] {
        let uses = Dictionary(grouping: virtualDevices().compactMap(\.systemImage), by: { $0 }).mapValues(\.count)
        let root = sdk.appending(path: "system-images")
        return LocalFiles.folders(in: root).flatMap { api in
            LocalFiles.folders(in: api).flatMap { tag in
                LocalFiles.folders(in: tag).map { abi in
                    let relative = "system-images/\(api.lastPathComponent)/\(tag.lastPathComponent)/\(abi.lastPathComponent)"
                    let info = Self.properties(abi.appending(path: "source.properties"))
                    let version = AndroidVersion(api.lastPathComponent)
                    let tagName = info["SystemImage.TagDisplay"] ?? tag.lastPathComponent
                    let count = uses[relative] ?? 0
                    let badge = count == 0
                        ? Badge("No emulators", tone: .good)
                        : Badge(count == 1 ? "1 emulator" : "\(count) emulators",
                                help: "Emulators using this image can't start until it's downloaded again.")
                    return Candidate(CleanableItem(
                        id: abi.path, categoryID: Category.systemImages,
                        title: "\(version.name) · \(tagName)",
                        subtitle: [version.api, abi.lastPathComponent].compactMap { $0 }.joined(separator: " · "),
                        symbol: Self.deviceSymbol(tag.lastPathComponent, name: tagName),
                        lastUsed: LocalFiles.modificationDate(abi), safety: .redownloads, badges: [badge],
                        action: .files([abi])))
                }
            }
        }
    }

    // MARK: SDK packages

    func findSDKPackages() -> [Candidate] {
        typealias Kind = (folder: String, symbol: String, describe: (String) -> (title: String, subtitle: String))
        let kinds: [Kind] = [
            ("build-tools", "hammer", { ("Build Tools \($0)", "Tools Gradle uses to package apps") }),
            ("platforms", "square.stack", { name in
                let version = AndroidVersion(name)
                return ("\(version.name) SDK Platform", [version.api, "Needed to compile against this version"].compactMap { $0 }.joined(separator: " · "))
            }),
            ("sources", "doc.text", { name in
                let version = AndroidVersion(name)
                return ("\(version.name) Sources", [version.api, "Shown while debugging"].compactMap { $0 }.joined(separator: " · "))
            }),
            ("ndk", "cpu", { ("NDK \($0)", "Builds C and C++ code") }),
            ("cmake", "gearshape.2", { ("CMake \($0)", "Builds C and C++ code") }),
        ]

        var candidates = kinds.flatMap { kind -> [Candidate] in
            let versions = LocalFiles.folders(in: sdk.appending(path: kind.folder))
            let newest = versions.map(\.lastPathComponent).max(by: Self.isOlder)
            return versions.map { folder in
                let name = folder.lastPathComponent
                let text = kind.describe(name)
                let badges = versions.count > 1 && name == newest
                    ? [Badge("Newest", help: "The newest version installed.")] : []
                return Candidate(CleanableItem(
                    id: folder.path, categoryID: Category.sdkPackages,
                    title: text.title, subtitle: text.subtitle, symbol: kind.symbol,
                    lastUsed: LocalFiles.modificationDate(folder), safety: .redownloads, badges: badges,
                    action: .files([folder]), isOlderVersion: versions.count > 1 && name != newest))
            }
        }

        let legacyNDK = sdk.appending(path: "ndk-bundle")
        if LocalFiles.exists(legacyNDK) {
            candidates.append(Candidate(CleanableItem(
                id: legacyNDK.path, categoryID: Category.sdkPackages,
                title: "NDK (ndk-bundle)", subtitle: "Where older Android Studio versions installed the NDK",
                symbol: "cpu", lastUsed: LocalFiles.modificationDate(legacyNDK), safety: .redownloads,
                badges: [Badge("Old location", tone: .good, help: "Newer NDKs are installed side by side in ndk/.")],
                action: .files([legacyNDK]))))
        }
        return candidates
    }

    // MARK: Gradle

    func findGradle() async -> [Candidate] {
        var candidates = gradleDistributions() + gradleCaches() + gradleOther() + kotlinNative()
        guard !candidates.isEmpty, await processes().gradleDaemons else { return candidates }
        let running = Badge("Gradle running", tone: .warning,
                            help: "A Gradle daemon is running. Stop it with `./gradlew --stop` before cleaning.")
        for index in candidates.indices where candidates[index].item.categoryID == Category.gradle {
            candidates[index].item.badges.append(running)
        }
        return candidates
    }

    /// `~/.gradle/wrapper/dists/gradle-9.4.1-bin`: Gradle versions the wrapper downloaded.
    private func gradleDistributions() -> [Candidate] {
        let dists = LocalFiles.folders(in: gradleHome.appending(path: "wrapper/dists")).compactMap { folder -> (URL, String, String)? in
            guard let match = folder.lastPathComponent.wholeMatch(of: /gradle-(.+)-(bin|all)/) else { return nil }
            return (folder, String(match.1), String(match.2))
        }
        let newest = dists.map(\.1).max(by: Self.isOlder)
        return dists.map { folder, version, kind in
            let badges = dists.count > 1 && version == newest ? [Badge("Newest", help: "The newest Gradle version downloaded.")] : []
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.gradle,
                title: "Gradle \(version)",
                subtitle: kind == "all" ? "Downloaded by the Gradle wrapper, with sources and docs" : "Downloaded by the Gradle wrapper",
                symbol: "arrow.down.circle", lastUsed: LocalFiles.newestModification(in: folder),
                safety: .redownloads, badges: badges, action: .files([folder]),
                isOlderVersion: dists.count > 1 && version != newest))
        }
    }

    /// `~/.gradle/caches`: dependencies, the build cache, and per-version caches.
    private func gradleCaches() -> [Candidate] {
        LocalFiles.folders(in: gradleHome.appending(path: "caches")).compactMap { folder in
            let name = folder.lastPathComponent
            let entry: (title: String, subtitle: String, symbol: String, safety: Safety)
            switch name {
            case _ where name.wholeMatch(of: /\d+(\.\d+)+(-.+)?/) != nil:
                entry = ("Gradle \(name) caches", "Compiled build scripts and generated files", "hammer", .rebuilds)
            case "modules-2":
                entry = ("Downloaded dependencies", "Libraries and plugins downloaded for every project", "shippingbox", .redownloads)
            case _ where name.hasPrefix("build-cache"):
                entry = ("Build cache", "Task outputs reused between builds", "tray.full", .rebuilds)
            case _ where name.hasPrefix("transforms"):
                entry = ("Transformed dependencies", "Dependencies processed for Android builds", "arrow.triangle.2.circlepath", .rebuilds)
            case _ where name.hasPrefix("jars"):
                entry = ("Generated JARs", "Build script classpaths Gradle prepared", "shippingbox", .rebuilds)
            case _ where name.hasPrefix("journal"):
                return nil  // Gradle's own bookkeeping for cache cleanup; tiny.
            default:
                entry = ("Gradle cache: \(name)", "Rebuilt by Gradle when needed", "tray", .rebuilds)
            }
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.gradle, title: entry.title, subtitle: entry.subtitle,
                symbol: entry.symbol, lastUsed: LocalFiles.newestModification(in: folder),
                safety: entry.safety, action: .files([folder])))
        }
    }

    /// Toolchain JDKs, native libraries, daemon logs and build reports.
    private func gradleOther() -> [Candidate] {
        var candidates = LocalFiles.folders(in: gradleHome.appending(path: "jdks")).map { jdk in
            Candidate(CleanableItem(
                id: jdk.path, categoryID: Category.gradle,
                title: "JDK \(jdk.lastPathComponent)", subtitle: "Downloaded for a Gradle toolchain",
                symbol: "cup.and.saucer", lastUsed: LocalFiles.newestModification(in: jdk),
                safety: .redownloads, action: .files([jdk])))
        }

        // The archives Gradle downloaded JDKs in. It unpacks them next to the archive and
        // doesn't need them again. Each has a `.lock` file of the same name.
        let jdkArchives = LocalFiles.contents(of: gradleHome.appending(path: "jdks")).filter { file in
            let name = file.lastPathComponent.lowercased()
            return !LocalFiles.isFolder(file) && (name.hasSuffix(".tar.gz") || name.hasSuffix(".zip") || name.hasSuffix(".tgz"))
        }
        if !jdkArchives.isEmpty {
            let locks = jdkArchives.map { $0.appendingPathExtension("lock") }.filter(LocalFiles.exists)
            candidates.append(Candidate(CleanableItem(
                id: gradleHome.appending(path: "jdks").path + "#archives", categoryID: Category.gradle,
                title: jdkArchives.count == 1 ? "Downloaded JDK archive" : "Downloaded JDK archives",
                subtitle: "Already unpacked by Gradle: " + jdkArchives.map(\.lastPathComponent).joined(separator: ", "),
                symbol: "doc.zipper", lastUsed: jdkArchives.compactMap(LocalFiles.modificationDate).max(),
                safety: .redownloads, action: .files(jdkArchives + locks))))
        }

        let native = gradleHome.appending(path: "native")
        if LocalFiles.exists(native) {
            candidates.append(Candidate(CleanableItem(
                id: native.path, categoryID: Category.gradle,
                title: "Native libraries", subtitle: "Platform libraries Gradle unpacks for itself",
                symbol: "cpu", lastUsed: LocalFiles.newestModification(in: native),
                safety: .rebuilds, action: .files([native]))))
        }

        let logs = LocalFiles.folders(in: gradleHome.appending(path: "daemon"))
            .flatMap { LocalFiles.contents(of: $0).filter { $0.pathExtension == "log" } }
        if !logs.isEmpty {
            candidates.append(Candidate(CleanableItem(
                id: gradleHome.appending(path: "daemon").path + "#logs", categoryID: Category.gradle,
                title: "Gradle daemon logs", subtitle: "Output from background Gradle processes",
                symbol: "doc.text", lastUsed: logs.compactMap(LocalFiles.modificationDate).max(),
                safety: .permanent, action: .files(logs))))
        }

        let reports = ["kotlin-profile", "build-scan-data"].map { gradleHome.appending(path: $0) }.filter(LocalFiles.exists)
        if !reports.isEmpty {
            candidates.append(Candidate(CleanableItem(
                id: gradleHome.path + "#reports", categoryID: Category.gradle,
                title: "Build reports", subtitle: "Kotlin build profiles and unsent build scans",
                symbol: "chart.bar.doc.horizontal", lastUsed: reports.compactMap(LocalFiles.newestModification).max(),
                safety: .permanent, action: .files(reports))))
        }
        return candidates
    }

    /// `~/.konan`: Kotlin/Native compilers and their dependencies, used by Kotlin Multiplatform.
    private func kotlinNative() -> [Candidate] {
        LocalFiles.folders(in: konan).map { folder in
            let name = folder.lastPathComponent
            let version = name.firstMatch(of: /-(\d+(?:\.\d+)+.*)$/).map { String($0.1) }
            let title = name.hasPrefix("kotlin-native") ? "Kotlin/Native \(version ?? name)" : "Kotlin/Native \(name)"
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.gradle,
                title: title, subtitle: "Used by Kotlin Multiplatform builds",
                symbol: "k.circle", lastUsed: LocalFiles.newestModification(in: folder),
                safety: .redownloads, action: .files([folder])))
        }
    }

    // MARK: Caches and logs

    /// What's removed from the current Android Studio's cache folder. `LocalHistory`
    /// (its record of your edits) and `plugins` are kept.
    static let studioCacheEntries = [
        "caches", "index", "tmp", "global-model-cache", "splash", "compile-server",
        "jcef_cache", "frames", "external_build_system", "conversion", "icon-cache-v1.db", "icon-cache-v2.db",
    ]

    func findCaches() -> [Candidate] {
        var candidates = studioFolders()

        let places: [(title: String, subtitle: String, url: URL, symbol: String)] = [
            ("SDK Manager cache", "Package lists the SDK Manager downloaded", androidUserHome.appending(path: "cache"), "arrow.down.circle"),
            ("Old Android build cache", "Left by Android Gradle plugin 3 and earlier", androidUserHome.appending(path: "build-cache"), "tray"),
            ("Unfinished SDK downloads", "Left when a download was interrupted", sdk.appending(path: ".temp"), "arrow.down.circle"),
            ("Unfinished SDK downloads", "Left when a download was interrupted", sdk.appending(path: ".downloadIntermediates"), "arrow.down.circle"),
        ]
        for place in places where LocalFiles.exists(place.url) {
            candidates.append(Candidate(CleanableItem(
                id: place.url.path, categoryID: Category.caches, title: place.title, subtitle: place.subtitle,
                symbol: place.symbol, lastUsed: LocalFiles.newestModification(in: place.url),
                safety: .rebuilds, action: .files([place.url]))))
        }
        return candidates
    }

    /// Android Studio keeps a folder per version, like `AndroidStudio2026.2.2`, in Caches,
    /// Application Support and Logs. The newest of each channel (stable, Preview) is in use:
    /// its caches and logs are listed. Older ones are listed whole.
    private func studioFolders() -> [Candidate] {
        let names = Set([studioCaches, studioSettings, studioLogs].flatMap { LocalFiles.folders(in: $0).map(\.lastPathComponent) })
        let versions = names.compactMap(StudioVersion.init)
        let newest = Dictionary(grouping: versions, by: \.channel)
            .compactMapValues { $0.map(\.version).max(by: Self.isOlder) }

        return versions.flatMap { studio -> [Candidate] in
            let caches = studioCaches.appending(path: studio.folderName)
            let settings = studioSettings.appending(path: studio.folderName)
            let logs = studioLogs.appending(path: studio.folderName)
            let current = newest[studio.channel]

            guard studio.version == current else {
                let files = [caches, settings, logs].filter(LocalFiles.exists)
                return [Candidate(CleanableItem(
                    id: "android-studio:\(studio.folderName)", categoryID: Category.caches,
                    title: studio.title, subtitle: "Settings, plugins, caches and logs from an older version",
                    symbol: "clock.arrow.circlepath", lastUsed: files.compactMap(LocalFiles.newestModification).max(),
                    safety: .permanent,
                    badges: [Badge("Old version", tone: .good,
                                   help: "Each Android Studio version keeps its own settings. \(current.map { "Version \($0)" } ?? "A newer version") is installed.")],
                    action: .files(files), isOlderVersion: true))]
            }

            var candidates: [Candidate] = []
            let cacheEntries = Self.studioCacheEntries.map { caches.appending(path: $0) }.filter(LocalFiles.exists)
            if !cacheEntries.isEmpty {
                candidates.append(Candidate(CleanableItem(
                    id: caches.path, categoryID: Category.caches,
                    title: "\(studio.title) caches", subtitle: "Indexes and caches. Local history and plugins are kept",
                    symbol: "tray.full", lastUsed: cacheEntries.compactMap(LocalFiles.modificationDate).max(),
                    safety: .rebuilds, action: .files(cacheEntries))))
            }
            if LocalFiles.exists(logs) {
                candidates.append(Candidate(CleanableItem(
                    id: logs.path, categoryID: Category.caches,
                    title: "\(studio.title) logs", subtitle: "IDE and build logs",
                    symbol: "doc.text", lastUsed: LocalFiles.newestModification(in: logs),
                    safety: .permanent, action: .files([logs]))))
            }
            return candidates
        }
    }

    // MARK: Helpers

    /// Reads `key=value` files like an AVD's `config.ini` or a package's `source.properties`.
    static func properties(_ url: URL) -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("#"), let equals = trimmed.firstIndex(of: "=") else { continue }
            let key = trimmed[..<equals].trimmingCharacters(in: .whitespaces)
            let value = trimmed[trimmed.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { values[key] = value }
        }
        return values
    }

    static func trimSlashes(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static func isOlder(_ a: String, _ b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedAscending
    }

    static func deviceSymbol(_ tag: String, name: String) -> String {
        let text = (tag + " " + name).lowercased()
        if text.contains("wear") { return "applewatch" }
        if text.contains("automotive") { return "car" }
        if text.contains("tv") { return "tv" }
        if text.contains("tablet") || text.contains("desktop") { return "ipad.landscape" }
        return "candybarphone"
    }
}

/// An Android API level from a folder name like `android-36`, `android-36.1` or `android-Baklava`.
struct AndroidVersion: Equatable {
    /// "Android 16", or "Android Baklava Preview" for a preview.
    var name: String
    /// "API 36.1", or nil for a preview.
    var api: String?

    static let releases = [
        21: "5.0", 22: "5.1", 23: "6", 24: "7.0", 25: "7.1", 26: "8.0", 27: "8.1", 28: "9",
        29: "10", 30: "11", 31: "12", 32: "12L", 33: "13", 34: "14", 35: "15", 36: "16", 37: "17",
    ]

    init(_ folder: String) {
        let rest = folder.hasPrefix("android-") ? String(folder.dropFirst("android-".count)) : folder
        if let match = rest.prefixMatch(of: /(\d+)(\.\d+)?/), let level = Int(match.1) {
            let number = String(match.0)
            api = "API \(number)"
            name = Self.releases[level].map { "Android \($0)" } ?? "Android API \(number)"
        } else {
            api = nil
            name = "Android \(rest) Preview"
        }
    }
}

/// An Android Studio settings folder name, like `AndroidStudio2026.2.2` or `AndroidStudioPreview2026.3`.
struct StudioVersion: Hashable {
    var folderName: String
    /// "AndroidStudio" or "AndroidStudioPreview". Each channel keeps its own newest version.
    var channel: String
    var version: String

    init?(_ folderName: String) {
        guard let match = folderName.wholeMatch(of: /(AndroidStudio(?:Preview)?)(\d+(?:\.\d+)*)/) else { return nil }
        self.folderName = folderName
        channel = String(match.1)
        version = String(match.2)
    }

    var title: String {
        channel == "AndroidStudioPreview" ? "Android Studio Preview \(version)" : "Android Studio \(version)"
    }
}

/// Running emulators and Gradle daemons, read from `ps`.
public struct AndroidProcesses: Sendable, Equatable {
    /// AVD names, like `Pixel_9`.
    public var emulators: Set<String>
    public var gradleDaemons: Bool

    public init(emulators: Set<String> = [], gradleDaemons: Bool = false) {
        self.emulators = emulators
        self.gradleDaemons = gradleDaemons
    }

    public static func current() async -> AndroidProcesses {
        guard let output = try? await Shell.run("/bin/ps", ["-Axww", "-o", "command="]), output.status == 0 else {
            return AndroidProcesses()
        }
        return parse(output.text)
    }

    /// Emulators run as `qemu-system-aarch64 … -avd Pixel_9 …` (or `emulator @Pixel_9`).
    static func parse(_ text: String) -> AndroidProcesses {
        var result = AndroidProcesses()
        for line in text.split(whereSeparator: \.isNewline) {
            if line.contains("org.gradle.launcher.daemon.bootstrap.GradleDaemon") {
                result.gradleDaemons = true
                continue
            }
            let words = line.split(separator: " ")
            guard let program = words.first?.split(separator: "/").last,
                  program.hasPrefix("qemu-system") || program == "emulator" else { continue }
            for (index, word) in words.enumerated() {
                if word == "-avd", index + 1 < words.count {
                    result.emulators.insert(String(words[index + 1]))
                } else if word.hasPrefix("@"), word.count > 1 {
                    result.emulators.insert(String(word.dropFirst()))
                }
            }
        }
        return result
    }
}
