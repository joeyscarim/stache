import Foundation
import Testing
@testable import StacheKit

@Suite struct DiskSpaceTests {
    @Test func readsTheHomeVolume() throws {
        let space = try #require(DiskSpace.current())
        #expect(space.total > 0)
        #expect(space.free <= space.available)
        #expect(space.available <= space.total)
        #expect(space.used + space.available == space.total)
    }

    @Test func splitsLikeFinder() {
        let space = DiskSpace(volumeName: "Mac", total: 1000, free: 300, available: 400)
        #expect(space.used == 600)
        #expect(space.purgeable == 100)
        #expect(space.usedFraction == 0.6)
    }

    @Test func availableIsNeverBelowFree() {
        #expect(DiskSpace(volumeName: "Mac", total: 1000, free: 300, available: 200).available == 300)
    }

    @Test func emptiesATrashFolder() async throws {
        let folder = try TestFolder()
        try folder.file("Trash/old.zip", bytes: 10_000)
        try folder.file("Trash/Folder/inside", bytes: 10_000)
        let trash = Trash(url: folder.url.appending(path: "Trash"))

        let before = try #require(await trash.measure())
        #expect(before.fileCount == 2)

        let result = await trash.empty()
        #expect(result.failures.isEmpty)
        #expect(LocalFiles.exists(trash.url), "The Trash folder itself stays")
        #expect(await trash.measure()?.fileCount == 0)
    }
}
