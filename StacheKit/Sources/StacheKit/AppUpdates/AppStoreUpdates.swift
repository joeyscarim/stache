import CoreServices
import Foundation

/// An installed app that came from the Mac App Store.
public struct AppStoreApp: Sendable, Hashable, Identifiable {
    public var id: String { url.path }
    public var url: URL
    public var bundleID: String
    public var name: String
    /// `CFBundleShortVersionString`, which the App Store lists as the version.
    public var version: String
    /// The App Store's ID for the app, from Spotlight. Nil when Spotlight hasn't indexed it.
    public var storeID: Int?

    public init(url: URL, bundleID: String, name: String, version: String, storeID: Int? = nil) {
        self.url = url
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.storeID = storeID
    }
}

/// The App Store's current listing for an app.
public struct AppStoreListing: Sendable, Hashable {
    public var storeID: Int
    public var bundleID: String
    public var version: String
    public var date: Date?
    public var size: Int64?
    public var notes: String?
    /// The macOS the version needs. Nil for iPhone and iPad apps, whose minimum is an iOS version.
    public var minimumSystemVersion: String?
    /// The app's page on apps.apple.com.
    public var pageURL: URL?

    public init(storeID: Int, bundleID: String, version: String, date: Date? = nil, size: Int64? = nil,
                notes: String? = nil, minimumSystemVersion: String? = nil, pageURL: URL? = nil) {
        self.storeID = storeID
        self.bundleID = bundleID
        self.version = version
        self.date = date
        self.size = size
        self.notes = notes
        self.minimumSystemVersion = minimumSystemVersion
        self.pageURL = pageURL
    }

    /// Opens the app's page in the App Store app, where its Update button is.
    public var storeURL: URL { URL(string: "macappstore://apps.apple.com/app/id\(storeID)")! }
}

/// What the App Store lists for an installed app, compared with the installed version.
public enum AppStoreStatus: Sendable, Hashable {
    case available(AppStoreListing)
    case upToDate
    /// The App Store has a newer version, but it needs a newer macOS, so the App Store won't offer it.
    case needsNewerMacOS(AppStoreListing)
    /// The App Store doesn't list the app: it was removed, or it's sold only in another country.
    case notListed
    /// The check couldn't be made. The text says why.
    case unavailable(String)

    public var listing: AppStoreListing? {
        switch self {
        case .available(let listing), .needsNewerMacOS(let listing): listing
        default: nil
        }
    }

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

/// Finds apps from the Mac App Store and asks the App Store for their current versions.
///
/// Checking reads the App Store's public lookup service (itunes.apple.com/lookup), a few
/// dozen apps per request, and changes nothing. Updates install in the App Store app:
/// installing from anywhere else needs Apple's private frameworks.
public struct AppStoreUpdates: Sendable {
    public typealias Fetch = AppUpdates.Fetch

    let applicationFolders: [URL]
    let fetch: Fetch
    /// The store country to ask first, like "us". Apps it doesn't list are asked about in the US store.
    let country: String
    let systemVersion: String
    let storeID: @Sendable (URL) -> Int?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser,
                applicationFolders: [URL]? = nil,
                country: String? = nil,
                systemVersion: String? = nil,
                fetch: Fetch? = nil,
                storeID: (@Sendable (URL) -> Int?)? = nil) {
        self.applicationFolders = applicationFolders ?? [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
        self.country = (country ?? Locale.current.region?.identifier ?? "us").lowercased()
        let os = ProcessInfo.processInfo.operatingSystemVersion
        self.systemVersion = systemVersion ?? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
        self.fetch = fetch ?? { request in try await Self.session.data(for: request) }
        self.storeID = storeID ?? Self.spotlightStoreID
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    /// Opens the Updates page of the App Store app.
    public static let updatesPageURL = URL(string: "macappstore://showUpdatesPage")!

    // MARK: Finding apps

    /// Apps in the application folders (and one folder down) with an App Store receipt, sorted by name.
    public func storeApps() -> [AppStoreApp] {
        func apps(in folder: URL, depth: Int) -> [URL] {
            LocalFiles.folders(in: folder).flatMap { url -> [URL] in
                if url.pathExtension == "app" { return [url] }
                return depth > 0 ? apps(in: url, depth: depth - 1) : []
            }
        }
        var seen = Set<String>()
        return applicationFolders.flatMap { apps(in: $0, depth: 1) }
            .filter { seen.insert($0.path).inserted }
            .compactMap(storeApp(at:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The app at `url`, if it came from the App Store. Read again after an update for its new version.
    public func storeApp(at url: URL) -> AppStoreApp? {
        let contents = url.appending(path: "Contents")
        guard LocalFiles.exists(contents.appending(path: "_MASReceipt/receipt")),
              let info = NSDictionary(contentsOf: contents.appending(path: "Info.plist")) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String,
              let version = (info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]) as? String,
              !version.isEmpty else { return nil }
        return AppStoreApp(url: url, bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent,
                           version: version, storeID: storeID(url))
    }

    private static func spotlightStoreID(_ url: URL) -> Int? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL),
              let value = MDItemCopyAttribute(item, "kMDItemAppStoreAdamID" as CFString) else { return nil }
        return (value as? NSNumber)?.intValue
    }

    // MARK: Checking

    /// Asks the App Store about every app, and compares what it lists with what's installed.
    public func check(_ apps: [AppStoreApp]) async -> [AppStoreApp.ID: AppStoreStatus] {
        guard !apps.isEmpty else { return [:] }
        var listings: [AppStoreApp.ID: AppStoreListing] = [:]
        var problem: String?
        for country in country == "us" ? ["us"] : [country, "us"] {
            let missing = apps.filter { listings[$0.id] == nil }
            guard !missing.isEmpty else { break }
            do {
                listings.merge(try await lookUp(missing, country: country)) { old, _ in old }
                problem = nil
            } catch is CancellationError {
                problem = "The check was stopped."
                break
            } catch {
                // Apps the failed lookup was asked about say why, rather than "not listed".
                problem = error.localizedDescription
            }
        }
        return Dictionary(uniqueKeysWithValues: apps.map { app in
            if let listing = listings[app.id] {
                return (app.id, Self.status(of: app, listing: listing, systemVersion: systemVersion))
            }
            return (app.id, problem.map(AppStoreStatus.unavailable) ?? .notListed)
        })
    }

    static func status(of app: AppStoreApp, listing: AppStoreListing, systemVersion: String) -> AppStoreStatus {
        guard SparkleVersion.isNewer(listing.version, than: app.version) else { return .upToDate }
        if let minimum = listing.minimumSystemVersion, SparkleVersion.isNewer(minimum, than: systemVersion) {
            return .needsNewerMacOS(listing)
        }
        return .available(listing)
    }

    /// Looks apps up by store ID where Spotlight knows it, else by bundle ID, 50 to a request.
    private func lookUp(_ apps: [AppStoreApp], country: String) async throws -> [AppStoreApp.ID: AppStoreListing] {
        var found: [AppStoreApp.ID: AppStoreListing] = [:]
        let byID = apps.filter { $0.storeID != nil }
        let byBundle = apps.filter { $0.storeID == nil }
        for batch in byID.chunked(50) {
            let listings = try await request("id", batch.map { String($0.storeID!) }, country: country)
            let ids = Dictionary(listings.map { ($0.storeID, $0) }, uniquingKeysWith: { first, _ in first })
            for app in batch { found[app.id] = ids[app.storeID!] }
        }
        for batch in byBundle.chunked(50) {
            let listings = try await request("bundleId", batch.map(\.bundleID), country: country)
            let ids = Dictionary(listings.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
            for app in batch { found[app.id] = ids[app.bundleID] }
        }
        return found
    }

    private func request(_ key: String, _ values: [String], country: String) async throws -> [AppStoreListing] {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: key, value: values.joined(separator: ",")),
            URLQueryItem(name: "entity", value: "desktopSoftware"),
            URLQueryItem(name: "country", value: country),
        ]
        let data: Data, response: URLResponse
        do {
            (data, response) = try await fetch(URLRequest(url: components.url!))
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LookupError(message: "Couldn't reach the App Store: \(error.localizedDescription)")
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw LookupError(message: "The App Store answered with error \(http.statusCode).")
        }
        return try Self.parse(data)
    }

    struct LookupError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static func parse(_ data: Data) throws -> [AppStoreListing] {
        struct Result: Decodable {
            var trackId: Int?
            var bundleId: String?
            var version: String?
            var kind: String?
            var currentVersionReleaseDate: String?
            var fileSizeBytes: String?
            var releaseNotes: String?
            var minimumOsVersion: String?
            var trackViewUrl: String?
        }
        struct Response: Decodable { var results: [Result] }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw LookupError(message: "The App Store's answer couldn't be read.")
        }
        let dates = ISO8601DateFormatter()
        return response.results.compactMap { result in
            guard let id = result.trackId, let bundleID = result.bundleId,
                  let version = result.version, !version.isEmpty else { return nil }
            return AppStoreListing(
                storeID: id, bundleID: bundleID, version: version,
                date: result.currentVersionReleaseDate.flatMap(dates.date(from:)),
                size: result.fileSizeBytes.flatMap { Int64($0) },
                notes: result.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                // "software" is an iPhone or iPad app, whose minimum is an iOS version.
                minimumSystemVersion: result.kind == "mac-software" ? result.minimumOsVersion : nil,
                pageURL: result.trackViewUrl.flatMap(URL.init(string:)))
        }
    }
}

private extension Array {
    func chunked(_ size: Int) -> [ArraySlice<Element>] {
        stride(from: 0, to: count, by: size).map { self[$0..<Swift.min($0 + size, count)] }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
