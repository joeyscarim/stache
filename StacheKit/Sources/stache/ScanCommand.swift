import Foundation
import StacheKit

/// `stache scan <page> [folder…]`: lists what one page finds. Changes nothing.
enum ScanCommand {
    static func run(_ arguments: [String]) async -> Int32 {
        guard let name = arguments.first else {
            printError("Name a page to scan, like `stache scan xcode`. Pages: \(pageNames).")
            return 64
        }
        guard var cleaner = Cleaners.all().first(where: { $0.id == name }) else {
            printError("There's no page called “\(name)”. Pages: \(pageNames).")
            return 64
        }
        // `stache scan projects .` searches the given folders instead of the saved ones.
        if name == "projects", arguments.count > 1 {
            let folders = arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
            cleaner = ProjectsCleaner(roots: { folders })
        } else if arguments.count > 1 {
            printError(name == "maintenance"
                ? "Unknown command “\(arguments[1])”. To clean, run `stache maintenance run`."
                : "Only the projects page takes folders.")
            return 64
        }

        let start = Date()
        Progress.show("Scanning \(cleaner.title)…")
        let result = await scan(cleaner)
        Progress.clear()
        printItems(of: result)

        let total = result.items.reduce(DiskUsage.zero) { $0 + $1.usage }
        let count = result.items.count(where: { !$0.isTask })
        print("\n" + Style.bold("Found \(bytes(total.allocated)) in \(count) \(count == 1 ? "item" : "items")")
              + Style.dim(" (frees \(bytes(total.reclaimable))) in \(seconds(since: start))"))
        for notice in result.notices { print(Style.yellow("Note: ") + notice) }
        return 0
    }

    static var pageNames: String { Cleaners.all().map(\.id).joined(separator: ", ") }

    /// Every category with something in it, biggest items first.
    static func printItems(of result: ScanResult) {
        for category in result.cleaner.categories {
            let found = result.items.filter { $0.categoryID == category.id }
                .sorted { $0.usage.allocated > $1.usage.allocated }
            guard !found.isEmpty else { continue }
            let total = found.reduce(0) { $0 + $1.usage.allocated }
            let isTasks = found.allSatisfy(\.isTask)
            print("\n" + Style.bold(category.title) + Style.dim(isTasks ? " (tasks Stache can run)" : " — \(bytes(total))"))
            for item in found { print(line(for: item)) }
        }
    }

    /// Items macOS won't measure, like the Trash without Full Disk Access, show no size.
    static func sizeUnknown(_ item: CleanableItem) -> Bool {
        item.usage.allocated == 0 && item.badges.contains { $0.text == "Size unknown" }
    }

    static func line(for item: CleanableItem, indent: String = "  ") -> String {
        var line = indent + pad(item.title, 34) + Style.dim(pad(item.subtitle ?? "", 40))
            + (item.isTask ? "" : padLeft(sizeUnknown(item) ? "" : bytes(item.usage.allocated), 9))
        if item.usage.isMostlyShared { line += Style.dim(" (frees \(bytes(item.usage.reclaimable)))") }
        let badges = item.badges.map(\.text) + (item.disabledReason.map { [$0] } ?? [])
        if !badges.isEmpty { line += "  " + Style.yellow("[" + badges.joined(separator: ", ") + "]") }
        return line
    }
}
