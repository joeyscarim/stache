import Foundation
import Testing
@testable import StacheKit

private struct FakeBrew: HomebrewProviding {
    var executable: String? = "/opt/homebrew/bin/brew"
    var prefix: URL
    var cache: URL
    var formulae: [BrewFormula] = []
    var casks: [BrewCask] = []
    var unneededNames: [String] = []
    func inventory() async throws -> BrewInventory { BrewInventory(formulae: formulae, casks: casks) }
    func unneeded() async throws -> [String] { unneededNames }
}

@Suite struct HomebrewCleanerTests {
    private func scan(_ cleaner: HomebrewCleaner) async -> (items: [CleanableItem], notices: [String]) {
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

    @Test func findsCacheOldVersionsPackagesAndUnneeded() async throws {
        let folder = try TestFolder()
        let prefix = folder.url.appending(path: "brew")
        try folder.file("brew/Cellar/wget/1.24/bin/wget", bytes: 5000)
        try folder.file("brew/Cellar/wget/1.25/bin/wget", bytes: 5000)
        try folder.file("brew/Cellar/zstd/1.5/lib/z", bytes: 5000)
        try folder.file("brew/Cellar/leftover/1.0/lib/l", bytes: 5000)
        try folder.file("brew/Caskroom/ghostty/1.3/x", bytes: 100)
        try folder.file("cache/downloads/bottle.tar.gz", bytes: 5000)

        let brew = FakeBrew(
            prefix: prefix, cache: folder.url.appending(path: "cache"),
            formulae: [
                BrewFormula(name: "wget", installedVersions: ["1.25"], linkedVersion: "1.25",
                            latestVersion: "1.26", isOutdated: true, dependencies: ["zstd"]),
                BrewFormula(name: "zstd", installedVersions: ["1.5"], linkedVersion: "1.5", isInstalledOnRequest: true),
            ],
            casks: [BrewCask(token: "ghostty", name: "Ghostty", appPaths: [URL(fileURLWithPath: "/nonexistent/Ghostty.app")])],
            unneededNames: ["leftover"])

        let items = await scan(HomebrewCleaner(brew: brew)).items
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })

        #expect(byID[folder.url.appending(path: "cache").path]?.categoryID == HomebrewCleaner.Category.cleanup)
        let old = try #require(byID["old:wget"])
        #expect(old.subtitle == "1.24 (keeping 1.25)")
        let wget = try #require(byID["formula:wget"])
        #expect(wget.badges.map(\.text) == ["Update available"])
        #expect(byID["formula:zstd"]?.badges.map(\.text) == ["Needed by 1"])
        #expect(byID["unneeded:leftover"]?.categoryID == HomebrewCleaner.Category.unneeded)
        #expect(byID["cask:ghostty"]?.categoryID == HomebrewCleaner.Category.deletedApps)
        #expect(wget.action == .command(executable: "/usr/bin/env", arguments: [
            "HOMEBREW_NO_AUTO_UPDATE=1", "HOMEBREW_NO_ENV_HINTS=1", "/opt/homebrew/bin/brew", "uninstall", "--formula", "wget"]))
    }

    @Test func missingHomebrewIsANotice() async throws {
        let folder = try TestFolder()
        let brew = FakeBrew(executable: nil, prefix: folder.url, cache: folder.url)
        let result = await scan(HomebrewCleaner(brew: brew))
        #expect(result.items.isEmpty)
        #expect(result.notices.count == 1)
    }

    @Test func parsesBrewInfo() throws {
        let json = """
        {"formulae": [{"name": "aom", "desc": "Codec", "outdated": true, "linked_keg": "3.15.2",
           "versions": {"stable": "3.15.3"},
           "installed": [{"version": "3.15.2", "installed_on_request": true,
                          "runtime_dependencies": [{"full_name": "jpeg-xl"}]}]}],
         "casks": [{"token": "ghostty", "name": ["Ghostty"], "desc": "Terminal", "version": "1.3.1",
           "installed": "1.3.1", "outdated": false, "auto_updates": true,
           "artifacts": [{"app": ["Ghostty.app"], "target": "/Applications/Ghostty.app"},
                         {"zap": [{"trash": ["~/x"]}]}, {"binary": ["a"], "target": "/opt/homebrew/bin/a"}]}]}
        """
        let inventory = try Brew.parseInventory(Data(json.utf8))
        #expect(inventory.formulae.first?.dependencies == ["jpeg-xl"])
        #expect(inventory.formulae.first?.isInstalledOnRequest == true)
        #expect(inventory.casks.first?.appPaths == [URL(fileURLWithPath: "/Applications/Ghostty.app")])
        #expect(inventory.casks.first?.autoUpdates == true)
    }

    @Test func parsesAutoremove() {
        let text = "==> Would autoremove 2 unneeded formulae:\nlibfoo\nlibbar\n"
        #expect(Brew.parseAutoremove(text) == ["libfoo", "libbar"])
        #expect(Brew.parseAutoremove("") == [])
    }
}
