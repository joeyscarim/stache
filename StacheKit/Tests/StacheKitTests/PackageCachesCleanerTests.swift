import Foundation
import Testing
@testable import StacheKit

@Suite struct PackageCachesCleanerTests {
    private func cleaner(_ folder: TestFolder, environment: [String: String] = [:], go: String? = nil,
                         pnpm: String? = nil, docker: DockerStatus? = nil) -> PackageCachesCleaner {
        PackageCachesCleaner(home: folder.url, environment: environment,
                             tools: .init(go: go, pnpm: pnpm, docker: { docker }))
    }

    private func scan(_ cleaner: PackageCachesCleaner) async -> (items: [CleanableItem], notices: [String]) {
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

    @Test func cachesAreFoundWhereEachToolKeepsThem() async throws {
        let folder = try TestFolder()
        try folder.file(".npm/_cacache/index-v5/a")
        try folder.file(".npm/_npx/abc/package.json")
        try folder.file("Library/Caches/pip/http/a")
        try folder.file("custom-cargo/registry/cache/a.crate")
        try folder.file("Library/Caches/go-build/aa/b")
        try folder.file(".m2/repository/org/x.jar")
        try folder.file(".expo/expo-go/abc-body.bin")
        try folder.file(".expo/state.json")

        let items = await scan(cleaner(folder, environment: ["CARGO_HOME": folder.url.appending(path: "custom-cargo").path])).items
        let byTitle = Dictionary(items.map { ($0.title, $0.categoryID) }, uniquingKeysWith: { a, _ in a })
        #expect(byTitle == [
            "npm cache": "javascript", "npx package": "javascript", "pip cache": "python",
            "Cargo registry": "rust", "Go build cache": "go", "Maven repository": "other",
            "Expo Go downloads": "javascript",
        ])
    }

    @Test func olderPnpmStoresAndBrowserRevisionsAreMarked() async throws {
        let folder = try TestFolder()
        for store in ["v3", "v10", "v11"] { try folder.file("Library/pnpm/store/\(store)/files/a") }
        for browser in ["chromium-1200", "chromium-1243", "webkit-2359"] { try folder.file("Library/Caches/ms-playwright/\(browser)/x") }
        for version in ["13.6.0", "14.1.0"] { try folder.file("Library/Caches/Cypress/\(version)/Cypress.app/x") }

        let items = await scan(cleaner(folder)).items
        let oldTitles = items.filter { $0.badges.map(\.text).contains("Old version") }.map { "\($0.title) \($0.subtitle ?? "")" }
        #expect(Set(oldTitles) == ["Whole store v3 Used by an older pnpm", "Whole store v10 Used by an older pnpm",
                                   "Playwright Chromium Revision 1200"])
        #expect(items.contains { $0.title == "Playwright WebKit" && $0.badges.isEmpty })
        #expect(items.first { $0.title == "Cypress 14.1.0" }?.badges.map(\.text) == ["Newest"])
        #expect(Set(items.filter(\.isOlderVersion).map(\.title)) == [
            "Whole store v3", "Whole store v10", "Playwright Chromium", "Cypress 13.6.0",
        ])
    }

    @Test func eachNpxPackageIsItsOwnRow() async throws {
        let folder = try TestFolder()
        func npx(_ hash: String, _ name: String, version: String, asked: String, modified: Date) throws {
            try Data(#"{"dependencies":{"\#(name)":"^\#(version)"},"_npx":{"packages":["\#(asked)"]}}"#.utf8)
                .write(to: folder.file(".npm/_npx/\(hash)/package.json"))
            try Data(#"{"name":"\#(name)","version":"\#(version)"}"#.utf8)
                .write(to: folder.file(".npm/_npx/\(hash)/node_modules/\(name)/package.json"))
            for path in [".npm/_npx/\(hash)/package.json", ".npm/_npx/\(hash)"] {
                try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: folder.url.appending(path: path).path)
            }
        }
        try npx("aaa", "next", version: "16.1.0", asked: "next@canary", modified: .now.addingTimeInterval(-86_400))
        try npx("bbb", "next", version: "16.1.0", asked: "next@16.1.0", modified: .now)
        try npx("ccc", "@scope/tool", version: "2.0.0", asked: "@scope/tool", modified: .now)

        let items = await scan(cleaner(folder)).items.sorted { $0.id < $1.id }
        #expect(items.map(\.title) == ["next", "next", "@scope/tool"])
        #expect(items.map(\.subtitle) == ["Version 16.1.0, run as `npx next@canary`", "Version 16.1.0, run as `npx next@16.1.0`",
                                          "Version 2.0.0, run with npx"])
        #expect(items.map(\.isOlderVersion) == [true, false, false])
        #expect(items[0].badges.map(\.text) == ["Duplicate"])
        #expect(Set(items.map(\.group?.title)) == ["npx packages"])

        let guardrail = PathGuard(allowedRoots: cleaner(folder).allowedRoots)
        for item in items { #expect(guardrail.isAllowed(try #require(item.revealURL))) }
    }

    @Test func storesWithDeletedProjectsCanBePruned() async throws {
        let folder = try TestFolder()
        let store = folder.url.appending(path: "Library/pnpm/store")
        try folder.file("Library/pnpm/store/v10/files/a")
        try folder.file("Library/pnpm/store/v11/files/a")
        try folder.file("projects/kept/package.json")
        let projects = store.appending(path: "v11/projects")
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        for (link, target) in [("aaa", "../../../../../projects/kept"), ("bbb", "../../../../../projects/deleted"), ("ccc", "/private/tmp/gone-for-good")] {
            try FileManager.default.createSymbolicLink(atPath: projects.appending(path: link).path, withDestinationPath: target)
        }

        let prune = try #require(await scan(cleaner(folder, pnpm: "/opt/homebrew/bin/pnpm")).items.first { $0.title == "Unused pnpm packages" })
        #expect(prune.subtitle == "Left behind by 2 deleted projects. Your 1 other project keeps its own.")
        #expect(PackageCachesCleaner.pruneSubtitle(gone: 32, kept: 5) == "Left behind by 32 deleted projects. Your 5 other projects keep theirs.")
        #expect(PackageCachesCleaner.pruneSubtitle(gone: 1, kept: 0) == "Left behind by 1 deleted project.")
        #expect(prune.action == .command(executable: "/opt/homebrew/bin/pnpm", arguments: ["store", "prune", "--store-dir", store.path]))
        #expect(prune.isSelectable)

        #expect(prune.group?.title == "pnpm store")
        let stores = await scan(cleaner(folder)).items.filter { $0.group?.title == "pnpm store" }.map(\.title)
        #expect(Set(stores) == ["Unused pnpm packages", "Whole store v10", "Whole store v11"])

        let withoutPnpm = try #require(await scan(cleaner(folder)).items.first { $0.title == "Unused pnpm packages" })
        #expect(!withoutPnpm.isSelectable)

        try FileManager.default.removeItem(at: projects.appending(path: "bbb"))
        try FileManager.default.removeItem(at: projects.appending(path: "ccc"))
        #expect(!(await scan(cleaner(folder)).items.contains { $0.title == "Unused pnpm packages" }), "Every project is still there")
    }

    @Test func goModulesAreRemovedByGo() async throws {
        let folder = try TestFolder()
        try folder.file("go/pkg/mod/github.com/x/y@v1/a.go")

        let withGo = try #require(await scan(cleaner(folder, go: "/opt/homebrew/bin/go")).items.first)
        #expect(withGo.action == .command(executable: "/opt/homebrew/bin/go", arguments: ["clean", "-modcache"]))
        #expect(withGo.isSelectable)
        #expect(withGo.usage.allocated > 0)

        let withoutGo = try #require(await scan(cleaner(folder)).items.first)
        #expect(!withoutGo.isSelectable)
    }

    @Test func dockerUsageBecomesPruneCommands() async throws {
        let folder = try TestFolder()
        let rows = Docker.parseSystemDF("""
        {"Active":"2","Reclaimable":"1.2GB (45%)","Size":"2.7GB","TotalCount":"10","Type":"Images"}
        {"Active":"0","Reclaimable":"0B","Size":"0B","TotalCount":"0","Type":"Containers"}
        {"Active":"1","Reclaimable":"512.5MB (50%)","Size":"1GB","TotalCount":"3","Type":"Local Volumes"}
        {"Active":"0","Reclaimable":"3.4kB","Size":"3.4kB","TotalCount":"5","Type":"Build Cache"}
        """)
        #expect(rows.map(\.reclaimable) == [1_200_000_000, 0, 512_500_000, 3_400])

        let items = await scan(cleaner(folder, docker: DockerStatus(executable: "/usr/local/bin/docker", rows: rows))).items
        let images = try #require(items.first { $0.title == "Unused images" })
        #expect(images.usage.allocated == 1_200_000_000)
        #expect(images.subtitle == "8 of 10 images aren't used by a container")
        #expect(images.action == .command(executable: "/usr/local/bin/docker", arguments: ["image", "prune", "--all", "--force"]))
        #expect(!items.contains { $0.title == "Stopped containers" }, "Nothing to reclaim")
        #expect(items.first { $0.title == "Unused volumes" }?.safety == .permanent)

        let stopped = await scan(cleaner(folder, docker: DockerStatus(executable: "/usr/local/bin/docker", rows: nil)))
        #expect(stopped.items.isEmpty)
        #expect(stopped.notices.contains { $0.contains("Docker isn't running") })
    }

    @Test func everyFileItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        for path in [".npm/_cacache/a", "Library/Caches/pnpm/v12/a", "Library/pnpm/store/v10/a", ".bun/install/cache/a",
                     ".cache/uv/a", "Library/Caches/pypoetry/virtualenvs/a", ".cargo/git/a", ".pub-cache/hosted/a",
                     ".cache/puppeteer/a", "Library/Caches/ms-playwright/firefox-1/a", "Library/Caches/Cypress/14.0.0/a"] {
            try folder.file(path, bytes: 100)
        }
        let cleaner = cleaner(folder)
        let guardrail = PathGuard(allowedRoots: cleaner.allowedRoots)
        let items = await scan(cleaner).items
        #expect(items.count == 11)
        for item in items {
            guard case .files(let urls) = item.action else { Issue.record("Expected files"); continue }
            for url in urls { #expect(guardrail.isAllowed(url), "\(url.path)") }
        }
        #expect(!guardrail.isAllowed(folder.url.appending(path: "Library/Preferences/x.plist")))
    }
}
