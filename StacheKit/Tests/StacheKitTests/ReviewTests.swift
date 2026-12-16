import Foundation
import Testing
@testable import StacheKit

@Suite struct ReviewTests {
    private let a = URL(fileURLWithPath: "/tmp/x/a")
    private let b = URL(fileURLWithPath: "/tmp/x/b")
    private let c = URL(fileURLWithPath: "/tmp/x/c")

    private func item(_ urls: [URL]) -> CleanableItem {
        CleanableItem(id: "item", categoryID: "c", title: "Item",
                      usage: DiskUsage(allocated: 600, reclaimable: 500, fileCount: 6),
                      safety: .rebuilds, action: .files(urls))
    }

    @Test func keptFilesBecomeTheirOwnItem() throws {
        let sizes = [b: DiskUsage(allocated: 200, reclaimable: 100, fileCount: 2)]
        let split = item([a, b, c]).splitting(keeping: [b], sizes: sizes)
        let removed = try #require(split.removed)
        let kept = try #require(split.kept)
        #expect(removed.files == [a, c])
        #expect(removed.usage == DiskUsage(allocated: 400, reclaimable: 400, fileCount: 4))
        #expect(kept.files == [b])
        #expect(kept.usage == sizes[b])
        #expect(removed.id == kept.id, "The kept part replaces the item in the list")
    }

    @Test func keepingNothingOrEverything() {
        let whole = item([a, b])
        let none = whole.splitting(keeping: [], sizes: [:])
        #expect(none.removed == whole && none.kept == nil)
        let all = whole.splitting(keeping: [a, b], sizes: [:])
        #expect(all.removed == nil && all.kept?.files == [a, b])
    }

    @Test func commandsAreShownAsTyped() {
        #expect(CleanAction.files([a]).commandLine == nil)
        #expect(CleanAction.command(executable: "/usr/bin/xcrun", arguments: ["simctl", "delete", "ABC-123"]).commandLine
                == "/usr/bin/xcrun simctl delete ABC-123")
        #expect(CleanAction.command(executable: "/bin/echo", arguments: ["it's here"]).commandLine
                == #"/bin/echo 'it'\''s here'"#)
        let admin = CleanAction.command(executable: "/usr/bin/osascript", arguments: Shell.administratorArguments(
            "/bin/rm -rf -- '/private/var/log/a.0.gz'", prompt: "Stache wants to remove old system logs."))
        #expect(admin.commandLine == "/bin/rm -rf -- '/private/var/log/a.0.gz'   (as administrator)")
        let finder = CleanAction.command(executable: "/usr/bin/osascript", arguments: ["-e", "tell application \"Finder\" to empty trash"])
        #expect(finder.commandLine == "Finder › Empty Trash")

        #expect(admin.needsAdministrator)
        #expect(!finder.needsAdministrator)
        #expect(!CleanAction.files([a]).needsAdministrator)
    }
}
