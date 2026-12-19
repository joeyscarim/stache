import Foundation
import Testing
@testable import StacheKit

@Suite struct SparkleVersionTests {
    private func order(_ a: String, _ b: String) -> ComparisonResult { SparkleVersion.compare(a, b) }

    @Test func comparesTheWaySparkleDoes() {
        #expect(order("1.10", "1.9") == .orderedDescending)
        #expect(order("1.0.1", "1.0") == .orderedDescending)
        #expect(order("1.0", "1.0.0") == .orderedSame)
        #expect(order("1.1", "1.0.5") == .orderedDescending)
        #expect(order("2.0b1", "2.0") == .orderedAscending)
        #expect(order("2.0b2", "2.0b1") == .orderedDescending)
        #expect(order("1.0.1", "1.0b1") == .orderedDescending)
        #expect(order("5118", "5004") == .orderedDescending)
        #expect(order("1.0 (42)", "1.0 (41)") == .orderedDescending)
        // Everything from a dash on is ignored.
        #expect(order("1.2-beta", "1.2") == .orderedSame)
        #expect(order("", "1") == .orderedAscending)
    }
}

@Suite struct AppcastTests {
    static let feed = """
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:atom="http://www.w3.org/2005/Atom">
      <channel>
        <title>Example</title>
        <atom:link href="https://example.com/feed" rel="self"/>
        <item>
          <title>Version 2.1</title>
          <pubDate>Tue, 10 Jun 2025 14:00:00 +0000</pubDate>
          <sparkle:version>210</sparkle:version>
          <sparkle:shortVersionString>2.1</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
          <description><![CDATA[<ul><li>Faster</li></ul>]]></description>
          <sparkle:deltas>
            <enclosure url="https://example.com/200-210.delta" sparkle:version="210" sparkle:deltaFrom="200" length="10"/>
          </sparkle:deltas>
          <enclosure url="https://example.com/Example-2.1.zip" length="5000000" type="application/octet-stream" sparkle:edSignature="x"/>
        </item>
        <item>
          <title>Version 3.0 beta</title>
          <sparkle:channel>beta</sparkle:channel>
          <enclosure url="https://example.com/Example-3.0b1.zip" sparkle:version="300" sparkle:shortVersionString="3.0b1" length="1"/>
        </item>
        <item>
          <title>Version 2.5</title>
          <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion>
          <enclosure url="https://example.com/Example-2.5.zip" sparkle:version="250" sparkle:shortVersionString="2.5" length="1"/>
        </item>
        <item>
          <title>Version 2.0</title>
          <link>https://example.com/2.0</link>
          <sparkle:criticalUpdate/>
          <sparkle:releaseNotesLink>https://example.com/notes/2.0</sparkle:releaseNotesLink>
          <enclosure url="https://example.com/Example-2.0.zip" sparkle:version="200" sparkle:shortVersionString="2.0"/>
        </item>
      </channel>
    </rss>
    """

    static let platform = Appcast.Platform(systemVersion: "27.2.0", isAppleSilicon: true)

    @Test func readsEachRelease() throws {
        let releases = try Appcast.releases(from: Data(Self.feed.utf8))
        #expect(releases.map(\.version) == ["210", "300", "250", "200"])

        let first = releases[0]
        #expect(first.displayVersion == "2.1")
        #expect(first.title == "Version 2.1")
        #expect(first.date == Date(timeIntervalSince1970: 1_749_564_000))
        // The full download, not the delta inside sparkle:deltas.
        #expect(first.downloadURL == URL(string: "https://example.com/Example-2.1.zip"))
        #expect(first.downloadSize == 5_000_000)
        #expect(first.notes == "<ul><li>Faster</li></ul>")
        #expect(first.minimumSystemVersion == "14.0")
        #expect(first.infoURL == nil)
        #expect(!first.isCritical)

        let last = releases[3]
        #expect(last.infoURL == URL(string: "https://example.com/2.0"))
        #expect(last.releaseNotesURL == URL(string: "https://example.com/notes/2.0"))
        #expect(last.isCritical)
        #expect(last.downloadSize == nil)
        #expect(releases[1].channel == "beta")
    }

    @Test func picksTheNewestStableReleaseForThisMac() throws {
        let releases = try Appcast.releases(from: Data(Self.feed.utf8))
        // 3.0b1 is on the beta channel and 2.5 needs a newer macOS.
        #expect(Appcast.newest(in: releases, on: Self.platform)?.version == "210")

        var intel = Self.platform
        intel.isAppleSilicon = false
        var armOnly = SparkleRelease(version: "400")
        armOnly.requiresAppleSilicon = true
        armOnly.downloadURL = URL(string: "https://example.com/4.zip")
        #expect(Appcast.newest(in: releases + [armOnly], on: Self.platform)?.version == "400")
        #expect(Appcast.newest(in: releases + [armOnly], on: intel)?.version == "210")

        var windows = SparkleRelease(version: "500")
        windows.os = "windows"
        #expect(Appcast.newest(in: [windows], on: Self.platform) == nil)

        var tooNew = SparkleRelease(version: "600")
        tooNew.maximumSystemVersion = "15.9"
        #expect(Appcast.newest(in: [tooNew], on: Self.platform) == nil)
    }

    @Test func offersBetasOnlyWhenAsked() throws {
        let releases = try Appcast.releases(from: Data(Self.feed.utf8))
        let beta = try #require(Appcast.newest(in: releases, on: Self.platform, channel: .beta))
        #expect(beta.version == "300")
        #expect(beta.isBeta)
        #expect(!releases[0].isBeta)

        func app(_ version: String) -> SparkleApp {
            SparkleApp(url: URL(fileURLWithPath: "/Applications/Example.app"), bundleID: "com.example", name: "Example", version: version)
        }
        #expect(AppUpdates.status(of: app("210"), releases: releases, platform: Self.platform).release == nil)
        #expect(AppUpdates.status(of: app("210"), releases: releases, platform: Self.platform, channel: .beta).release == beta)

        // Channel names are compared without case, and rough builds stay out even with betas on.
        var candidate = SparkleRelease(version: "310")
        candidate.channel = "RC"
        var nightly = SparkleRelease(version: "900")
        nightly.channel = "nightly"
        #expect(Appcast.newest(in: releases + [candidate, nightly], on: Self.platform, channel: .beta)?.version == "310")
        #expect(Appcast.newest(in: releases + [candidate, nightly], on: Self.platform)?.version == "210")
    }

    @Test func comparesWithTheBuildNumber() throws {
        let releases = try Appcast.releases(from: Data(Self.feed.utf8))
        func app(_ version: String) -> SparkleApp {
            SparkleApp(url: URL(fileURLWithPath: "/Applications/Example.app"), bundleID: "com.example", name: "Example", version: version)
        }
        #expect(AppUpdates.status(of: app("200"), releases: releases, platform: Self.platform).release?.displayVersion == "2.1")
        #expect(AppUpdates.status(of: app("210"), releases: releases, platform: Self.platform) == .upToDate(latest: releases[0]))
        #expect(AppUpdates.status(of: app("999"), releases: releases, platform: Self.platform) == .upToDate(latest: releases[0]))
        #expect(AppUpdates.status(of: app("1"), releases: [], platform: Self.platform) == .unavailable("The update feed lists no releases."))
    }

    @Test func informationOnlyReleasesCantBeInstalled() {
        var release = SparkleRelease(version: "2")
        #expect(release.isInformationOnly(installedVersion: "1"))
        release.downloadURL = URL(string: "https://example.com/a.zip")
        #expect(!release.isInformationOnly(installedVersion: "1"))
        release.informationalBelow = ["1.5"]
        #expect(release.isInformationOnly(installedVersion: "1"))
        #expect(!release.isInformationOnly(installedVersion: "1.6"))
        release.informationalBelow = []
        #expect(release.isInformationOnly(installedVersion: "1.6"))
    }

    @Test func readsInformationalUpdates() throws {
        let feed = """
        <rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>
          <sparkle:version>3</sparkle:version>
          <link>https://example.com/upgrade</link>
          <sparkle:informationalUpdate><sparkle:belowVersion>2</sparkle:belowVersion></sparkle:informationalUpdate>
        </item></channel></rss>
        """
        let release = try #require(try Appcast.releases(from: Data(feed.utf8)).first)
        #expect(release.informationalBelow == ["2"])
        #expect(release.downloadURL == nil)
    }

    @Test func refusesSomethingThatIsntXML() {
        #expect(throws: Appcast.ParseError.self) { try Appcast.releases(from: Data("<html><body>Not found".utf8)) }
    }
}

@Suite struct AppUpdatesTests {
    private func makeApp(_ folder: TestFolder, _ path: String, info: [String: Any], sparkle: Bool = true, receipt: Bool = false) throws {
        try folder.plist("\(path)/Contents/Info.plist", info)
        if sparkle {
            try folder.plist("\(path)/Contents/Frameworks/Sparkle.framework/Resources/Info.plist",
                             ["CFBundleShortVersionString": "2.6.4"])
        }
        if receipt { try folder.file("\(path)/Contents/_MASReceipt/receipt") }
    }

    @Test func findsAppsThatUpdateWithSparkle() throws {
        let folder = try TestFolder()
        try makeApp(folder, "Applications/Example.app", info: [
            "CFBundleIdentifier": "com.example.app", "CFBundleVersion": "200", "CFBundleShortVersionString": "2.0",
            "SUFeedURL": "\"https://example.com/appcast.xml\"",
        ])
        try makeApp(folder, "Applications/Utilities/Tool.app", info: [
            "CFBundleIdentifier": "com.example.tool", "CFBundleVersion": "5",
        ])
        try makeApp(folder, "Applications/Plain.app", info: ["CFBundleIdentifier": "com.example.plain", "CFBundleVersion": "1"], sparkle: false)
        try makeApp(folder, "Applications/Store.app", info: ["CFBundleIdentifier": "com.example.store", "CFBundleVersion": "1"], receipt: true)
        try makeApp(folder, "Applications/Setapp/Thing.app", info: ["CFBundleIdentifier": "com.example.thing-setapp", "CFBundleVersion": "1"])
        try makeApp(folder, "Applications/Saved.app", info: ["CFBundleIdentifier": "com.example.saved", "CFBundleVersion": "1"])

        let updates = AppUpdates(applicationFolders: [folder.url.appending(path: "Applications")],
                                 savedFeedURL: { $0 == "com.example.saved" ? "https://example.com/saved.xml" : nil })
        let apps = updates.sparkleApps()
        #expect(apps.map(\.name) == ["Example", "Saved", "Tool"])
        #expect(apps[0].feedURL == URL(string: "https://example.com/appcast.xml"))
        #expect(apps[0].displayVersion == "2.0")
        #expect(apps[0].version == "200")
        #expect(apps[0].sparkleVersion == "2.6.4")
        #expect(apps[1].feedURL == URL(string: "https://example.com/saved.xml"))
        #expect(apps[2].feedURL == nil)
        #expect(apps[2].displayVersion == "5")
    }

    @Test func checksAFeed() async throws {
        let app = SparkleApp(url: URL(fileURLWithPath: "/Applications/Example.app"), bundleID: "com.example", name: "Example",
                             version: "200", displayVersion: "2.0", feedURL: URL(string: "https://example.com/appcast.xml"),
                             sparkleVersion: "2.6.4")
        let updates = AppUpdates(applicationFolders: [], platform: AppcastTests.platform, fetch: { request in
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "Example/2.0 Sparkle/2.6.4")
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(AppcastTests.feed.utf8), response)
        })
        #expect(await updates.check(app).release?.version == "210")

        let missing = AppUpdates(applicationFolders: [], fetch: { request in
            (Data(), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        })
        #expect(await missing.check(app) == .unavailable("example.com answered with error 404."))

        var insecure = app
        insecure.feedURL = URL(string: "http://example.com/appcast.xml")
        #expect(await updates.check(insecure) == .unavailable("Its update address isn't secure (http), so Stache doesn't use it."))

        var noFeed = app
        noFeed.feedURL = nil
        #expect(await updates.check(noFeed) == .unavailable("Sets its update address in its own code, so only the app can check."))
    }
}

@Suite struct HomebrewUpdatesTests {
    static let outdated = """
    {"formulae": [
      {"name": "gh", "installed_versions": ["2.103.3"], "current_version": "2.107.0", "pinned": false, "pinned_version": null},
      {"name": "ca-certificates", "installed_versions": ["2026-10-20"], "current_version": "2026-12-03", "pinned": false, "pinned_version": null},
      {"name": "node", "installed_versions": ["24.1.0"], "current_version": "25.0.0", "pinned": true, "pinned_version": "24.1.0"}
    ], "casks": [
      {"name": "zulu@17", "installed_versions": ["17.0.21,17.70.111"], "current_version": "17.0.21.1,17.70.201", "pinned": false, "pinned_version": null},
      {"name": "magic-switch", "installed_versions": ["2.30.2"], "current_version": "3.4.1", "pinned": false, "pinned_version": null},
      {"name": "ghostty", "installed_versions": ["1.1"], "current_version": "1.2,abc", "pinned": false, "pinned_version": null},
      {"name": "zed", "installed_versions": ["0.200"], "current_version": "0.201", "pinned": false, "pinned_version": null}
    ]}
    """

    static func info(apps: URL) -> String {
        """
        {"formulae": [
          {"name": "gh", "desc": "GitHub command-line tool", "installed": [{"version": "2.103.3", "installed_on_request": true}]},
          {"name": "ca-certificates", "desc": "Mozilla CA certificate store", "installed": [{"version": "2026-10-20", "installed_on_request": false}]},
          {"name": "node", "desc": "JavaScript runtime", "installed": [{"version": "24.1.0", "installed_on_request": true}]}
        ], "casks": [
          {"token": "zulu@17", "name": ["Azul Zulu JDK"], "desc": "OpenJDK distribution", "artifacts": [
            {"uninstall": [{"pkgutil": "com.azulsystems.zulu.17"}]}, {"pkg": ["Install Zulu.pkg"]}]},
          {"token": "magic-switch", "name": ["Magic Switch"], "artifacts": [{"app": ["Magic Switch.app"], "target": "\(apps.path)/Magic Switch.app"}]},
          {"token": "ghostty", "name": ["Ghostty"], "artifacts": [{"app": ["Ghostty.app"], "target": "\(apps.path)/Ghostty.app"}, {"binary": ["x"]}]},
          {"token": "zed", "name": ["Zed"], "artifacts": [{"app": ["Zed.app"], "target": "\(apps.path)/Zed.app"}]}
        ]}
        """
    }

    @Test func listsWhatBrewWouldUpgrade() throws {
        let apps = FileManager.default.temporaryDirectory.appending(path: "brew-updates-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: apps) }
        // Ghostty is behind; Zed already updated itself; Magic Switch was deleted.
        for name in ["Ghostty.app", "Zed.app"] {
            try FileManager.default.createDirectory(at: apps.appending(path: name), withIntermediateDirectories: true)
        }
        let versions = ["Ghostty.app": "1.1.3", "Zed.app": "0.201.0"]

        let outdated = try HomebrewUpdates.parseOutdated(Data(Self.outdated.utf8))
        let info = try HomebrewUpdates.parseInfo(Data(Self.info(apps: apps).utf8))
        let updates = HomebrewUpdates.updates(outdated, info: info) { versions[$0.lastPathComponent] }
        #expect(updates.map(\.id) == ["formula:gh", "formula:ca-certificates", "formula:node", "cask:zulu@17", "cask:ghostty"])

        let gh = updates[0]
        #expect(gh.summary == "GitHub command-line tool")
        #expect(gh.installedVersion == "2.103.3" && gh.latestVersion == "2.107.0")
        #expect(!gh.isDependency && !gh.isPinned)
        #expect(gh.commandLine == "brew upgrade --formula gh")
        #expect(updates[1].isDependency)
        #expect(updates[2].isPinned)

        let zulu = updates[3]
        #expect(zulu.title == "Azul Zulu JDK")
        #expect(zulu.needsPassword)
        #expect(zulu.appURL == nil)
        #expect(zulu.commandLine == "brew upgrade --cask zulu@17")

        let ghostty = updates[4]
        #expect(ghostty.appURL?.lastPathComponent == "Ghostty.app")
        #expect(!ghostty.needsPassword)
    }

    @Test func readsBrewsErrors() {
        #expect(HomebrewUpdates.askedForPassword("sudo: a terminal is required to read the password; either use the -S option"))
        #expect(HomebrewUpdates.askedForPassword("sudo: no askpass program specified, try setting SUDO_ASKPASS"))
        #expect(!HomebrewUpdates.askedForPassword("Error: gh: SHA256 mismatch"))
        #expect(HomebrewUpdates.errorLine("==> Upgrading gh\nError: gh: SHA256 mismatch\n") == "gh: SHA256 mismatch")
        #expect(HomebrewUpdates.errorLine("warning\nlast line\n") == "last line")
        #expect(HomebrewUpdates.errorLine("") == nil)
    }
}
