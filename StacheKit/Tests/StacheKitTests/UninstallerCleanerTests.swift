import Foundation
import Testing
@testable import StacheKit

@Suite struct UninstallerCleanerTests {
    private struct Fake {
        var spotlight: Set<String>? = []
        var running: [String] = []
        var canReadContainers = true
        var blocked: Set<String> = []
    }

    private func cleaner(_ folder: TestFolder, _ fake: Fake = Fake(), part: UninstallerCleaner.Part = .both) -> UninstallerCleaner {
        UninstallerCleaner(
            part, home: folder.url, applicationFolders: [folder.url.appending(path: "Applications")],
            system: UninstallerCleaner.System(
                installedBundleIDs: { fake.spotlight },
                runningExecutables: { fake.running },
                lastUsed: { _ in nil },
                canReadContainers: { fake.canReadContainers },
                canModify: { !fake.blocked.contains($0.lastPathComponent) }))
    }

    private func scan(_ cleaner: UninstallerCleaner) async -> (items: [CleanableItem], notices: [String]) {
        var items: [CleanableItem] = []
        var notices: [String] = []
        for await event in cleaner.scan() {
            switch event {
            case .item(let item): items.append(item)
            case .notice(let notice): notices.append(notice)
            }
        }
        return (items, notices)
    }

    @discardableResult
    private func app(_ folder: TestFolder, _ name: String, id: String, in subfolder: String = "Applications") throws -> URL {
        try folder.plist("\(subfolder)/\(name).app/Contents/Info.plist",
                         ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"])
        try folder.file("\(subfolder)/\(name).app/Contents/MacOS/\(name)", bytes: 4096)
        return folder.url.appending(path: "\(subfolder)/\(name).app")
    }

    private func names(_ item: CleanableItem) -> Set<String> {
        guard case .files(let urls) = item.action else { return [] }
        return Set(urls.map { $0.path.replacingOccurrences(of: $0.deletingLastPathComponent().deletingLastPathComponent().path + "/", with: "") })
    }

    @Test func appsComeWithTheirFilesButNotAnotherAppsLongerID() async throws {
        let folder = try TestFolder()
        try app(folder, "Chrome", id: "com.example.Chrome")
        try app(folder, "Chrome Canary", id: "com.example.Chrome.canary", in: "Applications/Utilities")
        try folder.file("Library/Preferences/com.example.Chrome.plist")
        try folder.file("Library/Caches/com.example.Chrome/data")
        try folder.file("Library/Caches/com.example.Chrome.helper/data")
        try folder.file("Library/Application Support/Chrome/state")
        try folder.file("Library/Saved Application State/com.example.Chrome.savedState/windows.plist")
        try folder.file("Library/Preferences/ByHost/com.example.Chrome.0A1B2C3D-0000-1111-2222-333344445555.plist")
        try folder.file("Library/Containers/ABCDE12345.com.example.Chrome/x")
        try folder.file("Library/Preferences/com.example.Chrome.canary.plist")
        try folder.file("Library/Caches/com.example/data")

        let items = await scan(cleaner(folder)).items
        let chrome = try #require(items.first { $0.title == "Chrome" })
        #expect(names(chrome) == [
            "Applications/Chrome.app", "Preferences/com.example.Chrome.plist", "Caches/com.example.Chrome",
            "Caches/com.example.Chrome.helper", "Application Support/Chrome",
            "Saved Application State/com.example.Chrome.savedState",
            "ByHost/com.example.Chrome.0A1B2C3D-0000-1111-2222-333344445555.plist",
            "Containers/ABCDE12345.com.example.Chrome",
        ])
        guard case .files(let urls) = chrome.action else { return }
        #expect(urls.first?.lastPathComponent == "Chrome.app", "The app is removed first")

        let canary = try #require(items.first { $0.title == "Chrome Canary" })
        #expect(names(canary) == ["Utilities/Chrome Canary.app", "Preferences/com.example.Chrome.canary.plist"])
        #expect(!items.contains { $0.categoryID == UninstallerCleaner.Category.leftovers },
                "com.example is a prefix of an installed app, so it isn't a leftover")
    }

    @Test func appsThatCantBeRemovedAreExplained() async throws {
        let folder = try TestFolder()
        let open = try app(folder, "Open", id: "com.example.Open")
        try app(folder, "Locked", id: "com.example.Locked")
        try app(folder, "Stache", id: "com.joeyscarim.stache")

        let result = await scan(cleaner(folder, Fake(running: [open.path + "/Contents/MacOS/Open"], blocked: ["Locked.app"])))
        let reasons = Dictionary(uniqueKeysWithValues: result.items.map { ($0.title, $0.disabledReason) })
        #expect(reasons["Open"] == "Open. Quit it first.")
        #expect(reasons["Locked"] == "Needs App Management access to remove apps.")
        #expect(reasons["Stache"] == "This is Stache.")
        #expect(result.notices.contains { $0.contains("App Management") })
    }

    @Test func leftoversNeedSignsOfAnAppAndSkipInstalledAndApple() async throws {
        let folder = try TestFolder()
        try app(folder, "Kept", id: "com.example.Kept")
        // Deleted app: saved windows prove it was an app; its helper's caches join it.
        try folder.file("Library/Saved Application State/com.gone.Editor.savedState/windows.plist")
        try folder.file("Library/Preferences/com.gone.Editor.plist")
        try folder.file("Library/Caches/com.gone.Editor.ShipIt/update")
        // Deleted app known only by its window positions in preferences.
        try folder.plist("Library/Preferences/com.gone.Viewer.plist", ["NSWindow Frame Main": "0 0 100 100"])
        // A command-line tool's cache: no sign of an app.
        try folder.file("Library/Caches/org.example.cli-tool/cache")
        try folder.plist("Library/Preferences/org.example.cli-tool.plist", ["lastRun": 1])
        // Installed somewhere Spotlight found, Apple's own, and an installed app's files.
        try folder.file("Library/Saved Application State/com.elsewhere.App.savedState/w")
        try folder.file("Library/Saved Application State/com.apple.Notes.savedState/w")
        try folder.file("Library/Saved Application State/com.example.Kept.savedState/w")

        let items = await scan(cleaner(folder, Fake(spotlight: ["com.elsewhere.App"]))).items
            .filter { $0.categoryID == UninstallerCleaner.Category.leftovers }
        #expect(Set(items.map(\.title)) == ["Editor", "Viewer"])
        let editor = try #require(items.first { $0.title == "Editor" })
        #expect(names(editor) == [
            "Saved Application State/com.gone.Editor.savedState", "Preferences/com.gone.Editor.plist",
            "Caches/com.gone.Editor.ShipIt",
        ])
        #expect(editor.subtitle == "com.gone.Editor · Preferences · Caches · Saved Windows")
    }

    @Test func withoutSpotlightLeftoversArentGuessed() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Saved Application State/com.gone.Editor.savedState/w")
        let result = await scan(cleaner(folder, Fake(spotlight: nil)))
        #expect(result.items.isEmpty)
        #expect(result.notices.contains { $0.contains("Spotlight") })
    }

    @Test func containersNeedFullDiskAccess() async throws {
        let folder = try TestFolder()
        try app(folder, "Boxed", id: "com.example.Boxed")
        try folder.file("Library/Containers/com.example.Boxed/x")
        try folder.file("Library/Group Containers/group.com.example.Boxed/x")
        try folder.file("Library/Caches/com.example.Boxed/x")

        let result = await scan(cleaner(folder, Fake(canReadContainers: false)))
        let boxed = try #require(result.items.first)
        #expect(names(boxed) == ["Applications/Boxed.app", "Caches/com.example.Boxed"])
        #expect(result.notices.contains { $0.contains("Full Disk Access") })
    }

    @Test func appsArentCountedAsCleanable() {
        let categories = Dictionary(uniqueKeysWithValues: UninstallerCleaner().categories.map { ($0.id, $0) })
        #expect(categories[UninstallerCleaner.Category.apps]?.countsAsCleanable == false)
        #expect(categories[UninstallerCleaner.Category.leftovers]?.countsAsCleanable == true)
    }

    @Test func bundleIDsFromFileNames() {
        typealias U = UninstallerCleaner
        #expect(U.bundleID(fromName: "com.example.App.plist", naming: .bundleID) == "com.example.App")
        #expect(U.bundleID(fromName: "com.example.App.binarycookies", naming: .bundleID) == "com.example.App")
        #expect(U.bundleID(fromName: "group.com.example.App", naming: .container) == "com.example.App")
        #expect(U.bundleID(fromName: "ABCDE12345.com.example.App", naming: .container) == "com.example.App")
        // Two-part bundle IDs behind a team ID or "group." prefix.
        #expect(U.bundleID(fromName: "ABCDE12345.com.example", naming: .container) == "com.example")
        #expect(U.bundleID(fromName: "group.com.example", naming: .container) == "com.example")
        #expect(U.bundleID(fromName: "com.example.App", naming: .container) == "com.example.App")
        #expect(U.bundleID(fromName: "com.example.App.0A1B2C3D-0000-1111-2222-333344445555.plist", naming: .byHost) == "com.example.App")
        #expect(U.bundleID(fromName: "Google Chrome", naming: .bundleID) == nil)
        #expect(U.bundleID(fromName: "4582BF9E-9EC9-4395-83EA-52FA7207BBB2", naming: .container) == nil)
        #expect(U.owner(of: "com.example.App.helper", installed: ["com.example.App", "com.example"]) == "com.example.App")
        #expect(U.displayName("com.spotify.client") == "Spotify")
        #expect(U.displayName("com.example.cypress") == "Cypress")
    }

    @Test func spotlightOutputIsParsed() {
        let text = """
        /Applications/Example.app   kMDItemCFBundleIdentifier = com.example.App
        /Applications/Odd Name = Two.app   kMDItemCFBundleIdentifier = com.example.Two
        /Volumes/X/Broken.app   kMDItemCFBundleIdentifier = (null)
        """
        #expect(Spotlight.parseBundleIDs(text) == ["com.example.App", "com.example.Two"])
    }

    @Test func everyFileItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        try app(folder, "Example", id: "com.example.App")
        for path in ["Preferences/com.example.App.plist", "Caches/com.example.App/x", "Logs/Example/x",
                     "HTTPStorages/com.example.App/x", "WebKit/com.example.App/x", "Cookies/com.example.App.binarycookies",
                     "LaunchAgents/com.example.App.updater.plist", "Application Scripts/com.example.App/x",
                     "Group Containers/ABCDE12345.com.example.App/x",
                     "Saved Application State/com.gone.App.savedState/x", "Preferences/com.gone.App.plist"] {
            try folder.file("Library/\(path)", bytes: 100)
        }
        let cleaner = cleaner(folder)
        let guardrail = PathGuard(allowedRoots: cleaner.allowedRoots)
        let items = await scan(cleaner).items
        #expect(items.count == 2)
        for item in items {
            guard case .files(let urls) = item.action else { Issue.record("Expected files"); continue }
            for url in urls { #expect(guardrail.isAllowed(url), "\(url.path)") }
        }
        let app = try #require(items.first { $0.categoryID == UninstallerCleaner.Category.apps })
        guard case .files(let urls) = app.action else { return }
        #expect(urls.count == 10)
    }

    @Test func eachPartListsOnlyItsOwnCategory() async throws {
        let folder = try TestFolder()
        try app(folder, "Notes", id: "com.example.Notes")
        // A deleted app: saved windows prove it was an app.
        try folder.file("Library/Saved Application State/com.gone.Editor.savedState/windows.plist")

        let apps = cleaner(folder, part: .apps)
        let appItems = await scan(apps).items
        #expect(apps.id == "apps")
        #expect(apps.categories.map(\.id) == [UninstallerCleaner.Category.apps])
        #expect(appItems.map(\.title) == ["Notes"])

        let leftovers = cleaner(folder, part: .leftovers)
        let leftoverItems = await scan(leftovers).items
        #expect(leftovers.id == "app-leftovers")
        #expect(leftovers.categories.map(\.id) == [UninstallerCleaner.Category.leftovers])
        #expect(leftoverItems.map(\.title) == ["Editor"])
        #expect(leftoverItems.allSatisfy { $0.categoryID == UninstallerCleaner.Category.leftovers })
        #expect(!leftovers.allowedRoots.contains(folder.url.appending(path: "Applications")),
                "App Leftovers never removes apps")
    }
}
