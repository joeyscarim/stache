import Foundation
import StacheKit

/// `stache updates`: which apps have a Sparkle or App Store update waiting, and what Homebrew
/// would upgrade. Reads each app's update feed, asks the App Store and `brew outdated`, and
/// changes nothing; updates are installed from the update pages in the app.
enum UpdatesCommand {
    static func run(_ arguments: [String]) async -> Int32 {
        var channel = ReleaseChannel.stable
        for argument in arguments {
            switch argument {
            case "--beta": channel = .beta
            default:
                printError("Unknown option “\(argument)”. `updates` takes only --beta.")
                return 64
            }
        }
        let homebrew = HomebrewUpdates()
        // Homebrew answers from its own list, so ask while the Sparkle feeds download.
        async let brewUpdates: [BrewUpdate]? = homebrew.isInstalled ? try? await homebrew.outdated() : nil
        // The App Store answers in one or two requests, so ask alongside too.
        async let storeUpdates = checkAppStore()

        let checker = AppUpdates()
        let apps = checker.sparkleApps()
        guard !apps.isEmpty else {
            out("No apps in /Applications or ~/Applications update with Sparkle.")
            printAppStore(await storeUpdates)
            printHomebrew(await brewUpdates)
            return 0
        }

        let start = Date()
        let results = Results()
        Progress.show("Checking \(apps.count) apps that update with Sparkle…")
        await checker.checkAll(apps, channel: channel) { app, status in
            let done = await results.add(app, status)
            Progress.show("Checking \(apps.count) apps that update with Sparkle… \(done) of \(apps.count)")
        }
        Progress.clear()

        let all = await results.all
        let available = apps.compactMap { app in all[app.id]?.release.map { (app, $0) } }
        let upToDate = apps.filter { if case .upToDate = all[$0.id] { true } else { false } }
        let unavailable = apps.compactMap { app -> (SparkleApp, String)? in
            if case .unavailable(let reason) = all[app.id] { return (app, reason) }
            return nil
        }

        if available.isEmpty {
            out(Style.bold(Style.green("Everything's up to date.")) + Style.dim("  Checked \(apps.count) apps in \(seconds(since: start))"))
        } else {
            out(Style.bold("Updates available") + Style.dim(" (\(available.count))"))
            for (app, release) in available { out(line(app, release)) }
        }
        if !upToDate.isEmpty {
            out("\n" + Style.bold("Up to date") + Style.dim(" (\(upToDate.count))"))
            // A no-break space keeps each version with its app when the line wraps.
            out("  " + upToDate.map { "\($0.name)\u{00A0}\(Style.dim($0.displayVersion))" }.joined(separator: ", "))
        }
        if !unavailable.isEmpty {
            out("\n" + Style.bold("Couldn't check") + Style.dim(" (\(unavailable.count))"))
            for (app, reason) in unavailable {
                out(Terminal.isNarrow ? "  \(app.name)\n    \(Style.dim(reason))" : "  \(pad(app.name, 24))\(Style.dim(reason))")
            }
        }
        if !available.isEmpty {
            out("\n" + Style.dim("Update them from App Updates in the Stache app, or from each app's own menu."))
        }
        printAppStore(await storeUpdates)
        printHomebrew(await brewUpdates)
        return 0
    }

    private static func checkAppStore() async -> (apps: [AppStoreApp], statuses: [AppStoreApp.ID: AppStoreStatus]) {
        let store = AppStoreUpdates()
        let apps = store.storeApps()
        return (apps, await store.check(apps))
    }

    /// Apps from the Mac App Store with a newer version listed.
    private static func printAppStore(_ result: (apps: [AppStoreApp], statuses: [AppStoreApp.ID: AppStoreStatus])) {
        let (apps, statuses) = result
        guard !apps.isEmpty else { return }
        let available = apps.compactMap { app -> (AppStoreApp, AppStoreListing)? in
            if case .available(let listing)? = statuses[app.id] { return (app, listing) }
            return nil
        }
        let tooNew = apps.compactMap { app -> (AppStoreApp, AppStoreListing)? in
            if case .needsNewerMacOS(let listing)? = statuses[app.id] { return (app, listing) }
            return nil
        }
        let problems = Set(apps.compactMap { app -> String? in
            if case .unavailable(let reason)? = statuses[app.id] { return reason }
            return nil
        })
        out("")
        if available.isEmpty {
            out(Style.bold("App Store") + Style.dim(problems.isEmpty ? "  Everything's up to date. Checked \(apps.count) apps" : "  Couldn't check"))
        } else {
            out(Style.bold("App Store updates") + Style.dim(" (\(available.count))"))
            for (app, listing) in available {
                var details: [String] = []
                if let date = listing.date { details.append(date.formatted(date: .abbreviated, time: .omitted)) }
                if let size = listing.size { details.append(bytes(size)) }
                out(line(app.name, "\(app.version) → \(listing.version)", details))
            }
        }
        for (app, listing) in tooNew {
            out(Style.dim("  \(app.name) \(listing.version) is out, but needs macOS \(listing.minimumSystemVersion ?? "")"))
        }
        for problem in problems.sorted() { out("  " + Style.dim(problem)) }
        if !available.isEmpty {
            out("\n" + Style.dim("Update them in the App Store app, or from App Store Updates in the Stache app."))
        }
    }

    /// Apps and tools `brew outdated` lists, from Homebrew's last `brew update`.
    private static func printHomebrew(_ updates: [BrewUpdate]?) {
        guard let updates else { return }
        let shown = updates.filter { !$0.isDependency }
        let dependencies = updates.count - shown.count
        out("")
        guard !updates.isEmpty else {
            out(Style.bold("Homebrew") + Style.dim("  Nothing to upgrade, as of Homebrew's last update."))
            return
        }
        out(Style.bold("Homebrew updates") + Style.dim(" (\(shown.count))"))
        // Apps first, then tools, by brew's own names, like brew upgrade takes them.
        let rows = (shown.filter { $0.kind == .cask } + shown.filter { $0.kind == .formula }).map { item in
            (name: item.name,
             versions: "\(version(item.installedVersion)) → \(version(item.latestVersion))",
             note: item.isPinned ? Style.yellow("pinned") : item.needsPassword ? Style.yellow("needs password") : "")
        }
        let nameWidth = (rows.map(\.name.count).max() ?? 0) + 2
        let versionWidth = (rows.map(\.versions.count).max() ?? 0) + 2
        let fits = !Terminal.isNarrow && 2 + nameWidth + versionWidth + 14 <= Terminal.width
        for row in rows {
            if fits {
                out("  \(pad(row.name, nameWidth))\(Style.green(pad(row.versions, versionWidth)))\(row.note)")
            } else {
                out("  \(row.name)  \(Style.green(row.versions))" + (row.note.isEmpty ? "" : "  \(row.note)"))
            }
        }
        if dependencies > 0 {
            out(Style.dim("  and \(dependencies) \(dependencies == 1 ? "tool" : "tools") other tools need"))
        }
        out("\n" + Style.dim("As of Homebrew's last update. Run brew update first for the latest, then brew upgrade, or use All Apps and Homebrew Updates in the Stache app."))
    }

    /// Cask versions can carry a build after a comma: "17.0.21,17.70.111" shows as 17.0.21.
    private static func version(_ version: String) -> String {
        String(version.split(separator: ",").first ?? Substring(version))
    }

    private static func line(_ app: SparkleApp, _ release: SparkleRelease) -> String {
        var details: [String] = []
        if let date = release.date { details.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let size = release.downloadSize { details.append(bytes(size)) }
        if release.isBeta { details.append(Style.yellow("beta")) }
        if release.isCritical { details.append(Style.yellow("important")) }
        return line(app.name, "\(app.displayVersion) → \(release.displayVersion)", details)
    }

    private static func line(_ name: String, _ versions: String, _ details: [String]) -> String {
        let detail = Style.dim(details.joined(separator: " · "))
        if Terminal.isNarrow {
            return "  \(name)  \(Style.green(versions))" + (details.isEmpty ? "" : "\n    \(detail)")
        }
        return "  \(pad(name, 24))\(Style.green(pad(versions, 26)))\(detail)"
    }

    private actor Results {
        var all: [String: UpdateStatus] = [:]

        func add(_ app: SparkleApp, _ status: UpdateStatus) -> Int {
            all[app.id] = status
            return all.count
        }
    }
}
