import Foundation
import StacheKit

/// `stache maintenance run`: cleans what the Maintenance page lists, and runs its upkeep tasks.
/// It lists everything first and asks before removing anything.
enum MaintenanceCommand {
    /// Something to clean or run, named on the command line, like `caches` or `dns`.
    struct Choice {
        var name: String
        var summary: String
        var isTask = false
        var matches: @Sendable (CleanableItem) -> Bool
    }

    typealias Category = MaintenanceCleaner.Category

    static let choices: [Choice] = [
        Choice(name: "caches", summary: "App caches in ~/Library/Caches") { $0.categoryID == Category.appCaches },
        Choice(name: "browsers", summary: "Browser caches. Sign-ins, history and bookmarks are kept") { $0.categoryID == Category.browserCaches },
        Choice(name: "logs", summary: "App logs in ~/Library/Logs, and old system logs") { $0.categoryID == Category.logs },
        Choice(name: "crash-reports", summary: "Reports from apps that crashed or froze") { $0.categoryID == Category.crashReports },
        Choice(name: "system-caches", summary: "Caches macOS and Apple's apps keep. Restart afterwards") { $0.categoryID == Category.systemCaches },
        Choice(name: "trash", summary: "Empties the Trash, using Finder") { $0.categoryID == Category.heldSpace && $0.title == "Trash" },
        Choice(name: "snapshots", summary: "Deletes Time Machine's local snapshots") { $0.id == "time-machine-snapshots" },
    ] + tasks.map { name, summary in
        Choice(name: name, summary: summary, isTask: true) { $0.id == "task:\(name)" }
    }

    /// Upkeep tasks, by the name used on the command line. Their IDs are `task:<name>`.
    static let tasks: [(name: String, summary: String)] = [
        ("launch-services", "Rebuild Launch Services (duplicate apps in Open With)"),
        ("quick-look", "Reset Quick Look thumbnails"),
        ("fonts", "Clear font caches. Restart afterwards"),
        ("verify-disk", "Check the startup disk for errors. Changes nothing"),
        ("dns", "Flush the DNS cache"),
        ("spotlight", "Rebuild the Spotlight index. Search is slow for a while"),
    ]

    static let defaultChoices = ["caches", "browsers", "logs", "crash-reports"]

    struct Options {
        var chosen = MaintenanceCommand.defaultChoices
        var dryRun = false
        var assumeYes = false
        var administrator = false
        var mode: RemovalMode?
    }

    static func parse(_ arguments: [String]) throws(UsageError) -> Options {
        var options = Options()
        var only: [String]?
        var include: [String] = []
        var remaining = arguments[...]
        func list(after flag: String) throws(UsageError) -> [String] {
            guard let value = remaining.popFirst(), !value.hasPrefix("-") else {
                throw UsageError("\(flag) needs a list, like \(flag) caches,logs")
            }
            let names = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            if let unknown = names.first(where: { name in !choices.contains { $0.name == name } }) {
                throw UsageError("There's nothing called “\(unknown)” to clean. Run `stache help maintenance` to see the list.")
            }
            return names
        }
        while let argument = remaining.popFirst() {
            switch argument {
            case "--only": only = (only ?? []) + (try list(after: argument))
            case "--include": include += try list(after: argument)
            case "--dry-run", "-n": options.dryRun = true
            case "--yes", "-y": options.assumeYes = true
            case "--admin": options.administrator = true
            case "--trash": options.mode = .trash
            case "--delete": options.mode = .delete
            default: throw UsageError("Unknown option “\(argument)”. Run `stache help maintenance` for options.")
            }
        }
        var chosen: [String] = []
        for name in (only ?? defaultChoices) + include where !chosen.contains(name) { chosen.append(name) }
        options.chosen = chosen
        return options
    }

    static func run(_ arguments: [String]) async -> Int32 {
        let options: Options
        do { options = try parse(arguments) } catch {
            printError(error.message)
            return 64
        }
        let mode = options.mode
            ?? appDefaults?.string(forKey: "removalMode").flatMap(RemovalMode.init(rawValue:))
            ?? .trash

        guard let cleaner = Cleaners.all().first(where: { $0.id == "maintenance" }) else { return 1 }
        Progress.show("Scanning…")
        let result = await scan(cleaner)
        Progress.clear()

        // What was asked for, in the order of the list in `stache help maintenance`.
        let picked = choices.filter { options.chosen.contains($0.name) }
        var targets: [CleanableItem] = []
        var skipped: [(item: CleanableItem, reason: String)] = []
        for item in result.items where picked.contains(where: { $0.matches(item) }) {
            if let reason = item.disabledReason {
                skipped.append((item, reason))
            } else if item.action.needsAdministrator && !options.administrator {
                skipped.append((item, "needs an administrator password: add --admin"))
            } else {
                targets.append(item)
            }
        }

        let removals = targets.filter { !$0.isTask }
        let tasks = targets.filter(\.isTask)
        let usage = removals.reduce(DiskUsage.zero) { $0 + $1.usage }
        let found = picked.filter { choice in result.items.contains(where: choice.matches) }.map(\.name)
        let notFound = picked.map(\.name).filter { !found.contains($0) }

        // Grouped as on the Maintenance page, biggest first.
        for category in cleaner.categories {
            let items = targets.filter { $0.categoryID == category.id }
                .sorted { $0.usage.allocated > $1.usage.allocated }
            guard !items.isEmpty else { continue }
            let total = items.reduce(0) { $0 + $1.usage.allocated }
            out(Style.bold(category.title) + Style.dim(total > 0 ? " — \(bytes(total))" : ""))
            for item in items { out(ScanCommand.line(for: item)) }
            out("")
        }
        if !removals.isEmpty {
            let size = usage.allocated > 0 ? " (\(bytes(usage.allocated)))" : ""
            out(Style.bold(verb(for: removals, mode: mode).capitalizedFirst + size)
                  + Style.dim(usage.isMostlyShared ? ", which frees \(bytes(usage.reclaimable))" : ""))
        }
        if !tasks.isEmpty {
            out(Style.bold("Run \(tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")"))
        }
        if !skipped.isEmpty {
            out("\n" + Style.bold("Skipped"))
            for (item, reason) in skipped {
                out(Terminal.isNarrow ? "  \(item.title)\n    " + Style.yellow(reason)
                                      : "  " + pad(item.title, 34) + Style.yellow(reason))
            }
        }
        if !notFound.isEmpty { out("\n" + Style.dim("Nothing to clean in: \(notFound.joined(separator: ", "))")) }
        for notice in result.notices { out(Style.yellow("Note: ") + notice) }

        guard !targets.isEmpty else {
            out(Style.green("Nothing to do."))
            return 0
        }
        if options.dryRun {
            out("\n" + Style.dim("Dry run: nothing was changed."))
            return 0
        }
        if !options.assumeYes {
            guard isatty(STDIN_FILENO) != 0 else {
                printError("Add --yes to clean without being asked, or --dry-run to only look.")
                return 1
            }
            let question = [removals.isEmpty ? nil : verb(for: removals, mode: mode),
                            tasks.isEmpty ? nil : "run \(tasks.count == 1 ? "1 task" : "\(tasks.count) tasks")"]
                .compactMap(\.self).joined(separator: " and ")
            print("\n\(question.capitalizedFirst)? [y/N] ", terminator: "")
            guard let answer = readLine()?.lowercased(), answer == "y" || answer == "yes" else {
                out("Nothing was changed.")
                return 0
            }
        }
        if targets.contains(where: \.action.needsAdministrator) {
            out(Style.dim("macOS will ask for your password."))
        }

        // Files first, then commands like emptying the Trash (which takes what was just moved
        // there), then tasks, so a cache rebuild doesn't race with clearing it.
        let ordered = removals.filter { !$0.action.isCommand } + removals.filter(\.action.isCommand) + tasks
        var cleaned = CleanResult(mode: mode)
        for (index, item) in ordered.enumerated() {
            Progress.show("[\(index + 1)/\(targets.count)] \(item.isTask ? "Running" : "Removing") \(item.title)…")
            let one = await Remover(allowedRoots: cleaner.allowedRoots, mode: mode).clean([item])
            cleaned.removed += one.removed
            cleaned.failures += one.failures
        }
        Progress.clear()

        out("")
        if !cleaned.removedFiles.isEmpty {
            let emptiedTrash = cleaned.removed.contains { $0.categoryID == Category.heldSpace && $0.title == "Trash" }
            let inTrash = emptiedTrash ? 0 : cleaned.bytesInTrash
            if inTrash > 0 {
                out(Style.green("✓") + " Moved \(bytes(inTrash)) to the Trash. Empty it to free the space"
                      + Style.dim(" (stache maintenance run --only trash)") + ".")
            }
            let freed = cleaned.bytes - inTrash
            if freed > 0 { out(Style.green("✓") + " Freed \(bytes(freed)).") }
            if inTrash == 0 && freed == 0 { out(Style.green("✓") + " Removed \(cleaned.removedFiles.count) items.") }
        }
        for task in cleaned.tasksRun { out(Style.green("✓") + " \(task.title)") }
        for failure in cleaned.failures {
            out(Style.red("✗") + " \(failure.item.title): \(failure.message)")
        }
        return cleaned.failures.isEmpty ? 0 : 1
    }

    /// "move 3 items to the Trash", "delete 3 items", or "move 3 items to the Trash and delete 1".
    /// Commands, like emptying the Trash, always delete, whatever the mode.
    static func verb(for items: [CleanableItem], mode: RemovalMode) -> String {
        func count(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
        let toTrash = mode == .trash ? items.count(where: { !$0.action.isCommand }) : 0
        let deleted = items.count - toTrash
        switch (toTrash, deleted) {
        case (0, _): return "delete \(count(deleted))"
        case (_, 0): return "move \(count(toTrash)) to the Trash"
        default: return "move \(count(toTrash)) to the Trash and delete \(deleted)"
        }
    }
}

struct UsageError: Error {
    var message: String
    init(_ message: String) { self.message = message }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
