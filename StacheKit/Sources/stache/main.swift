import Foundation
import StacheKit

// `stache` lists the cleaners; `stache <cleaner>` scans one and prints what it found.
// Read-only for now: cleaning happens in the app.

let cleaners = Cleaners.all()
let arguments = Array(CommandLine.arguments.dropFirst())

func bytes(_ value: Int64) -> String {
    value.formatted(.byteCount(style: .file))
}

func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? String(text.prefix(width - 1)) + "…" : text + String(repeating: " ", count: width - text.count)
}

guard let name = arguments.first, var cleaner = cleaners.first(where: { $0.id == name }) else {
    print("Usage: stache <cleaner>\n       stache projects [folder…]   (search these folders, like npkill)\n\nCleaners:")
    for cleaner in cleaners { print("  \(cleaner.id)\t\(cleaner.title)") }
    exit(arguments.isEmpty ? 0 : 1)
}

// `stache projects .` searches the given folders instead of the saved ones.
if name == "projects", arguments.count > 1 {
    let folders = arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL }
    cleaner = ProjectsCleaner(roots: { folders })
}

let start = Date()
var items: [CleanableItem] = []
var notices: [String] = []
for await event in cleaner.scan() {
    switch event {
    case .item(let item): items.append(item)
    case .notice(let notice): notices.append(notice)
    }
}

for category in cleaner.categories {
    let found = items.filter { $0.categoryID == category.id }.sorted { $0.usage.allocated > $1.usage.allocated }
    guard !found.isEmpty else { continue }
    let total = found.reduce(0) { $0 + $1.usage.allocated }
    let isTasks = found.allSatisfy(\.isTask)
    print("\n\(category.title)" + (isTasks ? " (tasks the app can run)" : " — \(bytes(total))"))
    for item in found {
        var line = "  " + pad(item.title, 34) + pad(item.subtitle ?? "", 40) + (item.isTask ? "" : bytes(item.usage.allocated))
        if item.usage.isMostlyShared { line += " (frees \(bytes(item.usage.reclaimable)))" }
        let badges = item.badges.map(\.text) + (item.disabledReason.map { [$0] } ?? [])
        if !badges.isEmpty { line += "  [" + badges.joined(separator: ", ") + "]" }
        print(line)
    }
}

let total = items.reduce(DiskUsage.zero) { $0 + $1.usage }
print("\nFound \(bytes(total.allocated)) in \(items.count) items (frees \(bytes(total.reclaimable))) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
for notice in notices { print("Note: \(notice)") }
