import Foundation
import Testing
@testable import StacheKit

@Suite struct MaintenanceCleanerTests {
    private func cleaner(_ folder: TestFolder, claimed: [String] = [], apps: [String: String]? = [:],
                         running: Set<String> = [], leftovers: [String] = [], snapshots: [Date] = []) -> MaintenanceCleaner {
        let home = folder.url
        let claimedURLs = claimed.map { home.appending(path: $0) }
        let leftoverURLs = leftovers.map { home.appending(path: $0) }
        let appURLs = apps.map { $0.mapValues { URL(fileURLWithPath: $0) } }
        return MaintenanceCleaner(home: home, claimed: { claimedURLs }, system: .init(
            installedApps: { appURLs }, runningApps: { running }, uninstallerLeftovers: { leftoverURLs },
            localSnapshots: { snapshots }),
            systemCrashReports: home.appending(path: "system/DiagnosticReports"),
            systemLogs: home.appending(path: "system/log"))
    }

    private func scan(_ cleaner: MaintenanceCleaner) async -> (items: [CleanableItem], notices: [String]) {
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

    private func titles(_ items: [CleanableItem], in category: String) -> [String] {
        items.filter { $0.categoryID == category }.map(\.title).sorted()
    }

    @Test func whatOtherPagesListIsLeftOut() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Caches/Homebrew/downloads/a")              // Homebrew's
        try folder.file("Library/Caches/pypoetry/cache/a")                  // Package Caches'
        try folder.file("Library/Caches/pypoetry/other/a")
        try folder.file("Library/Caches/Google/AndroidStudio2026.2/a")      // Android Studio's
        try folder.file("Library/Caches/Google/Chrome for Testing/a")
        try folder.file("Library/Caches/com.gone.App/a")                    // an Uninstaller leftover
        try folder.file("Library/Caches/dotslash/a")
        try folder.file("Library/Logs/CoreSimulator/a.log")                 // Xcode's
        try folder.file("Library/Logs/Zed/a.log")

        let items = await scan(cleaner(folder,
            claimed: ["Library/Caches/Homebrew", "Library/Caches/pypoetry/cache",
                      "Library/Caches/Google/AndroidStudio2026.2", "Library/Logs/CoreSimulator"],
            leftovers: ["Library/Caches/com.gone.App", "Library/Preferences/com.gone.App.plist"])).items

        // Folders holding another page's files are opened up, and the rest of them listed.
        #expect(titles(items, in: "app-caches") == ["Chrome for Testing", "dotslash", "other"])
        #expect(titles(items, in: "logs") == ["Zed"])
    }

    @Test func cachesAreSortedIntoAppsBrowsersAndSystem() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Caches/com.example.Editor/a")
        try folder.file("Library/Caches/com.example.Editor.ShipIt/update.zip")
        try folder.file("Library/Caches/notion-updater/pending/a")
        try folder.file("Library/Caches/com.example.Player/a")
        try folder.file("Library/Caches/Google/Chrome/Default/a")
        try folder.file("Library/Caches/com.google.Chrome/a")
        try folder.file("Library/Caches/Firefox/Profiles/a")
        try folder.file("Library/Caches/com.apple.helpd/a")
        try folder.file("Library/Caches/GeoServices/a")
        try folder.file("Library/Caches/CloudKit/a")                         // left alone
        try folder.folder("Library/Caches/com.example.Empty")                // nothing in it

        let items = await scan(cleaner(folder,
            apps: ["com.example.Editor": "/Applications/Editor.app", "com.example.Player": "/Applications/Player.app"],
            running: ["com.example.Player", "org.mozilla.firefox"])).items
        #expect(titles(items, in: "app-caches") == ["Editor", "Editor", "Notion", "Player"])
        #expect(titles(items, in: "browser-caches") == ["Chrome", "Firefox"])
        #expect(titles(items, in: "system-caches") == ["GeoServices", "com.apple.helpd"])

        let shipIt = try #require(items.first { $0.id.hasSuffix("com.example.Editor.ShipIt") })
        #expect(shipIt.badges.map(\.text) == ["Update download"])
        #expect(shipIt.safety == .redownloads)

        // Open apps and browsers can't be cleaned until they're quit.
        #expect(items.first { $0.title == "Player" }?.disabledReason == "Open. Quit it first.")
        #expect(items.first { $0.title == "Firefox" }?.disabledReason == "Open. Quit it first.")
        #expect(items.first { $0.title == "Editor" && $0.badges.isEmpty }?.isSelectable == true)

        // A browser's cache folders are removed together.
        let chrome = try #require(items.first { $0.title == "Chrome" })
        guard case .files(let urls) = chrome.action else { Issue.record("Expected files"); return }
        #expect(urls.map(\.lastPathComponent).sorted() == ["Chrome", "com.google.Chrome"])
    }

    @Test func logsAndCrashReportsAreListedSeparately() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Logs/DiagnosticReports/App-2026-12-01.ips")
        try folder.file("Library/Logs/DiagnosticReports/App-2026-12-02.ips")
        try folder.file("Library/Logs/DiagnosticReports/Retired/old.ips")
        try folder.file("Library/Logs/zoom.us/zoom.log")
        try folder.file("Library/Logs/Installer.log")
        try folder.file("Library/Logs/com.apple.wifi.syncable-networks.plist")

        let items = await scan(cleaner(folder)).items
        #expect(titles(items, in: "logs") == ["Installer", "zoom.us"])

        let reports = try #require(items.first { $0.categoryID == "crash-reports" })
        #expect(reports.subtitle == "2 reports")
        // What's inside goes, not the folder macOS writes to.
        guard case .files(let urls) = reports.action else { Issue.record("Expected files"); return }
        #expect(urls.map(\.lastPathComponent).sorted() == ["App-2026-12-01.ips", "App-2026-12-02.ips", "Retired"])
    }

    @Test func tasksAreAlwaysListedAndFreeNoSpace() async throws {
        let folder = try TestFolder()
        let items = await scan(cleaner(folder)).items
        let tasks = items.filter { $0.categoryID == "tasks" }

        #expect(tasks.count == 6)
        #expect(tasks.allSatisfy { $0.isTask && $0.usage == .zero && $0.action.isCommand })
        #expect(!MaintenanceCleaner().categories.first { $0.id == "tasks" }!.countsAsCleanable)

        // Tasks that need root go through macOS's password prompt.
        let dns = try #require(tasks.first { $0.id == "task:dns" })
        guard case .command(let executable, let arguments) = dns.action else { Issue.record("Expected a command"); return }
        #expect(executable == "/usr/bin/osascript")
        #expect(arguments.last?.hasSuffix("with administrator privileges") == true)
    }

    @Test func withoutSpotlightCachesAreNamedByFolder() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Caches/com.example.Editor/a")
        let (items, notices) = await scan(cleaner(folder, apps: nil))
        #expect(titles(items, in: "app-caches") == ["com.example.Editor"])
        #expect(notices == ["Spotlight isn't available, so app caches are listed by folder name."])
    }

    @Test func runningAppsAreFoundFromTheirExecutables() {
        let paths = RunningProcesses.appPaths(in: [
            "/Applications/Slack.app/Contents/MacOS/Slack",
            "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app/Contents/MacOS/Slack Helper",
            "/usr/sbin/cfprefsd",
        ])
        #expect(paths == ["/Applications/Slack.app", "/Applications/Slack.app/Contents/Frameworks/Slack Helper.app"])
    }

    @Test func spotlightPrefersAppsInTheApplicationsFolder() {
        let apps = Spotlight.parseApps("""
            /Users/me/Downloads/Old/Editor.app   kMDItemCFBundleIdentifier = com.example.Editor
            /Applications/Editor.app   kMDItemCFBundleIdentifier = com.example.Editor
            /Applications/Broken.app   kMDItemCFBundleIdentifier = (null)
            """)
        #expect(apps == ["com.example.Editor": URL(fileURLWithPath: "/Applications/Editor.app")])
    }

    @Test func systemCrashReportsAndOldSystemLogs() async throws {
        let folder = try TestFolder()
        try folder.file("system/DiagnosticReports/JetsamEvent-2026-12-11.ips")
        try folder.file("system/DiagnosticReports/Retired/old.diag")
        try folder.file("system/log/system.log")
        try folder.file("system/log/system.log.0.gz")
        try folder.file("system/log/wifi.log.3.bz2")
        try folder.file("system/log/install.log")

        let items = await scan(cleaner(folder)).items
        // The test folder is writable, so the reports are removed directly; the folders stay.
        let reports = try #require(items.first { $0.title == "System crash and hang reports" })
        guard case .files(let urls) = reports.action else { Issue.record("Expected files"); return }
        #expect(Set(urls.map(\.lastPathComponent)) == ["JetsamEvent-2026-12-11.ips", "old.diag"])
        #expect(reports.subtitle?.hasPrefix("2 reports") == true)

        // Rotated logs only, removed as root.
        let logs = try #require(items.first { $0.title == "Old system logs" })
        #expect(logs.categoryID == MaintenanceCleaner.Category.logs)
        #expect(logs.badges.map(\.text) == ["Asks for password"])
        guard case .command(let executable, let arguments) = logs.action else { Issue.record("Expected a command"); return }
        #expect(executable == "/usr/bin/osascript")
        let script = arguments.joined(separator: " ")
        #expect(script.contains("system.log.0.gz'") && script.contains("wifi.log.3.bz2'"))
        #expect(!script.contains("install.log") && !script.contains("system.log'"))
    }

    @Test func administratorRemovalStaysInsideItsFolderAndSkipsOddNames() throws {
        let folder = try TestFolder()
        let inside = folder.url.appending(path: "log")
        let files = [inside.appending(path: "a.log.0.gz"), inside.appending(path: "it's.log.1.gz"),
                     folder.url.appending(path: "elsewhere.log.0.gz")]
        let action = try #require(MaintenanceCleaner.administratorRemove(files, inside: inside, prompt: "p"))
        guard case .command(_, let arguments) = action else { Issue.record("Expected a command"); return }
        #expect(arguments[1].contains("/bin/rm -rf -- '\(inside.path)/a.log.0.gz'"))
        #expect(!arguments[1].contains("it's") && !arguments[1].contains("elsewhere"))
        #expect(MaintenanceCleaner.administratorRemove([files[2]], inside: inside, prompt: "p") == nil)
    }

    @Test func trashIsEmptiedByFinder() async throws {
        let folder = try TestFolder()
        try folder.file(".Trash/old.zip", bytes: 5000)
        try folder.file(".Trash/.DS_Store")

        let items = await scan(cleaner(folder)).items
        let trash = try #require(items.first { $0.title == "Trash" })
        #expect(trash.categoryID == MaintenanceCleaner.Category.heldSpace)
        #expect(trash.subtitle == "1 item")
        #expect(trash.usage.allocated >= 5000)
        guard case .command(let executable, let arguments) = trash.action else { Issue.record("Expected a command"); return }
        #expect(executable == "/usr/bin/osascript" && arguments.last == "tell application \"Finder\" to empty trash")
    }

    @Test func emptyTrashIsLeftOut() async throws {
        let folder = try TestFolder()
        try folder.file(".Trash/.DS_Store")
        #expect(await scan(cleaner(folder)).items.allSatisfy { $0.title != "Trash" })
    }

    @Test func localSnapshotsAreOneItem() async throws {
        let folder = try TestFolder()
        let dates = MaintenanceCleaner.snapshotDates("""
            Snapshots for disk /:
            com.apple.TimeMachine.2026-12-15-093012.local
            com.apple.TimeMachine.2026-12-15-103045.local
            """)
        #expect(dates.count == 2)
        #expect(Calendar.current.component(.hour, from: dates[1]) == 10)

        let items = await scan(cleaner(folder, snapshots: dates)).items
        let snapshots = try #require(items.first { $0.id == "time-machine-snapshots" })
        #expect(snapshots.subtitle?.hasPrefix("2 snapshots") == true)
        #expect(snapshots.badges.map(\.text).contains("Asks for password"))
        guard case .command(_, let arguments) = snapshots.action else { Issue.record("Expected a command"); return }
        #expect(arguments[1].contains("/usr/bin/tmutil deletelocalsnapshots /"))
        #expect(await scan(cleaner(folder)).items.allSatisfy { $0.id != "time-machine-snapshots" })
    }

}
