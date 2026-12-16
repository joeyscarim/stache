import Foundation
import StacheKit

/// `stache overview`: how full the disk is, what every page found, and the Trash,
/// like the app's Overview page. Changes nothing.
enum OverviewCommand {
    static func run(_ arguments: [String]) async -> Int32 {
        if let extra = arguments.first {
            printError("`overview` takes no arguments (got “\(extra)”).")
            return 64
        }
        let start = Date()
        let cleaners = Cleaners.all()

        // Scan every page at once, keeping the sidebar's order.
        Progress.show("Scanning \(cleaners.count) pages…")
        var results: [Int: ScanResult] = [:]
        await withTaskGroup(of: (Int, ScanResult).self) { group in
            for (index, cleaner) in cleaners.enumerated() {
                group.addTask { (index, await scan(cleaner)) }
            }
            for await (index, result) in group {
                results[index] = result
                let waiting = cleaners.indices.filter { results[$0] == nil }.map { cleaners[$0].title }
                if !waiting.isEmpty { Progress.show("Scanning \(waiting.joined(separator: ", "))…") }
            }
        }
        let pages = cleaners.indices.compactMap { results[$0] }
        let trash = await Trash().measure()
        Progress.clear()

        let cleanable = pages.reduce(0) { $0 + $1.reclaimable }
        if let space = DiskSpace.current() {
            printStorage(space, cleanable: cleanable)
        } else {
            print(Style.yellow("Couldn't read the disk's size."))
        }
        printPages(pages, cleanable: cleanable, elapsed: seconds(since: start))
        printTrash(trash)

        let cleaned = Int64(appDefaults?.integer(forKey: "totalCleaned") ?? 0)
        if cleaned > 0 { print("\n" + Style.dim("Cleaned with the Stache app so far: \(bytes(cleaned))")) }

        let notices = pages.flatMap { page in page.notices.map { "\(page.cleaner.title): \($0)" } }
        if !notices.isEmpty { print("") }
        for notice in notices { print(Style.yellow("Note: ") + notice) }
        return 0
    }

    // MARK: Storage

    static func printStorage(_ space: DiskSpace, cleanable: Int64) {
        let percent = Int((space.usedFraction * 100).rounded())
        print(Style.bold(space.volumeName) + Style.dim("  \(bytes(space.total))"))
        print("  " + Style.bold("\(bytes(space.available)) available") + Style.dim(" · \(percent)% used"))

        // Used (less what Stache found), Cleanable, Purgeable, Free: the app's storage bar.
        let shownCleanable = min(cleanable, space.used)
        let segments: [(label: String, value: Int64, character: Character, color: (String) -> String)] = [
            ("Used", space.used - shownCleanable, "█", Style.blue),
            ("Cleanable", shownCleanable, "█", Style.green),
            ("Purgeable", space.purgeable, "▒", Style.dim),
            ("Free", space.free, "░", Style.dim),
        ]
        print("  " + bar(segments.map { ($0.value, $0.character, $0.color) }, total: space.total, width: 50))
        for segment in segments {
            print("  " + segment.color(String(segment.character)) + " " + pad(segment.label, 11)
                  + padLeft(bytes(segment.value), 9))
        }
        if cleanable > 0 {
            let after = space.available + shownCleanable
            print("\n  Cleaning everything Stache found would take you to " + Style.bold("\(bytes(after)) available") + ".")
        }
    }

    /// A bar `width` characters wide, each segment at least one character if it isn't empty.
    static func bar(_ segments: [(value: Int64, character: Character, color: (String) -> String)],
                    total: Int64, width: Int) -> String {
        guard total > 0 else { return "" }
        var widths = segments.map { $0.value > 0 ? max(1, Int((Double($0.value) / Double(total) * Double(width)).rounded())) : 0 }
        // Rounding can leave the bar a character or two off; adjust the widest segment.
        if let widest = widths.indices.max(by: { widths[$0] < widths[$1] }) {
            widths[widest] = max(0, widths[widest] + width - widths.reduce(0, +))
        }
        return zip(segments, widths).map { segment, count in
            segment.color(String(repeating: segment.character, count: count))
        }.joined()
    }

    // MARK: Pages

    static func printPages(_ pages: [ScanResult], cleanable: Int64, elapsed: String) {
        print("\n" + Style.bold("Ready to clean") + Style.dim(" — \(bytes(cleanable)) found in \(elapsed)"))
        let largest = max(1, pages.map(\.reclaimable).max() ?? 1)
        for page in pages {
            let width = page.reclaimable > 0 ? max(1, Int(Double(page.reclaimable) / Double(largest) * 24)) : 0
            let size = page.reclaimable > 0 ? bytes(page.reclaimable) : "Nothing"
            print("  " + pad(page.cleaner.title, 16) + padLeft(size, 9) + "  "
                  + Style.green(String(repeating: "█", count: width)) + String(repeating: " ", count: 24 - width)
                  + Style.dim("  stache scan \(page.cleaner.id)"))
        }
    }

    static func printTrash(_ trash: DiskUsage?) {
        print("")
        guard let trash else {
            print(Style.bold("Trash") + Style.dim("  Size unknown: give \(PermissionHolder.name) Full Disk Access to see what's in it"))
            return
        }
        if trash.allocated == 0 {
            print(Style.bold("Trash") + Style.dim("  Empty"))
        } else {
            print(Style.bold("Trash") + "  \(bytes(trash.allocated))" + Style.dim("  stache maintenance run --only trash"))
        }
    }
}
