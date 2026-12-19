import Foundation

/// An installed app that updates itself with Sparkle.
public struct SparkleApp: Sendable, Hashable, Identifiable {
    public var id: String { url.path }
    public var url: URL
    public var bundleID: String
    public var name: String
    /// `CFBundleVersion`, which Sparkle compares releases against.
    public var version: String
    /// `CFBundleShortVersionString`, like "2.4.1". Falls back to `version`.
    public var displayVersion: String
    /// Where the app looks for updates. Nil when the app sets it in its code.
    public var feedURL: URL?
    /// The bundled Sparkle's version, like "2.6.4".
    public var sparkleVersion: String?

    public init(url: URL, bundleID: String, name: String, version: String, displayVersion: String? = nil,
                feedURL: URL? = nil, sparkleVersion: String? = nil) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.displayVersion = displayVersion ?? version
        self.feedURL = feedURL
        self.sparkleVersion = sparkleVersion
    }
}

/// What checking an app's update feed found.
public enum UpdateStatus: Sendable, Hashable {
    case available(SparkleRelease)
    /// `latest` is the newest release for this Mac, if the feed has one.
    case upToDate(latest: SparkleRelease?)
    /// The check couldn't be made or didn't finish. The text says why.
    case unavailable(String)

    public var release: SparkleRelease? {
        if case .available(let release) = self { return release }
        return nil
    }
}

/// Finds apps that update with Sparkle and checks their update feeds.
///
/// Checking only reads: it downloads each app's appcast and compares versions the way
/// Sparkle does. It never runs Sparkle against another app, because Sparkle records every
/// check in the app's own preferences (`SULastCheckTime`), which would shift that app's
/// update schedule. Installing goes through Sparkle, in the app.
public struct AppUpdates: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    let applicationFolders: [URL]
    let platform: Appcast.Platform
    let fetch: Fetch
    /// A feed URL an app saved in its preferences, which Sparkle prefers over Info.plist.
    let savedFeedURL: @Sendable (String) -> String?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                applicationFolders: [URL]? = nil,
                platform: Appcast.Platform = .current,
                fetch: Fetch? = nil,
                savedFeedURL: (@Sendable (String) -> String?)? = nil) {
        self.applicationFolders = applicationFolders ?? [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
        self.platform = platform
        self.fetch = fetch ?? { request in try await Self.session.data(for: request) }
        self.savedFeedURL = savedFeedURL ?? { bundleID in
            CFPreferencesCopyAppValue("SUFeedURL" as CFString, bundleID as CFString) as? String
        }
    }

    /// No cookies or disk cache, so checks leave nothing behind.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    // MARK: Finding apps

    /// Apps in the application folders (and one folder down) that bundle Sparkle or name a
    /// Sparkle feed, sorted by name. Mac App Store and Setapp copies are left out: their
    /// store updates them.
    public func sparkleApps() -> [SparkleApp] {
        func apps(in folder: URL, depth: Int) -> [URL] {
            LocalFiles.folders(in: folder).flatMap { url -> [URL] in
                if url.pathExtension == "app" { return [url] }
                return depth > 0 ? apps(in: url, depth: depth - 1) : []
            }
        }
        var seen = Set<String>()
        return applicationFolders.flatMap { apps(in: $0, depth: 1) }
            .filter { seen.insert($0.path).inserted }
            .compactMap(sparkleApp(at:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The app at `url`, if it updates with Sparkle. Read again after an update for its new version.
    public func sparkleApp(at url: URL) -> SparkleApp? {
        let contents = url.appending(path: "Contents")
        guard let info = NSDictionary(contentsOf: contents.appending(path: "Info.plist")) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String else { return nil }
        let framework = contents.appending(path: "Frameworks/Sparkle.framework")
        let plistFeed = (info["SUFeedURL"] ?? info["SUFeedUrl"]) as? String
        guard LocalFiles.exists(framework) || plistFeed != nil else { return nil }
        if LocalFiles.exists(contents.appending(path: "_MASReceipt")) || bundleID.hasSuffix("-setapp") { return nil }

        let version = (info["CFBundleVersion"] as? String) ?? (info["CFBundleShortVersionString"] as? String)
        guard let version, !version.isEmpty else { return nil }
        let sparkleInfo = NSDictionary(contentsOf: framework.appending(path: "Resources/Info.plist"))
        return SparkleApp(
            url: url, bundleID: bundleID,
            name: url.deletingPathExtension().lastPathComponent,
            version: version,
            displayVersion: info["CFBundleShortVersionString"] as? String,
            feedURL: (savedFeedURL(bundleID) ?? plistFeed).flatMap(Self.feedURL),
            sparkleVersion: (sparkleInfo?["CFBundleShortVersionString"] as? String)?.split(separator: " ").first.map(String.init))
    }

    /// Some apps quote the URL in Info.plist: `"https://example.com/appcast.xml"`.
    static func feedURL(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: CharacterSet(charactersIn: "'\"").union(.whitespacesAndNewlines))
        guard let url = URL(string: trimmed), url.scheme != nil, url.host != nil else { return nil }
        return url
    }

    // MARK: Checking

    /// Checks one app's feed for releases on `channel`.
    public func check(_ app: SparkleApp, channel: ReleaseChannel = .stable) async -> UpdateStatus {
        guard let feedURL = app.feedURL else {
            return .unavailable("Sets its update address in its own code, so only the app can check.")
        }
        guard feedURL.scheme?.lowercased() == "https" else {
            return .unavailable("Its update address isn't secure (\(feedURL.scheme ?? "no https")), so Stache doesn't use it.")
        }
        let host = feedURL.host ?? feedURL.absoluteString
        var request = URLRequest(url: feedURL)
        // What the app's own updater sends, so servers answer the same way.
        request.setValue("\(app.name)/\(app.displayVersion) Sparkle/\(app.sparkleVersion ?? "2")", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml,*/*;q=0.1", forHTTPHeaderField: "Accept")

        let data: Data
        do {
            let (body, response) = try await fetch(request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .unavailable("\(host) answered with error \(http.statusCode).")
            }
            data = body
        } catch is CancellationError {
            return .unavailable("The check was stopped.")
        } catch {
            if (error as? URLError)?.code == .cancelled { return .unavailable("The check was stopped.") }
            return .unavailable("Couldn't reach \(host): \(error.localizedDescription)")
        }

        guard let releases = try? Appcast.releases(from: data) else {
            return .unavailable("The update feed from \(host) couldn't be read.")
        }
        return Self.status(of: app, releases: releases, platform: platform, channel: channel)
    }

    static func status(of app: SparkleApp, releases: [SparkleRelease], platform: Appcast.Platform,
                       channel: ReleaseChannel = .stable) -> UpdateStatus {
        guard let newest = Appcast.newest(in: releases, on: platform, channel: channel) else {
            return releases.isEmpty ? .unavailable("The update feed lists no releases.") : .upToDate(latest: nil)
        }
        return SparkleVersion.isNewer(newest.version, than: app.version) ? .available(newest) : .upToDate(latest: newest)
    }

    /// Checks every app, a few at a time, reporting each result as it arrives.
    public func checkAll(_ apps: [SparkleApp], channel: ReleaseChannel = .stable, concurrency: Int = 8,
                         onResult: @Sendable @escaping (SparkleApp, UpdateStatus) async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            var pending = apps.makeIterator()
            for _ in 0..<concurrency {
                guard let app = pending.next() else { break }
                group.addTask { await onResult(app, await check(app, channel: channel)) }
            }
            for await _ in group {
                guard !Task.isCancelled, let app = pending.next() else { continue }
                group.addTask { await onResult(app, await check(app, channel: channel)) }
            }
        }
    }
}
