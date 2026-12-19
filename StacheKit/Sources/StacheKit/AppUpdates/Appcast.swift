import Foundation

/// One release in a Sparkle appcast: an `<item>` in the app's update feed.
public struct SparkleRelease: Sendable, Hashable {
    /// `sparkle:version`, compared with the app's `CFBundleVersion`.
    public var version: String
    /// `sparkle:shortVersionString`, like "2.4.1". Falls back to `version`.
    public var displayVersion: String
    public var title: String?
    public var date: Date?
    /// The enclosure's file. Nil for information-only releases.
    public var downloadURL: URL?
    /// The enclosure's `length`, in bytes, when the feed gives one.
    public var downloadSize: Int64?
    /// The item's `<description>`: release notes, usually HTML.
    public var notes: String?
    /// `sparkle:format` of the description: "html" (the default), "markdown" or "plain-text".
    public var notesFormat: String?
    public var releaseNotesURL: URL?
    /// The item's `<link>`: a web page for the release, used when there's nothing to download.
    public var infoURL: URL?
    public var minimumSystemVersion: String?
    public var maximumSystemVersion: String?
    public var channel: String?
    public var requiresAppleSilicon = false
    /// `sparkle:os` on the enclosure, like "macos" or "windows".
    public var os: String?
    public var isCritical = false
    /// Nil if the release can be installed. Empty if it's information-only for everyone,
    /// otherwise the versions it's information-only below (`sparkle:belowVersion`).
    public var informationalBelow: [String]?

    /// Whether the release is on a channel other than Sparkle's default one, like "beta".
    public var isBeta: Bool { channel != nil }

    public init(version: String, displayVersion: String? = nil) {
        self.version = version
        self.displayVersion = displayVersion ?? version
    }

    /// Whether this release only points to a web page for the installed version, so it
    /// can't be installed in place.
    public func isInformationOnly(installedVersion: String) -> Bool {
        if downloadURL == nil { return true }
        guard let below = informationalBelow else { return false }
        return below.isEmpty || below.contains { SparkleVersion.compare(installedVersion, $0) == .orderedAscending }
    }
}

/// Which releases to offer: only the ones on Sparkle's default channel, which is what an
/// app's own updater offers, or betas too.
public enum ReleaseChannel: String, Sendable, CaseIterable {
    case stable
    case beta

    /// The Sparkle channels this includes besides the default one. Apps name their own
    /// channels; these are the names used for test releases. "alpha", "nightly" and "dev"
    /// builds are left out as too rough.
    public var allowed: Set<String> {
        switch self {
        case .stable: []
        case .beta: ["beta", "rc", "preview", "prerelease", "pre-release"]
        }
    }
}

/// Reads Sparkle appcasts (RSS with Sparkle's extra elements) and picks the update the
/// app's own updater would offer.
public enum Appcast {
    public struct Platform: Sendable {
        /// The running macOS, like "27.2.0".
        public var systemVersion: String
        public var isAppleSilicon: Bool

        public init(systemVersion: String, isAppleSilicon: Bool) {
            self.systemVersion = systemVersion
            self.isAppleSilicon = isAppleSilicon
        }

        public static var current: Platform {
            let os = ProcessInfo.processInfo.operatingSystemVersion
            #if arch(arm64)
            let arm = true
            #else
            let arm = false
            #endif
            return Platform(systemVersion: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)", isAppleSilicon: arm)
        }
    }

    public struct ParseError: Error, Sendable {}

    /// Every release in the feed that has a version, in feed order.
    public static func releases(from data: Data) throws -> [SparkleRelease] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else { throw ParseError() }
        return reader.releases
    }

    /// Whether a release is meant for this Mac, and on the default channel or one `channel` allows.
    public static func runs(_ release: SparkleRelease, on platform: Platform, channel: ReleaseChannel = .stable) -> Bool {
        if let name = release.channel, !channel.allowed.contains(name.lowercased()) { return false }
        if let os = release.os, os != "macos" { return false }
        if release.requiresAppleSilicon && !platform.isAppleSilicon { return false }
        if let minimum = release.minimumSystemVersion,
           SparkleVersion.compare(platform.systemVersion, minimum) == .orderedAscending { return false }
        if let maximum = release.maximumSystemVersion,
           SparkleVersion.compare(platform.systemVersion, maximum) == .orderedDescending { return false }
        return true
    }

    /// The newest release for this Mac, or nil if the feed has none.
    public static func newest(in releases: [SparkleRelease], on platform: Platform,
                              channel: ReleaseChannel = .stable) -> SparkleRelease? {
        releases.filter { runs($0, on: platform, channel: channel) }.reduce(nil) { best, release in
            guard let best else { return release }
            return SparkleVersion.isNewer(release.version, than: best.version) ? release : best
        }
    }

    /// Reads the feed one element at a time. Only Sparkle's own prefix is dropped from
    /// element names, so `atom:link` never stands in for an item's `<link>`.
    private final class Reader: NSObject, XMLParserDelegate {
        var releases: [SparkleRelease] = []

        private var item: [String: String]?
        private var enclosure: [String: String]?
        private var text = ""
        private var path: [String] = []
        private var belowVersions: [String] = []
        private var hasInformational = false
        private var isCritical = false

        private static func local(_ name: String) -> String {
            name.hasPrefix("sparkle:") ? String(name.dropFirst("sparkle:".count)) : name
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            let name = Self.local(elementName)
            path.append(name)
            text = ""
            switch name {
            case "item":
                item = [:]
                enclosure = nil
                belowVersions = []
                hasInformational = false
                isCritical = false
            case "enclosure" where item != nil && !path.contains("deltas"):
                enclosure = Dictionary(uniqueKeysWithValues: attributes.map { (Self.local($0.key), $0.value) })
            case "description" where item != nil:
                if let format = attributes["sparkle:format"] { item?["format"] = format }
            case "informationalUpdate" where item != nil:
                hasInformational = true
            case "criticalUpdate" where item != nil:
                isCritical = true
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            text += String(decoding: CDATABlock, as: UTF8.self)
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
            let name = Self.local(elementName)
            defer { path.removeLast(); text = "" }
            guard item != nil else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)

            if name == "item" {
                if let release = makeRelease() { releases.append(release) }
                item = nil
                return
            }
            // Only the item's own children, not ones nested in deltas or other containers.
            guard path.count >= 2, path[path.count - 2] == "item" || name == "belowVersion" else { return }
            if name == "belowVersion" {
                if path.contains("informationalUpdate"), !value.isEmpty { belowVersions.append(value) }
                return
            }
            if !value.isEmpty, item?[name] == nil { item?[name] = value }
        }

        private func makeRelease() -> SparkleRelease? {
            guard let item else { return nil }
            let enclosure = enclosure ?? [:]
            guard let version = enclosure["version"] ?? item["version"] else { return nil }
            var release = SparkleRelease(version: version,
                                         displayVersion: enclosure["shortVersionString"] ?? item["shortVersionString"])
            release.title = item["title"]
            release.date = item["pubDate"].flatMap(Self.date)
            release.downloadURL = enclosure["url"].flatMap(Self.url)
            release.downloadSize = enclosure["length"].flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil }
            release.notes = item["description"]
            release.notesFormat = item["format"]
            release.releaseNotesURL = item["releaseNotesLink"].flatMap(Self.url)
            release.infoURL = item["link"].flatMap(Self.url)
            release.minimumSystemVersion = item["minimumSystemVersion"]
            release.maximumSystemVersion = item["maximumSystemVersion"]
            release.channel = item["channel"]
            release.requiresAppleSilicon = item["hardwareRequirements"]?.split(separator: ",")
                .contains { $0.trimmingCharacters(in: .whitespaces) == "arm64" } ?? false
            release.os = enclosure["os"]
            release.isCritical = isCritical
            release.informationalBelow = hasInformational ? belowVersions : nil
            return release
        }

        private static func url(_ string: String) -> URL? {
            URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        /// RSS dates: "Tue, 10 Jun 2025 14:00:00 +0000", sometimes without the weekday or seconds.
        static func date(_ string: String) -> Date? {
            for format in ["EEE, dd MMM yyyy HH:mm:ss Z", "dd MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm Z",
                           "EEE, dd MMM yyyy HH:mm:ss zzz", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd"] {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = format
                if let date = formatter.date(from: string) { return date }
            }
            return nil
        }
    }
}
