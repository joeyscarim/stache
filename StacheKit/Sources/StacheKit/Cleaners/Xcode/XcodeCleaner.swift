import Foundation

/// Derived data, simulators, runtimes, device support, archives and caches.
public struct XcodeCleaner: Cleaner {
    public let id = "xcode"
    public let title = "Xcode"
    public let symbol = "hammer"

    public let relatedApps = [
        RelatedApp(bundleID: "com.apple.dt.Xcode", name: "Xcode"),
        RelatedApp(bundleID: "com.apple.iphonesimulator", name: "Simulator"),
    ]

    public enum Category {
        public static let derivedData = "derived-data"
        public static let simulators = "simulators"
        public static let runtimes = "runtimes"
        public static let deviceSupport = "device-support"
        public static let archives = "archives"
        public static let caches = "caches"
    }

    public let categories = [
        CleanCategory(id: Category.derivedData, title: "Derived Data",
                      summary: "Build products and indexes for each project. Xcode rebuilds them on the next build.",
                      symbol: "hammer"),
        CleanCategory(id: Category.simulators, title: "Simulators",
                      summary: "Simulator devices, with the apps and data installed on them.",
                      symbol: "iphone"),
        CleanCategory(id: Category.runtimes, title: "Simulator Runtimes",
                      summary: "The OS each simulator runs. Xcode downloads them again when you need one.",
                      symbol: "square.stack.3d.up"),
        CleanCategory(id: Category.deviceSupport, title: "Device Support",
                      summary: "Debug symbols copied from your devices. Copied again the next time you connect that device.",
                      symbol: "cable.connector"),
        CleanCategory(id: Category.archives, title: "Archives",
                      summary: "Builds you archived for distribution. They hold the dSYMs used to read crash reports.",
                      symbol: "archivebox"),
        CleanCategory(id: Category.caches, title: "Caches and Logs",
                      summary: "Caches Xcode and its tools fill again on their own, plus device and simulator logs.",
                      symbol: "tray.full"),
    ]

    let home: URL
    let derivedData: URL
    let archives: URL
    let simulators: SimulatorProviding

    /// - Parameters:
    ///   - home: The home folder to look in. Tests point this at a temporary folder.
    ///   - derivedData: Where derived data lives. Defaults to Xcode's setting, or `~/Library/Developer/Xcode/DerivedData`.
    ///   - archives: Where archives live. Defaults to Xcode's setting, or `~/Library/Developer/Xcode/Archives`.
    public init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        derivedData: URL? = nil,
        archives: URL? = nil,
        simulators: SimulatorProviding = Simctl()
    ) {
        self.home = home
        let xcode = home.appending(path: "Library/Developer/Xcode")
        let settings = XcodeSettings()
        self.derivedData = derivedData ?? settings.customDerivedData ?? xcode.appending(path: "DerivedData")
        self.archives = archives ?? settings.customArchives ?? xcode.appending(path: "Archives")
        self.simulators = simulators
    }

    private var library: URL { home.appending(path: "Library") }
    private var xcodeFolder: URL { library.appending(path: "Developer/Xcode") }

    public var allowedRoots: [URL] {
        [
            derivedData,
            archives,
            xcodeFolder,
            library.appending(path: "Developer/CoreSimulator"),
            library.appending(path: "Caches"),
            library.appending(path: "Logs/CoreSimulator"),
        ]
    }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([
            ScanSource("Derived Data") { findDerivedData() },
            ScanSource("Archives") { findArchives() },
            ScanSource("Device Support") { findDeviceSupport() },
            ScanSource("Caches") { findCaches() },
            ScanSource("Simulators") { try await findSimulatorsAndRuntimes() },
        ])
    }

    // MARK: Derived data

    func findDerivedData() -> [Candidate] {
        folders(in: derivedData).map { folder in
            let name = folder.lastPathComponent
            if name.hasSuffix(".noindex") {
                // Shared caches like ModuleCache.noindex and SymbolCache.noindex.
                let title = String(name.dropLast(".noindex".count))
                    .replacingOccurrences(of: "Cache", with: " Cache")
                return Candidate(CleanableItem(
                    id: folder.path, categoryID: Category.derivedData,
                    title: title, subtitle: "Shared by all projects", symbol: "shippingbox",
                    lastUsed: modificationDate(folder), safety: .rebuilds, action: .files([folder])))
            }

            let info = NSDictionary(contentsOf: folder.appending(path: "info.plist"))
            let workspace = (info?["WorkspacePath"] as? String).map { URL(fileURLWithPath: $0) }
            let lastUsed = info?["LastAccessedDate"] as? Date ?? modificationDate(folder)

            var badges: [Badge] = []
            if let workspace, !FileManager.default.fileExists(atPath: workspace.path) {
                badges.append(Badge("Project deleted", tone: .good,
                                    help: "The project this was built from no longer exists."))
            }
            let title = workspace?.deletingPathExtension().lastPathComponent
                ?? name.components(separatedBy: "-").dropLast().joined(separator: "-")
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.derivedData,
                title: title.isEmpty ? name : title,
                subtitle: workspace.map { abbreviate($0.path) },
                symbol: workspace?.pathExtension == "xcworkspace" ? "square.grid.2x2" : "hammer",
                lastUsed: lastUsed, safety: .rebuilds, badges: badges, action: .files([folder])))
        }
    }

    // MARK: Archives

    func findArchives() -> [Candidate] {
        var emptyDays: [URL] = []
        var candidates: [Candidate] = []
        for day in folders(in: archives) {
            let entries = contents(of: day).filter { $0.lastPathComponent != ".DS_Store" }
            let archivesInDay = entries.filter { $0.pathExtension == "xcarchive" }
            if entries.isEmpty {
                emptyDays.append(day)
                continue
            }
            // When an archive is all that's in its date folder, remove the folder with it,
            // so no empty date folders are left behind.
            let onlyOne = archivesInDay.count == 1 && entries.count == 1
            candidates += archivesInDay.map { archive in
                Candidate(archiveItem(archive, removing: onlyOne ? day : archive))
            }
        }
        if !emptyDays.isEmpty {
            candidates.append(Candidate(CleanableItem(
                id: archives.path + "#empty", categoryID: Category.archives,
                title: "Empty archive folders",
                subtitle: "\(emptyDays.count) date \(emptyDays.count == 1 ? "folder" : "folders") with no archives left in \(emptyDays.count == 1 ? "it" : "them")",
                symbol: "folder", lastUsed: emptyDays.compactMap(modificationDate).max(), safety: .rebuilds,
                badges: [Badge("Empty", tone: .good, help: "Left behind when archives were deleted.")],
                action: .files(emptyDays)), measure: []))  // Empty, so measuring would drop it.
        }
        return candidates
    }

    private func archiveItem(_ archive: URL, removing target: URL) -> CleanableItem {
        let info = NSDictionary(contentsOf: archive.appending(path: "Info.plist"))
        let app = info?["ApplicationProperties"] as? [String: Any]
        let version = app?["CFBundleShortVersionString"] as? String
        let build = app?["CFBundleVersion"] as? String
        let name = info?["Name"] as? String ?? archive.deletingPathExtension().lastPathComponent
        var title = name
        if let version { title += " \(version)" }
        if let build { title += " (\(build))" }
        return CleanableItem(
            id: archive.path, categoryID: Category.archives,
            title: title, subtitle: app?["CFBundleIdentifier"] as? String,
            symbol: "archivebox",
            lastUsed: info?["CreationDate"] as? Date ?? modificationDate(archive),
            safety: .permanent, badges: Self.uploadBadges(info?["Distributions"] as? [[String: Any]]),
            action: .files([target]))
    }

    /// Xcode records each distribution in the archive's Info.plist. One whose upload
    /// succeeded means App Store Connect has the build and its symbols.
    static func uploadBadges(_ distributions: [[String: Any]]?) -> [Badge] {
        guard let distributions, !distributions.isEmpty else {
            return [Badge("Not uploaded", help: "Xcode has no record of distributing this archive.")]
        }
        let uploaded = distributions.contains {
            ($0["uploadEvent"] as? [String: Any])?["state"] as? String == "success"
        }
        return uploaded
            ? [Badge("Uploaded", tone: .good, help: "Uploaded to App Store Connect, which keeps the build and its crash report symbols.")]
            : [Badge("Upload failed", tone: .warning, help: "Xcode tried to distribute this archive, but no upload succeeded.")]
    }

    // MARK: Device support

    func findDeviceSupport() -> [Candidate] {
        let platforms = ["iOS", "watchOS", "tvOS", "visionOS", "xrOS", "macOS"]
        return platforms.flatMap { platform -> [Candidate] in
            let parent = xcodeFolder.appending(path: "\(platform) DeviceSupport")
            let entries = folders(in: parent).map { folder in
                (folder: folder, parsed: DeviceSupportName(folder.lastPathComponent))
            }
            let newest = entries.compactMap(\.parsed?.version)
                .max { $0.compare($1, options: .numeric) == .orderedAscending }

            return entries.map { entry in
                let displayPlatform = platform == "xrOS" ? "visionOS" : platform
                var title = entry.folder.lastPathComponent
                var badges: [Badge] = []
                if let parsed = entry.parsed {
                    title = "\(displayPlatform) \(parsed.version)" + (parsed.build.map { " (\($0))" } ?? "")
                    if parsed.version == newest {
                        badges.append(Badge("Newest", help: "The newest \(displayPlatform) version here, likely the one on your device."))
                    }
                }
                return Candidate(CleanableItem(
                    id: entry.folder.path, categoryID: Category.deviceSupport,
                    title: title, subtitle: entry.parsed?.model,
                    symbol: Self.deviceSymbol(displayPlatform),
                    lastUsed: modificationDate(entry.folder), safety: .redownloads,
                    badges: badges, action: .files([entry.folder]),
                    isOlderVersion: newest != nil && entry.parsed != nil && entry.parsed?.version != newest))
            }
        }
    }

    // MARK: Caches

    public var claimedPaths: [URL] {
        cachePlaces.map(\.url) + [simulatorLogs]
    }

    private var simulatorLogs: URL { library.appending(path: "Logs/CoreSimulator") }

    private var cachePlaces: [(title: String, subtitle: String, url: URL, symbol: String, safety: Safety)] {
        let caches = library.appending(path: "Caches")
        return [
            ("Xcode Cache", "Xcode's own caches", caches.appending(path: "com.apple.dt.Xcode"), "hammer", .rebuilds),
            ("Swift Package Cache", "Package sources downloaded for all projects",
             caches.appending(path: "org.swift.swiftpm"), "shippingbox", .redownloads),
            ("CocoaPods Cache", "Pods downloaded for all projects",
             caches.appending(path: "CocoaPods"), "shippingbox", .redownloads),
            ("SwiftUI Previews", "Simulators and builds used by Xcode Previews",
             xcodeFolder.appending(path: "UserData/Previews"), "eye", .rebuilds),
            ("Simulator Caches", "Shared caches CoreSimulator rebuilds when needed",
             library.appending(path: "Developer/CoreSimulator/Caches"), "iphone", .rebuilds),
            ("Documentation Cache", "Downloaded developer documentation",
             xcodeFolder.appending(path: "DocumentationCache"), "book", .redownloads),
            ("Device Logs", "Logs and crash reports copied from your devices",
             xcodeFolder.appending(path: "DeviceLogs"), "doc.text", .permanent),
            ("iOS Device Logs", "Logs copied from your devices by older Xcode versions",
             xcodeFolder.appending(path: "iOS Device Logs"), "doc.text", .permanent),
        ]
    }

    func findCaches() -> [Candidate] {
        var candidates = cachePlaces.compactMap { place -> Candidate? in
            guard FileManager.default.fileExists(atPath: place.url.path) else { return nil }
            return Candidate(CleanableItem(
                id: place.url.path, categoryID: Category.caches,
                title: place.title, subtitle: place.subtitle, symbol: place.symbol,
                lastUsed: modificationDate(place.url), safety: place.safety, action: .files([place.url])))
        }

        // Simulator logs: remove what's inside, since the folder itself is shared.
        let logContents = contents(of: simulatorLogs)
        if !logContents.isEmpty {
            candidates.append(Candidate(CleanableItem(
                id: simulatorLogs.path, categoryID: Category.caches,
                title: "Simulator Logs", subtitle: "Logs written by simulators", symbol: "doc.text",
                lastUsed: modificationDate(simulatorLogs), safety: .permanent, action: .files(logContents))))
        }
        return candidates
    }

    // MARK: Simulators and runtimes

    func findSimulatorsAndRuntimes() async throws -> [Candidate] {
        async let devicesResult = simulators.devices()
        async let runtimesResult = Result { try await simulators.runtimes() }
        let devices = try await devicesResult

        var candidates = devices.map(simulatorCandidate)

        // Runtimes are optional: older Xcode versions don't have `simctl runtime`.
        if case .success(let runtimes) = await runtimesResult {
            let useCounts = Dictionary(grouping: devices, by: \.runtimeID).mapValues(\.count)
            candidates += runtimes.map { runtimeCandidate($0, simulatorsUsing: $0.runtimeID.flatMap { useCounts[$0] } ?? 0) }
        }
        return candidates
    }

    private func simulatorCandidate(_ device: SimulatorDevice) -> Candidate {
        var badges: [Badge] = []
        if !device.isAvailable {
            badges.append(Badge("Unavailable", tone: .good,
                                help: device.availabilityError ?? "Its runtime isn't installed, so it can't run."))
        }
        if device.lastUsed == nil {
            badges.append(Badge("Never used", tone: .good))
        }
        let item = CleanableItem(
            id: "simulator:\(device.udid)", categoryID: Category.simulators,
            title: device.name, subtitle: Simctl.runtimeName(device.runtimeID),
            symbol: Self.simulatorSymbol(device.name),
            lastUsed: device.lastUsed, safety: .permanent, badges: badges,
            action: .command(executable: Simctl.xcrun, arguments: ["simctl", "delete", device.udid]),
            disabledReason: device.isBooted ? "Running. Shut it down first." : nil)
        return Candidate(item, measure: device.folder.map { [$0] } ?? [])
    }

    private func runtimeCandidate(_ runtime: SimulatorRuntime, simulatorsUsing count: Int) -> Candidate {
        let platform = Simctl.platformName(runtime.platformID)
        var badges: [Badge] = []
        if count > 0 {
            badges.append(Badge(count == 1 ? "1 simulator" : "\(count) simulators",
                                help: "Simulators on this runtime become unavailable if you remove it."))
        } else {
            badges.append(Badge("No simulators", tone: .good))
        }
        if runtime.state != "Ready" {
            badges.append(Badge(runtime.state, tone: .warning))
        }
        let item = CleanableItem(
            id: "runtime:\(runtime.identifier)", categoryID: Category.runtimes,
            title: "\(platform) \(runtime.version)", subtitle: runtime.build.isEmpty ? nil : "Build \(runtime.build)",
            symbol: Self.deviceSymbol(platform),
            usage: DiskUsage(bytes: runtime.sizeBytes),
            lastUsed: runtime.lastUsed, safety: .redownloads, badges: badges,
            action: .command(executable: Simctl.xcrun, arguments: ["simctl", "runtime", "delete", runtime.identifier]),
            disabledReason: runtime.isDeletable ? nil : "Built into Xcode, so it can't be removed on its own.")
        return Candidate(item, measure: [])
    }

    // MARK: Helpers

    private func folders(in url: URL) -> [URL] { LocalFiles.folders(in: url) }
    private func contents(of url: URL) -> [URL] { LocalFiles.contents(of: url) }
    private func modificationDate(_ url: URL) -> Date? { LocalFiles.modificationDate(url) }
    private func abbreviate(_ path: String) -> String { LocalFiles.abbreviate(path, home: home) }

    static func deviceSymbol(_ platform: String) -> String {
        switch platform {
        case "watchOS": "applewatch"
        case "tvOS": "appletv"
        case "visionOS", "xrOS": "visionpro"
        case "macOS": "macbook"
        default: "iphone"
        }
    }

    static func simulatorSymbol(_ name: String) -> String {
        if name.contains("iPad") { return "ipad" }
        if name.contains("Watch") { return "applewatch" }
        if name.contains("TV") { return "appletv" }
        if name.contains("Vision") { return "visionpro" }
        return "iphone"
    }
}

/// Reads Xcode's own settings for custom derived data and archive folders.
struct XcodeSettings {
    var customDerivedData: URL?
    var customArchives: URL?

    init(defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.dt.Xcode")) {
        customDerivedData = Self.path(defaults?.string(forKey: "IDECustomDerivedDataLocation"))
        customArchives = Self.path(defaults?.string(forKey: "IDECustomDistributionArchivesLocation"))
    }

    private static func path(_ value: String?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        return URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
    }
}

/// Parses device support folder names like "iPhone15,2 17.0 (21A329)" or "16.4.1 (20E252) arm64e".
struct DeviceSupportName: Equatable {
    var model: String?
    var version: String
    var build: String?

    init?(_ name: String) {
        guard let match = name.firstMatch(of: /(\d+(?:\.\d+)+)(?:\s*\(([0-9A-Za-z]+)\))?/) else { return nil }
        version = String(match.1)
        build = match.2.map(String.init)
        let before = name[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
        model = before.isEmpty ? nil : before
    }
}
