import Foundation
import Testing
@testable import StacheKit

@Suite struct ProjectsCleanerTests {
    private func scan(_ folder: TestFolder, roots: [String] = ["code"]) async -> [CleanableItem] {
        let urls = roots.map { folder.url.appending(path: $0) }
        let cleaner = ProjectsCleaner(home: folder.url, roots: { urls })
        var items: [CleanableItem] = []
        for await event in cleaner.scan() {
            if case .item(let item) = event { items.append(item) }
        }
        return items.sorted { $0.id < $1.id }
    }

    @Test func findsArtifactsOnlyNextToTheirMarkers() async throws {
        let folder = try TestFolder()
        try folder.file("code/shop/package.json", bytes: 10)
        try folder.file("code/shop/node_modules/react/index.js", bytes: 5000)
        try folder.file("code/shop/.next/cache/x", bytes: 5000)
        try folder.file("code/crate/Cargo.toml", bytes: 10)
        try folder.file("code/crate/target/debug/bin", bytes: 5000)
        try folder.file("code/kit/Package.swift", bytes: 10)
        try folder.file("code/kit/.build/debug/x", bytes: 5000)
        // No markers: a folder that's just called "target" or "build" is left alone.
        try folder.file("code/notes/target/plan.md", bytes: 5000)
        try folder.file("code/notes/build/output.txt", bytes: 5000)
        try folder.file("code/loose/node_modules/x.js", bytes: 5000)
        try folder.file("code/droid/app/build.gradle.kts", bytes: 10)
        try folder.file("code/droid/app/.cxx/Debug/x.o", bytes: 5000)
        try folder.file("code/droid/settings.gradle.kts", bytes: 10)
        try folder.file("code/droid/.kotlin/sessions/x", bytes: 5000)
        try folder.file("code/notes/.cxx/x.o", bytes: 5000)

        let items = await scan(folder)
        #expect(Set(items.map { URL(fileURLWithPath: $0.id).lastPathComponent }) == ["node_modules", ".next", "target", ".build", ".cxx", ".kotlin"])
        #expect(items.filter { $0.id.hasSuffix(".cxx") }.count == 1, "Only next to a Gradle file")
        let modules = try #require(items.first { $0.id.hasSuffix("/node_modules") })
        #expect(modules.title == "shop")
        #expect(modules.categoryID == ProjectsCleaner.Category.javascript)
        #expect(modules.subtitle == "node_modules · ~/code/shop")
    }

    @Test func doesNotLookInsideWhatItFound() async throws {
        let folder = try TestFolder()
        try folder.file("code/app/package.json", bytes: 10)
        try folder.file("code/app/node_modules/dep/package.json", bytes: 10)
        try folder.file("code/app/node_modules/dep/node_modules/inner/x.js", bytes: 5000)
        let items = await scan(folder)
        #expect(items.count == 1, "Nested node_modules belong to the outer one")
    }

    @Test func skipsHiddenFoldersBundlesAndGit() async throws {
        let folder = try TestFolder()
        try folder.file("code/.hidden/app/package.json", bytes: 10)
        try folder.file("code/.hidden/app/node_modules/x.js", bytes: 5000)
        try folder.file("code/Thing.app/Contents/package.json", bytes: 10)
        try folder.file("code/Thing.app/Contents/node_modules/x.js", bytes: 5000)
        try folder.file("code/repo/.git/package.json", bytes: 10)
        try folder.file("code/repo/.git/node_modules/x.js", bytes: 5000)
        #expect(await scan(folder).isEmpty)
    }

    @Test func virtualEnvironmentsNeedPyvenvCfg() async throws {
        let folder = try TestFolder()
        try folder.file("code/py/.venv/pyvenv.cfg", bytes: 10)
        try folder.file("code/py/.venv/lib/x", bytes: 5000)
        try folder.file("code/other/venv/notes.txt", bytes: 5000)
        let items = await scan(folder)
        #expect(items.map { URL(fileURLWithPath: $0.id).lastPathComponent } == [".venv"])
    }

    @Test func xcodeBuildFoldersNeedAProject() async throws {
        let folder = try TestFolder()
        try folder.folder("code/App/App.xcodeproj")
        try folder.file("code/App/build/DerivedData/x", bytes: 5000)
        let item = try #require(await scan(folder).first)
        #expect(item.categoryID == ProjectsCleaner.Category.apple)
        #expect(item.id.hasSuffix("/App/build"))
    }

    @Test func xcodeBuildFoldersWithSeveralBuildsListEachOne() async throws {
        let folder = try TestFolder()
        try folder.folder("code/Shop/App.xcodeproj")
        try folder.file("code/Shop/build/sim/SourcePackages/x", bytes: 5000)
        try folder.file("code/Shop/build/sim/Logs/Build/a.xcactivitylog", bytes: 10)
        try folder.file("code/Shop/build/unit/Build/x", bytes: 5000)
        try folder.file("code/Shop/build/build.log", bytes: 10)
        let old = Calendar.current.date(byAdding: .month, value: -2, to: .now)!
        for path in ["code/Shop/build/unit", "code/Shop/build/unit/Build"] {
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.url.appending(path: path).path)
        }

        let items = await scan(folder)
        #expect(items.map(\.title) == ["build.log", "sim", "unit"])
        #expect(Set(items.map(\.group?.title)) == ["Shop"])
        #expect(items.map(\.subtitle) == ["build", "build/sim", "build/unit"])
        let unit = try #require(items.first { $0.title == "unit" })
        #expect(unit.lastUsed.map { abs($0.timeIntervalSince(old)) < 2 } == true)
        #expect(unit.badges.isEmpty, "Not built lately, even though the project was")
        #expect(items.first { $0.title == "sim" }?.badges.map(\.text) == ["Recently used"])
        #expect(unit.action == .files([folder.url.appending(path: "code/Shop/build/unit")]))

        try folder.file("code/Shop/build/SourcePackages/workspace-state.json", bytes: 10)
        try folder.file("code/Shop/build/e2e/testBuy.xcresult/Info.plist", bytes: 10)
        let more = await scan(folder)
        let packages = try #require(more.first { $0.title == "SourcePackages" })
        #expect(packages.subtitle == "Swift packages · build/SourcePackages")
        #expect(packages.safety == .redownloads)
        #expect(more.first { $0.title == "e2e" }?.subtitle == "Test results · build/e2e")
    }

    @Test func xcodeProjectsShowTheirAppIcon() async throws {
        let folder = try TestFolder()
        func iconSet(_ path: String, _ json: String, files: [String]) throws {
            try Data(json.utf8).write(to: folder.file("code/\(path)/Contents.json"))
            for file in files { try folder.file("code/\(path)/\(file)", bytes: 10) }
        }
        // An iOS app: one 1024 image, plus a dark one to skip, and an alternate icon set to skip.
        try folder.folder("code/Phone/Phone.xcodeproj")
        try folder.file("code/Phone/build/sim/x", bytes: 5000)
        try folder.file("code/Phone/build/device/x", bytes: 5000)
        try iconSet("Phone/Phone/Assets.xcassets/AppIcon.appiconset", #"""
            {"images":[{"filename":"light.png","idiom":"universal","size":"1024x1024"},
                       {"filename":"dark.png","idiom":"universal","size":"1024x1024","appearances":[{"appearance":"luminosity","value":"dark"}]}]}
            """#, files: ["light.png", "dark.png"])
        try iconSet("Phone/Phone/Assets.xcassets/AppIcon-Ocean.appiconset", #"{"images":[{"filename":"ocean.png","idiom":"universal","size":"1024x1024"}]}"#,
                    files: ["ocean.png"])
        // A Mac app: the smallest image that's still sharp at 128 pixels.
        try folder.folder("code/Desk/Desk.xcodeproj")
        try folder.file("code/Desk/build/x", bytes: 5000)
        try iconSet("Desk/Desk/Assets.xcassets/AppIcon.appiconset", #"""
            {"images":[{"filename":"16.png","idiom":"mac","size":"16x16","scale":"1x"},
                       {"filename":"64@2x.png","idiom":"mac","size":"64x64","scale":"2x"},
                       {"filename":"512@2x.png","idiom":"mac","size":"512x512","scale":"2x"}]}
            """#, files: ["16.png", "64@2x.png", "512@2x.png"])

        let items = await scan(folder)
        let phone = try #require(items.first { $0.title == "sim" }?.group?.icon)
        #expect(phone.url.lastPathComponent == "light.png")
        #expect(phone.isSquare)
        let desk = try #require(items.first { $0.title == "Desk" }?.icon)
        #expect(desk.url.lastPathComponent == "64@2x.png")
        #expect(!desk.isSquare)
    }

    @Test func flagsProjectsUntouchedForMonths() async throws {
        let folder = try TestFolder()
        let manifest = try folder.file("code/old/package.json", bytes: 10)
        try folder.file("code/old/node_modules/x.js", bytes: 5000)
        let longAgo = Calendar.current.date(byAdding: .month, value: -14, to: .now)!
        for path in [manifest.path, folder.url.appending(path: "code/old/node_modules").path] {
            try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: path)
        }

        let item = try #require(await scan(folder).first)
        #expect(item.badges.map(\.text) == ["Untouched 1y+"])
        #expect(item.lastUsed.map { abs($0.timeIntervalSince(longAgo)) < 2 } == true)
    }

    @Test func warnsWhenABuildFolderIsBeingWritten() async throws {
        let folder = try TestFolder()
        let manifest = try folder.file("code/site/package.json", bytes: 10)
        try folder.file("code/site/.next/trace", bytes: 5000)
        let longAgo = Calendar.current.date(byAdding: .month, value: -6, to: .now)!
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: manifest.path)

        // The project looks old, but .next was just written, like a running `next dev`.
        let item = try #require(await scan(folder).first)
        #expect(item.badges.map(\.text).contains("Recently used"))
    }

    @Test func genericFolderNamesIncludeTheirParent() {
        #expect(ProjectsCleaner.projectName(URL(fileURLWithPath: "/code/lookify-app/ios")) == "lookify-app/ios")
        #expect(ProjectsCleaner.projectName(URL(fileURLWithPath: "/code/unibrow")) == "unibrow")
    }

    @Test func folderListDropsDuplicatesAndNestedFolders() throws {
        let folder = try TestFolder()
        let code = try folder.folder("code")
        try folder.folder("code/inner")
        let unique = ProjectFolders.unique([code, folder.url.appending(path: "CODE"), code.appending(path: "inner")])
        #expect(unique.map(\.lastPathComponent) == ["code"])
    }

    @Test func everyItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        try folder.file("code/a/package.json", bytes: 10)
        try folder.file("code/a/node_modules/x", bytes: 100)
        try folder.file("code/b/Podfile", bytes: 10)
        try folder.file("code/b/Pods/x", bytes: 100)
        let roots = [folder.url.appending(path: "code")]
        let guardrail = PathGuard(allowedRoots: roots)
        let items = await scan(folder)
        #expect(items.count == 2)
        for item in items {
            guard case .files(let urls) = item.action else { continue }
            for url in urls { #expect(guardrail.isAllowed(url)) }
        }
    }
}
