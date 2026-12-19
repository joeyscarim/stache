import Foundation
import Testing
@testable import StacheKit

@Suite struct AppStoreUpdatesTests {
    /// What itunes.apple.com/lookup answers, trimmed to the fields Stache reads.
    static let lookup = """
    {"resultCount": 3, "results": [
      {"kind": "mac-software", "trackId": 497799835, "bundleId": "com.apple.dt.Xcode", "version": "27.4",
       "minimumOsVersion": "27.1", "currentVersionReleaseDate": "2026-12-14T18:28:32Z", "fileSizeBytes": "3157439692",
       "releaseNotes": "  Bug fixes.\\n ", "trackViewUrl": "https://apps.apple.com/us/app/xcode/id497799835?mt=12"},
      {"kind": "mac-software", "trackId": 111, "bundleId": "com.example.future", "version": "3.0", "minimumOsVersion": "99.0"},
      {"kind": "software", "trackId": 222, "bundleId": "com.example.ipad", "version": "8.2", "minimumOsVersion": "17.0"}
    ]}
    """

    private func app(_ bundleID: String, _ version: String, id: Int?) -> AppStoreApp {
        AppStoreApp(url: URL(fileURLWithPath: "/Applications/\(bundleID).app"), bundleID: bundleID, name: bundleID,
                    version: version, storeID: id)
    }

    private static func respond(_ body: String, status: Int = 200) -> AppStoreUpdates.Fetch {
        { request in (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
    }

    @Test func readsTheLookup() throws {
        let listings = try AppStoreUpdates.parse(Data(Self.lookup.utf8))
        #expect(listings.map(\.storeID) == [497799835, 111, 222])
        let xcode = listings[0]
        #expect(xcode.version == "27.4")
        #expect(xcode.size == 3_157_439_692)
        #expect(xcode.notes == "Bug fixes.")
        #expect(xcode.date == Date(timeIntervalSince1970: 1_797_272_912))
        #expect(xcode.minimumSystemVersion == "27.1")
        #expect(xcode.storeURL == URL(string: "macappstore://apps.apple.com/app/id497799835"))
        // An iPad app's minimum is an iOS version, so it isn't compared with macOS.
        #expect(listings[2].minimumSystemVersion == nil)
    }

    @Test func findsAppsWithAReceipt() throws {
        let folder = try TestFolder()
        try folder.plist("Applications/Store.app/Contents/Info.plist", ["CFBundleIdentifier": "com.example.store", "CFBundleShortVersionString": "1.2"])
        try folder.file("Applications/Store.app/Contents/_MASReceipt/receipt")
        try folder.plist("Applications/Utilities/Tool.app/Contents/Info.plist", ["CFBundleIdentifier": "com.example.tool", "CFBundleVersion": "5"])
        try folder.file("Applications/Utilities/Tool.app/Contents/_MASReceipt/receipt")
        try folder.plist("Applications/Plain.app/Contents/Info.plist", ["CFBundleIdentifier": "com.example.plain", "CFBundleShortVersionString": "1"])

        let updates = AppStoreUpdates(applicationFolders: [folder.url.appending(path: "Applications")], storeID: { _ in 42 })
        let apps = updates.storeApps()
        #expect(apps.map(\.name) == ["Store", "Tool"])
        #expect(apps[0].version == "1.2")
        #expect(apps[1].version == "5")
        #expect(apps[0].storeID == 42)
    }

    @Test func comparesWithTheInstalledVersion() async {
        let updates = AppStoreUpdates(applicationFolders: [], country: "us", systemVersion: "27.2.1", fetch: { request in
            let query = request.url!.query ?? ""
            #expect(query.contains("country=us"))
            #expect(query.contains("entity=desktopSoftware"))
            return try await Self.respond(Self.lookup)(request)
        })
        let xcode = app("com.apple.dt.Xcode", "27.3", id: 497799835)
        let future = app("com.example.future", "2.0", id: 111)
        let ipad = app("com.example.ipad", "8.2", id: nil)
        let gone = app("com.example.gone", "1.0", id: 999)
        let statuses = await updates.check([xcode, future, ipad, gone])
        #expect(statuses[xcode.id]?.listing?.version == "27.4")
        #expect(statuses[xcode.id]?.isAvailable == true)
        if case .needsNewerMacOS(let listing)? = statuses[future.id] {
            #expect(listing.minimumSystemVersion == "99.0")
        } else {
            Issue.record("Expected needsNewerMacOS, got \(String(describing: statuses[future.id]))")
        }
        #expect(statuses[ipad.id] == .upToDate)
        #expect(statuses[gone.id] == .notListed)
    }

    @Test func asksTheUSStoreForAppsTheLocalStoreLacks() async {
        let asked = Asked()
        let updates = AppStoreUpdates(applicationFolders: [], country: "DE", systemVersion: "27.2.1", fetch: { request in
            let query = request.url!.query ?? ""
            await asked.add(query)
            return try await Self.respond(query.contains("country=de") ? #"{"results": []}"# : Self.lookup)(request)
        })
        let xcode = app("com.apple.dt.Xcode", "27.3", id: 497799835)
        #expect(await updates.check([xcode])[xcode.id]?.isAvailable == true)
        #expect(await asked.queries.count == 2)
    }

    @Test func saysWhyACheckFailed() async {
        let updates = AppStoreUpdates(applicationFolders: [], country: "us", fetch: Self.respond("", status: 503))
        let xcode = app("com.apple.dt.Xcode", "27.3", id: 497799835)
        #expect(await updates.check([xcode])[xcode.id] == .unavailable("The App Store answered with error 503."))
    }

    private actor Asked {
        var queries: [String] = []
        func add(_ query: String) { queries.append(query) }
    }
}
