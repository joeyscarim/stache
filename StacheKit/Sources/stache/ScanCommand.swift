import Foundation
import StacheKit

/// `stache scan <cleaner> [folder…]`: lists what one cleaner finds. Changes nothing.
enum ScanCommand {
    static func run(_ arguments: [String]) async -> Int32 {
        guard let name = arguments.first else {
            printError("Name a cleaner, like `stache scan xcode`. Cleaners: \(cleanerNames).")
            return 64
        }
        guard var cleaner = Cleaners.all().first(where: { $0.id == name }) else {
            printError("There's no cleaner called “\(name)”. Cleaners: \(cleanerNames).")
            return 64
        }
        // `stache scan projects .` searches the given folders instead of the saved ones.
        if name == "projects", arguments.count > 1 {
            let folders = arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
            cleaner = ProjectsCleaner(roots: { folders })
        } else if arguments.count > 1 {
            printError(name == "maintenance"
                ? "Unknown command “\(arguments[1])”. To clean, run `stache maintenance run`."
                : "Only the projects cleaner takes folders.")
            return 64
        }

        let start = Date()
        Progress.show("Scanning \(cleaner.title)…")
        let result = await scan(cleaner)
        Progress.clear()
        printItems(of: result)

        let total = result.items.reduce(DiskUsage.zero) { $0 + $1.usage }
        let count = result.items.count(where: { !$0.isTask })
        out("\n" + Style.bold("Found \(bytes(total.allocated)) in \(count) \(count == 1 ? "item" : "items")")
              + Style.dim(" (frees \(bytes(total.reclaimable))) in \(seconds(since: start))"))
        for notice in result.notices { out(Style.yellow("Note: ") + notice) }
        return 0
    }

    static var cleanerNames: String { Cleaners.all().map(\.id).joined(separator: ", ") }

    /// Every category with something in it, biggest items first.
    static func printItems(of result: ScanResult) {
        for category in result.cleaner.categories {
            let found = result.items.filter { $0.categoryID == category.id }
                .sorted { $0.usage.allocated > $1.usage.allocated }
            guard !found.isEmpty else { continue }
            let total = found.reduce(0) { $0 + $1.usage.allocated }
            let isTasks = found.allSatisfy(\.isTask)
            out("\n" + Style.bold(category.title) + Style.dim(isTasks ? " (tasks Stache can run)" : " — \(bytes(total))"))
            for item in found { out(line(for: item)) }
        }
    }

    /// Items macOS won't measure, like the Trash without Full Disk Access, show no size.
    static func sizeUnknown(_ item: CleanableItem) -> Bool {
        item.usage.allocated == 0 && item.badges.contains { $0.text == "Size unknown" }
    }

    /// One row: title, subtitle, size and badges. In a narrow terminal, the title and size
    /// go on one line and the subtitle and badges on the next.
    static func line(for item: CleanableItem) -> String {
        let size = item.isTask || sizeUnknown(item) ? "" : bytes(item.usage.allocated)
        let frees = item.usage.isMostlyShared ? Style.dim(" (frees \(bytes(item.usage.reclaimable)))") : ""
        let badgeTexts = item.badges.map(\.text) + (item.disabledReason.map { [$0] } ?? [])
        let badges = badgeTexts.isEmpty ? "" : Style.yellow("[" + badgeTexts.joined(separator: ", ") + "]")

        guard Terminal.isNarrow else {
            return "  " + pad(item.title, 34) + Style.dim(pad(item.subtitle ?? "", 40)) + padLeft(size, 9) + frees
                + (badges.isEmpty ? "" : "  " + badges)
        }
        let width = Terminal.width
        let first = size.isEmpty ? "  " + truncated(item.title, width - 2)
                                  : "  " + pad(item.title, width - 2 - 10) + padLeft(size, 10)
        let detail = [item.subtitle.map { Style.dim(truncated($0, width - 4)) }, frees.isEmpty ? nil : frees.trimmingCharacters(in: .whitespaces),
                      badges.isEmpty ? nil : badges].compactMap(\.self)
        return ([first] + detail.map { "    " + $0 }).joined(separator: "\n")
    }
}
