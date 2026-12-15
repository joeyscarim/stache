import Darwin
import Foundation
import Testing
@testable import StacheKit

@Suite struct DiskUsageTests {
    @Test func countsEveryFileInNestedFolders() throws {
        let folder = try TestFolder()
        for index in 0..<50 {
            try folder.file("a/b\(index % 5)/c/file\(index)", bytes: 10_000)
        }
        let usage = DiskUsageScanner.measureNow(folder.url)
        #expect(usage.fileCount == 50)
        #expect(usage.allocated >= 50 * 10_000)
        #expect(usage.allocated == expectedAllocated(folder.url))
    }

    @Test func measuresASingleFile() throws {
        let folder = try TestFolder()
        let file = try folder.file("one", bytes: 100_000)
        let usage = DiskUsageScanner.measureNow(file)
        #expect(usage.fileCount == 1)
        #expect(usage.allocated >= 100_000)
        #expect(usage.reclaimable == usage.allocated)
    }

    @Test func missingPathIsZero() {
        let usage = DiskUsageScanner.measureNow(URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString)"))
        #expect(usage == .zero)
    }

    @Test func countsHardLinksOnce() throws {
        let folder = try TestFolder()
        let file = try folder.file("original", bytes: 200_000)
        try FileManager.default.linkItem(at: file, to: folder.url.appending(path: "link"))
        let usage = DiskUsageScanner.measureNow(folder.url)
        #expect(usage.fileCount == 1)
        #expect(usage.allocated < 400_000)
    }

    @Test func clonesShareTheirBlocks() throws {
        let folder = try TestFolder()
        let original = try folder.file("original", bytes: 1_000_000)
        let clone = folder.url.appending(path: "clone")
        try #require(clonefile(original.path, clone.path, 0) == 0, "Temporary folder must be on APFS")
        let usage = DiskUsageScanner.measureNow(clone)
        #expect(usage.allocated >= 1_000_000)
        #expect(usage.reclaimable < 100_000, "Removing a clone frees almost nothing")
        #expect(usage.isMostlyShared)

        // Measured from the folder, each copy shares its blocks with the other.
        let both = DiskUsageScanner.measureNow(folder.url)
        #expect(both.allocated >= 2_000_000)
        #expect(both.reclaimable < 100_000)
    }

    @Test func asyncMeasureMatchesSync() async throws {
        let folder = try TestFolder()
        try folder.file("x/y", bytes: 50_000)
        let sync = DiskUsageScanner.measureNow(folder.url)
        let async = await DiskUsageScanner.measure(folder.url)
        #expect(sync == async)
    }

    /// Sum of st_blocks for every regular file, like `du`.
    private func expectedAllocated(_ url: URL) -> Int64 {
        let enumerator = FileManager.default.enumerator(atPath: url.path)!
        var total: Int64 = 0
        while let path = enumerator.nextObject() as? String {
            var info = stat()
            if lstat(url.appending(path: path).path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG {
                total += Int64(info.st_blocks) * 512
            }
        }
        return total
    }
}
