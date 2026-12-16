import Foundation
import Testing
@testable import StacheKit

private struct FakeSimulators: SimulatorProviding {
    var deviceList: [SimulatorDevice] = []
    var runtimeList: [SimulatorRuntime] = []
    func devices() async throws -> [SimulatorDevice] { deviceList }
    func runtimes() async throws -> [SimulatorRuntime] { runtimeList }
}

private struct BrokenSimulators: SimulatorProviding {
    func devices() async throws -> [SimulatorDevice] { throw SimctlError.missingTools }
    func runtimes() async throws -> [SimulatorRuntime] { throw SimctlError.missingTools }
}

@Suite struct XcodeCleanerTests {
    private func cleaner(_ folder: TestFolder, simulators: SimulatorProviding = FakeSimulators()) -> XcodeCleaner {
        XcodeCleaner(home: folder.url, derivedData: nil, archives: nil, simulators: simulators)
    }

    private func scan(_ cleaner: XcodeCleaner) async -> (items: [CleanableItem], notices: [String]) {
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

    @Test func derivedDataNamesProjectsAndFlagsDeletedOnes() async throws {
        let folder = try TestFolder()
        let derived = "Library/Developer/Xcode/DerivedData"
        let project = try folder.folder("Code/Unibrow/unibrow.xcodeproj")
        try folder.plist("\(derived)/unibrow-abc/info.plist", ["WorkspacePath": project.path])
        try folder.file("\(derived)/unibrow-abc/Build/out", bytes: 5000)
        try folder.plist("\(derived)/Gone-xyz/info.plist", ["WorkspacePath": folder.url.appending(path: "Gone.xcworkspace").path])
        try folder.file("\(derived)/Gone-xyz/Index/data", bytes: 5000)
        try folder.file("\(derived)/ModuleCache.noindex/m", bytes: 5000)

        let items = await scan(cleaner(folder)).items
            .filter { $0.categoryID == XcodeCleaner.Category.derivedData }
            .sorted { $0.title < $1.title }

        #expect(items.map(\.title) == ["Gone", "Module Cache", "unibrow"])
        #expect(items[0].badges.map(\.text) == ["Project deleted"])
        #expect(items[2].badges.isEmpty)
        #expect(items[2].subtitle == "~/Code/Unibrow/unibrow.xcodeproj")
        #expect(items.allSatisfy { $0.usage.allocated > 0 && $0.safety == .rebuilds })
    }

    @Test func archivesReadTheirInfoPlist() async throws {
        let folder = try TestFolder()
        let archive = "Library/Developer/Xcode/Archives/2026-01-02/Unibrow 1-2-26.xcarchive"
        try folder.plist("\(archive)/Info.plist", [
            "Name": "Unibrow",
            "ApplicationProperties": ["CFBundleShortVersionString": "1.2", "CFBundleVersion": "34",
                                      "CFBundleIdentifier": "com.example.unibrow"],
        ])
        try folder.file("\(archive)/Products/app", bytes: 5000)

        let items = await scan(cleaner(folder)).items.filter { $0.categoryID == XcodeCleaner.Category.archives }
        #expect(items.count == 1)
        #expect(items.first?.title == "Unibrow 1.2 (34)")
        #expect(items.first?.subtitle == "com.example.unibrow")
        #expect(items.first?.safety == .permanent)
    }

    @Test func archivesTakeTheirEmptyDateFolderAndShowUploads() async throws {
        let folder = try TestFolder()
        let root = "Library/Developer/Xcode/Archives"
        try folder.plist("\(root)/2026-01-02/A.xcarchive/Info.plist", [
            "Name": "A", "Distributions": [["uploadEvent": ["state": "success"]]],
        ])
        try folder.file("\(root)/2026-01-02/A.xcarchive/Products/app", bytes: 5000)
        try folder.plist("\(root)/2026-01-03/B.xcarchive/Info.plist", ["Name": "B", "Distributions": [["uploadEvent": ["state": "failure"]]]])
        try folder.file("\(root)/2026-01-03/B.xcarchive/Products/app", bytes: 5000)
        try folder.plist("\(root)/2026-01-03/C.xcarchive/Info.plist", ["Name": "C"])
        try folder.file("\(root)/2026-01-03/C.xcarchive/Products/app", bytes: 5000)
        try folder.folder("\(root)/2025-06-01")
        try folder.file("\(root)/2025-06-02/.DS_Store")

        let items = await scan(cleaner(folder)).items.filter { $0.categoryID == XcodeCleaner.Category.archives }
        func item(_ title: String) -> CleanableItem? { items.first { $0.title == title } }
        func removes(_ title: String) -> [String] {
            guard case .files(let urls) = item(title)?.action else { return [] }
            return urls.map(\.lastPathComponent)
        }
        // Alone in its date folder, so the folder goes too. Two in a folder: just the archive.
        #expect(removes("A") == ["2026-01-02"])
        #expect(removes("B") == ["B.xcarchive"])
        #expect(Set(removes("Empty archive folders")) == ["2025-06-01", "2025-06-02"])
        #expect(item("A")?.badges.map(\.text) == ["Uploaded"])
        #expect(item("B")?.badges.map(\.text) == ["Upload failed"])
        #expect(item("C")?.badges.map(\.text) == ["Not uploaded"])
    }

    @Test func deviceSupportMarksTheNewestVersion() async throws {
        let folder = try TestFolder()
        let parent = "Library/Developer/Xcode/iOS DeviceSupport"
        try folder.file("\(parent)/iPhone15,2 17.0 (21A329)/Symbols/a", bytes: 5000)
        try folder.file("\(parent)/iPhone15,2 17.10 (21C1)/Symbols/a", bytes: 5000)
        try folder.file("\(parent)/16.4.1 (20E252) arm64e/Symbols/a", bytes: 5000)

        let items = await scan(cleaner(folder)).items.filter { $0.categoryID == XcodeCleaner.Category.deviceSupport }
        #expect(items.count == 3)
        let newest = items.filter { $0.badges.contains { $0.text == "Newest" } }
        #expect(newest.map(\.title) == ["iOS 17.10 (21C1)"])
        #expect(Set(items.filter(\.isOlderVersion).map(\.title)) == ["iOS 17.0 (21A329)", "iOS 16.4.1 (20E252)"])
        #expect(items.first { $0.title == "iOS 17.0 (21A329)" }?.subtitle == "iPhone15,2")
    }

    @Test func emptyFoldersAreLeftOut() async throws {
        let folder = try TestFolder()
        try folder.folder("Library/Developer/Xcode/DerivedData/Empty-abc")
        try folder.folder("Library/Caches/org.swift.swiftpm")
        let items = await scan(cleaner(folder)).items
        #expect(items.isEmpty)
    }

    @Test func simulatorsAndRuntimes() async throws {
        let folder = try TestFolder()
        let deviceFolder = try folder.folder("Library/Developer/CoreSimulator/Devices/AAA")
        try folder.file("Library/Developer/CoreSimulator/Devices/AAA/data/x", bytes: 5000)
        let runtimeID = "com.apple.CoreSimulator.SimRuntime.iOS-27-0"
        let simulators = FakeSimulators(
            deviceList: [
                SimulatorDevice(udid: "AAA", name: "iPhone 18", state: "Shutdown", isAvailable: false,
                                folder: deviceFolder, runtimeID: runtimeID),
                SimulatorDevice(udid: "BBB", name: "iPad Pro", state: "Booted", isAvailable: true,
                                lastUsed: Date(), folder: deviceFolder, runtimeID: runtimeID),
            ],
            runtimeList: [
                SimulatorRuntime(identifier: "R1", version: "27.0", build: "24A434",
                                 platformID: "com.apple.platform.iphonesimulator", runtimeID: runtimeID,
                                 sizeBytes: 8_000_000_000, isDeletable: true, state: "Ready", lastUsed: nil),
            ])

        let items = await scan(cleaner(folder, simulators: simulators)).items
        let iphone = try #require(items.first { $0.id == "simulator:AAA" })
        #expect(iphone.subtitle == "iOS 27.0")
        #expect(iphone.badges.map(\.text) == ["Unavailable", "Never used"])
        #expect(iphone.action == .command(executable: Simctl.xcrun, arguments: ["simctl", "delete", "AAA"]))

        let ipad = try #require(items.first { $0.id == "simulator:BBB" })
        #expect(!ipad.isSelectable)
        #expect(ipad.symbol == "ipad")

        let runtime = try #require(items.first { $0.categoryID == XcodeCleaner.Category.runtimes })
        #expect(runtime.title == "iOS 27.0")
        #expect(runtime.usage.allocated == 8_000_000_000)
        #expect(runtime.badges.first?.text == "2 simulators")
    }

    @Test func missingSimctlBecomesANotice() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Caches/com.apple.dt.Xcode/x", bytes: 5000)
        let result = await scan(cleaner(folder, simulators: BrokenSimulators()))
        #expect(result.items.count == 1)
        #expect(result.notices.count == 1)
    }

    @Test func everyFileItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Developer/Xcode/DerivedData/A-b/x", bytes: 100)
        try folder.file("Library/Developer/Xcode/Archives/d/A.xcarchive/x", bytes: 100)
        try folder.file("Library/Developer/Xcode/iOS DeviceSupport/17.0 (21A329)/x", bytes: 100)
        try folder.file("Library/Developer/Xcode/UserData/Previews/x", bytes: 100)
        try folder.file("Library/Developer/CoreSimulator/Caches/x", bytes: 100)
        try folder.file("Library/Caches/org.swift.swiftpm/x", bytes: 100)
        try folder.file("Library/Logs/CoreSimulator/AAA/x", bytes: 100)

        let xcode = cleaner(folder)
        let guardrail = PathGuard(allowedRoots: xcode.allowedRoots)
        let items = await scan(xcode).items
        #expect(items.count == 7)
        for item in items {
            guard case .files(let urls) = item.action else { continue }
            for url in urls { #expect(guardrail.isAllowed(url), "\(url.path)") }
        }
    }
}

@Suite struct ParsingTests {
    @Test(arguments: [
        ("iPhone15,2 17.0 (21A329)", "iPhone15,2", "17.0", "21A329"),
        ("16.4.1 (20E252) arm64e", nil, "16.4.1", "20E252"),
        ("Watch6,1 10.0 (21R356)", "Watch6,1", "10.0", "21R356"),
        ("15.2", nil, "15.2", nil),
    ] as [(String, String?, String, String?)])
    func deviceSupportNames(name: String, model: String?, version: String, build: String?) throws {
        let parsed = try #require(DeviceSupportName(name))
        #expect(parsed.model == model)
        #expect(parsed.version == version)
        #expect(parsed.build == build)
    }

    @Test func runtimeAndPlatformNames() {
        #expect(Simctl.runtimeName("com.apple.CoreSimulator.SimRuntime.iOS-27-0") == "iOS 27.0")
        #expect(Simctl.runtimeName("com.apple.CoreSimulator.SimRuntime.watchOS-11-2") == "watchOS 11.2")
        #expect(Simctl.platformName("com.apple.platform.iphonesimulator") == "iOS")
        #expect(Simctl.platformName("com.apple.platform.xrsimulator") == "visionOS")
    }

    @Test func parsesSimctlDevices() throws {
        let json = """
        {"devices": {"com.apple.CoreSimulator.SimRuntime.iOS-27-0": [
          {"dataPath": "/Users/me/Library/Developer/CoreSimulator/Devices/AAA/data", "udid": "AAA",
           "lastUsedAt": "2026-12-14T01:51:21Z", "isAvailable": true, "state": "Shutdown", "name": "iPhone 18 Pro"}
        ]}}
        """
        let devices = try Simctl.parseDevices(Data(json.utf8))
        #expect(devices.count == 1)
        #expect(devices[0].folder?.path == "/Users/me/Library/Developer/CoreSimulator/Devices/AAA")
        #expect(devices[0].lastUsed != nil)
        #expect(devices[0].runtimeID == "com.apple.CoreSimulator.SimRuntime.iOS-27-0")
    }

    @Test func parsesSimctlRuntimes() throws {
        let json = """
        {"459C": {"build": "24A434", "deletable": true, "identifier": "459C", "lastUsedAt": "2026-12-13T21:07:41Z",
          "platformIdentifier": "com.apple.platform.iphonesimulator",
          "runtimeIdentifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0",
          "sizeBytes": 8067000161, "state": "Ready", "version": "27.0"}}
        """
        let runtimes = try Simctl.parseRuntimes(Data(json.utf8))
        #expect(runtimes.first?.sizeBytes == 8_067_000_161)
        #expect(runtimes.first?.lastUsed != nil)
    }
}
