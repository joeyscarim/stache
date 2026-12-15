import Foundation
import Testing
@testable import StacheKit

@Suite struct PathGuardTests {
    @Test func allowsPathsInsideARoot() throws {
        let folder = try TestFolder()
        let guardrail = PathGuard(allowedRoots: [folder.url])
        #expect(guardrail.isAllowed(folder.url.appending(path: "a")))
        #expect(guardrail.isAllowed(folder.url.appending(path: "a/b/c")))
    }

    @Test func refusesTheRootItself() throws {
        let folder = try TestFolder()
        let guardrail = PathGuard(allowedRoots: [folder.url])
        #expect(!guardrail.isAllowed(folder.url))
        #expect(!guardrail.isAllowed(folder.url.appending(path: "a/..")))
    }

    @Test func refusesPathsOutside() throws {
        let folder = try TestFolder()
        let guardrail = PathGuard(allowedRoots: [folder.url.appending(path: "inside")])
        #expect(!guardrail.isAllowed(folder.url.appending(path: "outside")))
        #expect(!guardrail.isAllowed(folder.url.appending(path: "inside/../outside")))
        #expect(!guardrail.isAllowed(folder.url.appending(path: "inside-but-not-really/x")))
        #expect(!guardrail.isAllowed(URL(fileURLWithPath: "/")))
        #expect(!guardrail.isAllowed(URL(string: "https://example.com/inside/x")!))
    }

    @Test func refusesASymlinkedParentThatLeadsOutside() throws {
        let folder = try TestFolder()
        let inside = try folder.folder("inside")
        let outside = try folder.folder("outside")
        try FileManager.default.createSymbolicLink(at: inside.appending(path: "escape"), withDestinationURL: outside)
        let guardrail = PathGuard(allowedRoots: [inside])
        #expect(!guardrail.isAllowed(inside.appending(path: "escape/file")))
        // The link itself is inside and may be removed (as a link).
        #expect(guardrail.isAllowed(inside.appending(path: "escape")))
    }

    @Test func symlinkedSpellingsOfTheSameFolderMatch() throws {
        let folder = try TestFolder()  // a /private/var/… path
        let viaVar = URL(fileURLWithPath: folder.url.path.replacingOccurrences(of: "/private/var/", with: "/var/"))
        #expect(PathGuard(allowedRoots: [viaVar]).isAllowed(folder.url.appending(path: "new/not/created/yet")))
        #expect(PathGuard(allowedRoots: [folder.url]).isAllowed(viaVar.appending(path: "x")))
    }

    @Test func emptyRootsAllowNothing() {
        #expect(!PathGuard(allowedRoots: []).isAllowed(URL(fileURLWithPath: "/tmp/x")))
        #expect(!PathGuard(allowedRoots: [URL(fileURLWithPath: "/")]).isAllowed(URL(fileURLWithPath: "/tmp")))
    }
}

@Suite struct RemoverTests {
    @Test func deletesAllowedFiles() async throws {
        let folder = try TestFolder()
        let target = try folder.file("root/build/output", bytes: 10)
        let item = CleanableItem(id: "x", categoryID: "c", title: "x", safety: .rebuilds,
                                 action: .files([target.deletingLastPathComponent()]))
        let result = await Remover(allowedRoots: [folder.url.appending(path: "root")], mode: .delete).clean([item])
        #expect(result.removed.count == 1)
        #expect(result.failures.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: target.path))
    }

    @Test func refusesEverythingWhenOnePathIsOutside() async throws {
        let folder = try TestFolder()
        let inside = try folder.file("root/a", bytes: 10)
        let outside = try folder.file("other/b", bytes: 10)
        let item = CleanableItem(id: "x", categoryID: "c", title: "x", safety: .rebuilds,
                                 action: .files([inside, outside]))
        let result = await Remover(allowedRoots: [folder.url.appending(path: "root")], mode: .delete).clean([item])
        #expect(result.removed.isEmpty)
        #expect(result.failures.count == 1)
        #expect(FileManager.default.fileExists(atPath: inside.path), "Nothing is removed if any path is refused")
        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func skipsItemsThatCantBeSelected() async throws {
        let folder = try TestFolder()
        let target = try folder.file("root/a", bytes: 10)
        let item = CleanableItem(id: "x", categoryID: "c", title: "x", safety: .rebuilds,
                                 action: .files([target]), disabledReason: "Running")
        let result = await Remover(allowedRoots: [folder.url.appending(path: "root")], mode: .delete).clean([item])
        #expect(result.removed.isEmpty)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func reportsFailedCommands() async throws {
        let item = CleanableItem(id: "x", categoryID: "c", title: "x", safety: .rebuilds,
                                 action: .command(executable: "/usr/bin/false", arguments: []))
        let result = await Remover(allowedRoots: [], mode: .delete).clean([item])
        #expect(result.failures.count == 1)
    }
}
