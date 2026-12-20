import AppKit
import StacheKit
import SwiftUI

/// One page for every app: browse them, update the ones with an update (from Homebrew, the
/// app's Sparkle feed or the App Store), and uninstall the ones you don't use. Apps are listed
/// straight from their Info.plists; sizes fill in as the Uninstaller's scan measures them.
/// Shares the Uninstaller's state with its page, and Homebrew's with the Homebrew page.
struct AllAppsView: View {
    let model: AppModel
    @AppStorage("removalMode") private var removalMode: RemovalMode = .trash
    /// Every installed app, with when it was last opened. Quick to read, so it's read on every visit.
    @State private var listed: [Listed]?
    @State private var search = ""
    @State private var filter: Filter = .all
    @State private var sort: Sort = .name
    @State private var selection: Set<String> = []
    /// Apps waiting on the uninstall review sheet.
    @State private var removing: [CleanableItem] = []
    /// Apps waiting on "Quit and Update", because some are open.
    @State private var confirmingUpdate: [Entry] = []
    /// Why `brew uninstall --cask` didn't finish after an app was removed.
    @State private var brewProblem: String?
    /// Waiting on the confirmation to clear Homebrew's records of deleted apps.
    @State private var confirmingForget = false
    @State private var isForgetting = false

    enum Filter: String, CaseIterable, Identifiable {
        case all, updates, unused
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: "All"
            case .updates: "Updates"
            case .unused: "Unused"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case name, size, lastUsed
        var id: String { rawValue }
        var label: String {
            switch self {
            case .name: "Name"
            case .size: "Size"
            case .lastUsed: "Least Recently Used"
            }
        }
    }

    private var uninstaller: CleanerModel? { model.model(for: UninstallerCleaner().id) }
    private var sparkle: AppUpdatesModel { model.appUpdates }
    private var store: AppStoreUpdatesModel { model.appStoreUpdates }
    private var homebrew: HomebrewUpdatesModel { model.homebrewUpdates }

    var body: some View {
        content
            .navigationTitle("All Apps")
            .navigationSubtitle(subtitle)
            .searchable(text: $search, placement: .toolbar, prompt: "Search Apps")
            .toolbar {
                ToolbarItem {
                    Picker("Show", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .help("Unused shows apps not opened in six months")
                }
                ToolbarItem {
                    Menu {
                        Picker("Sort By", selection: $sort) {
                            ForEach(Sort.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                }
                ToolbarItem {
                    if isChecking {
                        ToolbarSpinner()
                    } else {
                        Button("Check for Updates", systemImage: "arrow.clockwise") { checkForUpdates() }
                            .help("Check Homebrew, every app's Sparkle feed and the App Store")
                    }
                }
            }
            .sheet(isPresented: Binding(get: { !removing.isEmpty }, set: { if !$0 { removing = [] } })) {
                let items = removing
                ReviewSheet(items: items, title: removeTitle(items), message: removeMessage(items),
                            confirmTitle: removalMode == .trash ? "Move to Trash" : "Delete",
                            isDestructive: true) { keeping, sizes in
                    Task { await uninstall(items, keeping: keeping, sizes: sizes) }
                }
            }
            .confirmationDialog(confirmUpdateTitle,
                                isPresented: Binding(get: { !confirmingUpdate.isEmpty }, set: { if !$0 { confirmingUpdate = [] } })) {
                Button(confirmingUpdate.count == 1 ? "Quit and Update" : "Quit and Update All") {
                    update(confirmingUpdate, confirmed: true)
                    confirmingUpdate = []
                }
                Button("Cancel", role: .cancel) { confirmingUpdate = [] }
            } message: {
                Text("Open apps quit, update and open again. An app with unsaved changes may ask you to save them first.")
            }
            .confirmationDialog(forgetTitle, isPresented: $confirmingForget) {
                Button("Remove from Homebrew") { Task { await forgetDeletedCasks() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(forgetMessage)
            }
            .alert("Homebrew Still Lists an App", isPresented: Binding(get: { brewProblem != nil }, set: { if !$0 { brewProblem = nil } })) {
                Button("OK") { brewProblem = nil }
            } message: {
                Text(brewProblem ?? "")
            }
            .task {
                uninstaller?.scanIfNeeded()
                await listApps()
                await homebrew.findCaskApps()
                await sparkle.findAppsIfNeeded()
                await store.findAppsIfNeeded()
            }
            // Coming back from the App Store, see which apps it updated.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                Task { await store.refreshInstalledVersions() }
            }
            #if DEBUG
            // STACHE_SNAPSHOT_SELECT=check checks for updates, for snapshots.
            .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
                if note.object as? String == "check" { checkForUpdates() }
            }
            #endif
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if listed == nil {
            ProgressView()
        } else {
            list
        }
    }

    private var list: some View {
        let shown = shownEntries
        let withUpdates = shown.filter(hasUpdate)
        let others = shown.filter { !hasUpdate($0) }
        return List(selection: $selection) {
            Section {
                Header(appCount: entries.count, totalSize: isMeasuring ? nil : entries.reduce(0) { $0 + ($1.size ?? 0) },
                       updateCount: updateCount, hasChecked: hasChecked, isChecking: isChecking,
                       checkForUpdates: checkForUpdates, updateAll: updateAll)
            }
            .listRowSeparator(.hidden)
            .selectionDisabled()

            if !checkProblems.isEmpty {
                Section {
                    ForEach(checkProblems, id: \.self) { problem in
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
                .selectionDisabled()
            }
            if !withUpdates.isEmpty {
                Section("Updates Available") {
                    ForEach(withUpdates) { row($0) }
                }
            }
            if !others.isEmpty {
                Section(withUpdates.isEmpty ? sectionTitle : "Other Apps") {
                    ForEach(others) { row($0) }
                }
            }
            if shown.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                    .selectionDisabled()
            }
            if filter == .all, search.isEmpty, leftovers != nil || !homebrew.deletedCaskApps.isEmpty {
                Section {
                    if !homebrew.deletedCaskApps.isEmpty {
                        DeletedCasksRow(casks: homebrew.deletedCaskApps, isWorking: isForgetting) {
                            confirmingForget = true
                        }
                    }
                    if let leftovers {
                        LeftoversRow(count: leftovers.count, size: leftovers.size) {
                            model.selectedPage = .cleaner(UninstallerCleaner().id)
                        }
                    }
                }
                .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .disabled(uninstaller?.isCleaning == true)
        .contextMenu(forSelectionType: String.self) { ids in
            let picked = entries.filter { ids.contains($0.id) }
            if picked.count == 1, let entry = picked.first {
                Button("Open \(entry.name)") { NSWorkspace.shared.open(entry.url) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }
                if let listing = entry.storeApp.flatMap({ store.statuses[$0.id]?.listing }) {
                    Button("Show in App Store") { NSWorkspace.shared.open(listing.storeURL) }
                }
                Divider()
            }
            let updatable = picked.filter(hasUpdate)
            if !updatable.isEmpty {
                Button(updatable.count == 1 ? "Update" : "Update \(updatable.count) Apps") { update(updatable) }
            }
            let removable = picked.compactMap(\.item).filter(\.isSelectable)
            Button(removable.count > 1 ? "Uninstall \(removable.count) Apps…" : "Uninstall…") { removing = removable }
                .disabled(removable.isEmpty)
        } primaryAction: { ids in
            for entry in entries where ids.contains(entry.id) { NSWorkspace.shared.open(entry.url) }
        }
        .onDeleteCommand {
            let removable = entries.filter { selection.contains($0.id) }.compactMap(\.item).filter(\.isSelectable)
            if !removable.isEmpty { removing = removable }
        }
    }

    private func row(_ entry: Entry) -> some View {
        AppRow(entry: entry, sparkle: sparkle, store: store, homebrew: homebrew,
               isChecking: isChecking, isMeasuring: isMeasuring,
               onUpdate: { update([entry]) },
               onUninstall: { if let item = entry.item { removing = [item] } })
            .tag(entry.id)
    }

    // MARK: Apps

    struct Listed: Sendable {
        var app: UninstallerCleaner.InstalledApp
        var lastUsed: Date?
    }

    /// An installed app, with its size and what removing it takes once the Uninstaller has
    /// measured it, and what the update checkers know about it.
    struct Entry: Identifiable {
        var app: UninstallerCleaner.InstalledApp
        var lastUsed: Date?
        /// Nil until the Uninstaller's scan has measured the app.
        var item: CleanableItem?
        var sparkleApp: SparkleApp?
        var storeApp: AppStoreApp?
        /// The Homebrew cask that installed it.
        var cask: BrewCask?
        var id: String { app.id }
        var name: String { app.name }
        var url: URL { app.url }
        var size: Int64? { item?.usage.allocated }
    }

    private func listApps() async {
        let cleaner = UninstallerCleaner()
        listed = await Task.detached(priority: .userInitiated) {
            cleaner.installedApps().map { Listed(app: $0, lastUsed: Spotlight.lastUsed($0.url)) }
        }.value
    }

    private var entries: [Entry] {
        let items = Dictionary((uninstaller?.items ?? []).filter { $0.categoryID == UninstallerCleaner.Category.apps }
            .map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let sparkleApps = Dictionary(sparkle.apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let storeApps = Dictionary(store.apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (listed ?? []).map { listed in
            let item = items[listed.app.id]
            return Entry(app: listed.app, lastUsed: item?.lastUsed ?? listed.lastUsed, item: item,
                         sparkleApp: sparkleApps[listed.app.id], storeApp: storeApps[listed.app.id],
                         cask: homebrew.caskApps[listed.app.url.standardizedFileURL.path])
        }
    }

    /// True while the Uninstaller is still measuring apps.
    private var isMeasuring: Bool { uninstaller?.hasScanned != true }

    private var shownEntries: [Entry] {
        let cutoff = Calendar.current.date(byAdding: .month, value: -6, to: .now) ?? .distantPast
        let terms = search.trimmingCharacters(in: .whitespaces)
        return entries
            .filter { terms.isEmpty || $0.name.localizedStandardContains(terms) }
            .filter { entry in
                switch filter {
                case .all: true
                case .updates: hasUpdate(entry) || isUpdated(entry)
                case .unused: entry.lastUsed.map { $0 < cutoff } ?? false
                }
            }
            .sorted { a, b in
                switch sort {
                case .name:
                    a.name.localizedStandardCompare(b.name) == .orderedAscending
                case .size:
                    // Apps not measured yet go last.
                    (a.size ?? -1) > (b.size ?? -1)
                case .lastUsed:
                    (a.lastUsed ?? .distantPast) < (b.lastUsed ?? .distantPast)
                }
            }
    }

    private func hasUpdate(_ entry: Entry) -> Bool {
        if let update = homebrew.update(forAppAt: entry.url), !update.isPinned,
           homebrew.states[update.id] != .updated { return true }
        if let app = entry.sparkleApp, sparkle.statuses[app.id]?.release != nil,
           sparkle.installs[app.id] != .updated { return true }
        if let app = entry.storeApp, store.statuses[app.id]?.isAvailable == true { return true }
        return false
    }

    private func isUpdated(_ entry: Entry) -> Bool {
        if let update = homebrew.update(forAppAt: entry.url), homebrew.states[update.id] == .updated { return true }
        if let app = entry.sparkleApp, sparkle.installs[app.id] == .updated { return true }
        if let app = entry.storeApp, store.updated.contains(app.id) { return true }
        return false
    }

    private var leftovers: (count: Int, size: Int64)? {
        guard let items = uninstaller?.items.filter({ $0.categoryID == UninstallerCleaner.Category.leftovers }),
              !items.isEmpty else { return nil }
        return (items.count, items.reduce(0) { $0 + $1.usage.allocated })
    }

    // MARK: Updating

    private var isChecking: Bool { sparkle.isChecking || store.isChecking || homebrew.isChecking }
    private var hasChecked: Bool { sparkle.lastChecked != nil || store.lastChecked != nil || homebrew.lastChecked != nil }
    private var updateCount: Int { entries.filter(hasUpdate).count }

    /// Why some apps couldn't be checked, which their rows don't show.
    private var checkProblems: [String] {
        guard !isChecking else { return [] }
        var lines: [String] = []
        if let problem = homebrew.problem { lines.append("Homebrew: \(problem)") }
        if let problem = store.problem { lines.append("App Store: \(problem)") }
        let unchecked = sparkle.unavailable.map(\.name) + (store.problem == nil ? store.unavailable.map(\.name) : [])
        if !unchecked.isEmpty {
            lines.append("Couldn't check \(unchecked.sorted().formatted(.list(type: .and))) for updates.")
        }
        return lines
    }

    private func checkForUpdates() {
        sparkle.checkForUpdates()
        store.checkForUpdates()
        // Homebrew's check also covers its command-line tools, for the Homebrew page.
        if homebrew.isInstalled {
            homebrew.checkForUpdates()
            Task { await homebrew.findCaskApps() }
        }
    }

    private func updateAll() {
        update(entries.filter(hasUpdate))
    }

    /// Homebrew and Sparkle updates install here, one queue each. App Store updates open the
    /// App Store: one app's page, or its Updates page for several. An app from a Homebrew cask
    /// updates with brew, so Homebrew's record stays right, even when it has a Sparkle feed too.
    private func update(_ picked: [Entry], confirmed: Bool = false) {
        let brewItems = picked.compactMap { homebrew.update(forAppAt: $0.url) }.filter(homebrew.upgradable.contains)
        let brewPaths = Set(brewItems.compactMap { $0.appURL?.standardizedFileURL.path })
        let installable = Set(sparkle.installable.map(\.id))
        let sparkleApps = picked.filter { !brewPaths.contains($0.url.standardizedFileURL.path) }
            .compactMap(\.sparkleApp).filter { installable.contains($0.id) }

        if !confirmed {
            let storeApps = picked.compactMap(\.storeApp).filter { store.statuses[$0.id]?.isAvailable == true }
            if storeApps.count == 1 {
                store.openInStore(storeApps[0])
            } else if storeApps.count > 1 {
                store.openUpdatesPage()
            }
            // Updating quits an open app, so ask first.
            if sparkleApps.contains(where: sparkle.isRunning) || brewItems.contains(where: homebrew.isRunning) {
                confirmingUpdate = picked.filter { $0.storeApp == nil }
                return
            }
        }
        if !sparkleApps.isEmpty { sparkle.update(sparkleApps) }
        if !brewItems.isEmpty { homebrew.update(brewItems) }
    }

    private var confirmUpdateTitle: String {
        let running = confirmingUpdate.filter { Self.isRunning($0.url) }
        return running.count == 1 ? "Quit \(running[0].name) to update it?" : "Quit \(running.count) apps to update them?"
    }

    static func isRunning(_ url: URL) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == url.standardizedFileURL }
    }

    // MARK: Uninstalling

    private func uninstall(_ items: [CleanableItem], keeping: [String: Set<URL>], sizes: [URL: DiskUsage]) async {
        guard let uninstaller else { return }
        // Borrow the Uninstaller page's selection, then put back what's still there.
        let previous = uninstaller.selection
        uninstaller.selection = Set(items.map(\.id))
        await uninstaller.cleanSelected(mode: removalMode, keeping: keeping, sizes: sizes)
        await forgetCasks(of: items)
        let remaining = Set(uninstaller.items.map(\.id))
        uninstaller.selection = previous.intersection(remaining)
        selection = selection.intersection(remaining)
        await listApps()
        await sparkle.findApps()
        await store.findApps()
    }

    /// Tells Homebrew about apps from casks that are gone now, so `brew list` and `brew upgrade`
    /// stop counting them. An app kept in the review sheet is still there, so its cask is left alone.
    private func forgetCasks(of items: [CleanableItem]) async {
        let ids = Set(items.map(\.id))
        let removed = entries.filter { ids.contains($0.id) && !FileManager.default.fileExists(atPath: $0.url.path) }
        var problems: [String] = []
        for cask in Set(removed.compactMap(\.cask)) {
            switch await homebrew.forget(cask) {
            case .done:
                break
            case .needsPassword:
                problems.append("brew uninstall --cask \(cask.token) needs your password. Run it in Terminal to finish.")
            case .failed(let message):
                problems.append("brew uninstall --cask \(cask.token) didn't finish: \(message)")
            }
        }
        if !problems.isEmpty {
            brewProblem = (problems + ["The apps themselves were removed."]).joined(separator: "\n\n")
        }
    }

    private var forgetTitle: String {
        let casks = homebrew.deletedCaskApps
        return casks.count == 1 ? "Remove \(casks[0].name) from Homebrew?" : "Remove \(casks.count) deleted apps from Homebrew?"
    }

    private var forgetMessage: String {
        let commands = homebrew.deletedCaskApps.map { "brew uninstall --cask \($0.token)" }.formatted(.list(type: .and))
        return "The apps are already gone. This runs \(commands), so brew list and brew upgrade stop counting them."
    }

    /// `brew uninstall --cask` for every cask whose app is gone, then scans the Homebrew page again.
    private func forgetDeletedCasks() async {
        isForgetting = true
        defer { isForgetting = false }
        var problems: [String] = []
        for cask in homebrew.deletedCaskApps {
            switch await homebrew.forget(cask) {
            case .done: break
            case .needsPassword: problems.append("brew uninstall --cask \(cask.token) needs your password. Run it in Terminal.")
            case .failed(let message): problems.append("brew uninstall --cask \(cask.token) didn't finish: \(message)")
            }
        }
        if !problems.isEmpty { brewProblem = problems.joined(separator: "\n\n") }
        model.model(for: HomebrewCleaner().id)?.scan()
    }

    private func removeTitle(_ items: [CleanableItem]) -> String {
        let size = items.reduce(Int64(0)) { $0 + $1.usage.allocated }.bytesText
        let what = items.count == 1 ? items[0].title : "\(items.count) apps"
        return removalMode == .trash ? "Move \(what) (\(size)) to the Trash?" : "Delete \(what) (\(size))?"
    }

    private func removeMessage(_ items: [CleanableItem]) -> String {
        var lines = [removalMode == .trash
            ? "Each app goes to the Trash with its settings, caches and saved data."
            : "Each app is deleted with its settings, caches and saved data. This can't be undone."]
        let ids = Set(items.map(\.id))
        let casks = entries.filter { ids.contains($0.id) }.compactMap(\.cask)
        if !casks.isEmpty {
            let commands = casks.map { "brew uninstall --cask \($0.token)" }.formatted(.list(type: .and))
            lines.append("Homebrew installed \(casks.count == 1 ? "it" : "some of these"), so Stache then runs \(commands) to keep Homebrew's list right.")
        }
        return lines.joined(separator: "\n\n")
    }

    // MARK: Text

    private var subtitle: String {
        guard listed != nil else { return "" }
        if isChecking { return "Checking for updates…" }
        var parts = [entries.count == 1 ? "1 app" : "\(entries.count) apps"]
        if hasChecked {
            parts.append(updateCount == 0 ? "everything's up to date" : updateCount == 1 ? "1 update" : "\(updateCount) updates")
        }
        return parts.joined(separator: " · ")
    }

    private var sectionTitle: String {
        switch filter {
        case .all: "Apps"
        case .updates: "Updated"
        case .unused: "Not Opened in Six Months"
        }
    }

    private var emptyText: String {
        if !search.isEmpty { return "No apps match \u{201C}\(search)\u{201D}." }
        switch filter {
        case .all: return "No apps found in Applications."
        case .updates: return hasChecked ? "Everything's up to date." : "Check for updates to see which apps have one."
        case .unused: return "Every app has been opened in the last six months."
        }
    }
}

/// The top of the page: how many apps and how much space, and Check for Updates or Update All.
private struct Header: View {
    let appCount: Int
    /// Nil while sizes are still being measured.
    let totalSize: Int64?
    let updateCount: Int
    let hasChecked: Bool
    let isChecking: Bool
    let checkForUpdates: () -> Void
    let updateAll: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(appCount) apps · \(totalSize?.bytesText ?? "measuring sizes…")")
                    .font(.headline)
                Text("Updates come from Homebrew, each app's own update feed or the App Store. Uninstalling removes an app with its settings, caches and support files. Size includes those.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if !hasChecked && !isChecking {
                Button("Check for Updates", action: checkForUpdates)
                    .buttonStyle(.borderedProminent)
            } else if updateCount > 1 {
                Button("Update All", action: updateAll)
                    .buttonStyle(.borderedProminent)
                    .disabled(isChecking)
            }
        }
        .padding(.vertical, 8)
    }
}

private struct AppRow: View {
    let entry: AllAppsView.Entry
    let sparkle: AppUpdatesModel
    let store: AppStoreUpdatesModel
    let homebrew: HomebrewUpdatesModel
    let isChecking: Bool
    let isMeasuring: Bool
    let onUpdate: () -> Void
    let onUninstall: () -> Void
    @State private var isHovered = false
    @State private var showsNotes = false

    private var item: CleanableItem? { entry.item }
    private var brewUpdate: BrewUpdate? { homebrew.update(forAppAt: entry.url) }
    private var brewState: HomebrewUpdatesModel.State? { brewUpdate.flatMap { homebrew.states[$0.id] } }
    private var sparkleRelease: SparkleRelease? { entry.sparkleApp.flatMap { sparkle.statuses[$0.id]?.release } }
    private var install: AppUpdatesModel.InstallState? { entry.sparkleApp.flatMap { sparkle.installs[$0.id] } }
    private var storeListing: AppStoreListing? {
        guard let app = entry.storeApp, store.statuses[app.id]?.isAvailable == true else { return nil }
        return store.statuses[app.id]?.listing
    }
    private var storeUpdated: Bool { entry.storeApp.map { store.updated.contains($0.id) } ?? false }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.url.path))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .lineLimit(1)
                    if entry.storeApp != nil {
                        BadgeView(badge: Badge("App Store", help: "Updates come from the App Store. You can download it again there."))
                    }
                    if let cask = entry.cask {
                        BadgeView(badge: Badge("Homebrew", help: cask.autoUpdates
                            ? "Installed with brew install --cask \(cask.token). It updates itself, so Homebrew leaves updates to the app."
                            : "Installed with brew install --cask \(cask.token). Updates come from brew upgrade."))
                    }
                    if entry.sparkleApp != nil, entry.cask.map(\.autoUpdates) ?? true {
                        BadgeView(badge: Badge("Sparkle", help: "Updates come from the app's own update feed, which Stache can install."))
                    }
                }
                detail
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            updateControl
                .controlSize(.small)
            VStack(alignment: .trailing, spacing: 2) {
                if let size = entry.size {
                    Text(size.bytesText)
                        .monospacedDigit()
                } else if isMeasuring {
                    ProgressView()
                        .controlSize(.mini)
                        .help("Measuring \(entry.name) and its files…")
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
                if let lastUsed = entry.lastUsed {
                    Text(lastUsed, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Last opened \(lastUsed.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    Text("Never opened")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 80, alignment: .trailing)
            Button("Uninstall \(entry.name)", systemImage: "trash", action: onUninstall)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .disabled(item?.isSelectable != true)
                .help(uninstallHelp)
                .opacity(isHovered ? 1 : 0.35)
        }
        .padding(.vertical, 3)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder private var detail: some View {
        if let brewUpdate, brewState != nil || !brewUpdate.isPinned {
            brewDetail(brewUpdate)
        } else if case .updated? = install, let app = entry.sparkleApp {
            Text("Updated to \(app.displayVersion)")
        } else if storeUpdated, let app = entry.storeApp {
            Text("Updated to \(app.version)")
        } else if case .failed(let message)? = install {
            Text(message).foregroundStyle(.red)
        } else if let release = sparkleRelease, let app = entry.sparkleApp {
            Text(line(from: app.displayVersion, to: release.displayVersion, date: release.date, size: release.downloadSize,
                      isBeta: release.isBeta))
        } else if let listing = storeListing, let app = entry.storeApp {
            Text(line(from: app.version, to: listing.version, date: listing.date, size: listing.size))
        } else {
            Text(versionLine)
        }
    }

    /// "Version 1.2 · 3 related items" once measured, or just the version.
    private var versionLine: String {
        if let subtitle = item?.subtitle { return subtitle }
        return entry.app.version.map { "Version \($0)" } ?? ""
    }

    private var uninstallHelp: String {
        guard let item else { return "Measuring \(entry.name) and its files…" }
        return item.disabledReason ?? "Uninstall \(entry.name) and its settings, caches and support files"
    }

    private func line(from installed: String, to latest: String, date: Date?, size: Int64?, isBeta: Bool = false) -> String {
        var parts = ["\(installed) → \(latest)"]
        if isBeta { parts.append("Beta") }
        if let date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let size { parts.append(size.bytesText) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func brewDetail(_ update: BrewUpdate) -> some View {
        switch brewState {
        case .updated?:
            Text("Updated to \(Self.caskVersion(update.latestVersion)) with Homebrew")
        case .failed(let message)?:
            Text(message).foregroundStyle(.red)
        case .needsPassword?:
            Text("brew needs your password for this one. Paste the command into Terminal.")
                .foregroundStyle(.orange)
        default:
            let line = "\(Self.caskVersion(update.installedVersion)) → \(Self.caskVersion(update.latestVersion)) · Homebrew"
            Text(update.needsPassword ? line + " · Asks for your password" : line)
        }
    }

    /// Cask versions can carry a build after a comma: "4.4.1,20261204.4" → "4.4.1".
    static func caskVersion(_ version: String) -> String {
        String(version.split(separator: ",").first ?? Substring(version))
    }

    @ViewBuilder private func brewControl(_ update: BrewUpdate) -> some View {
        switch brewState {
        case .waiting?, .upgrading?:
            HStack(spacing: 8) {
                Text(brewState == .waiting ? "Waiting" : "Updating")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            }
        case .updated?:
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .needsPassword?:
            copyCommandButton(update)
        default:
            if update.needsPassword {
                copyCommandButton(update)
            } else {
                Button(brewState == nil ? "Update" : "Try Again") {
                    homebrew.dismissFailure(for: update)
                    onUpdate()
                }
                .buttonStyle(.borderedProminent)
                .help("Run \(update.commandLine)")
                .disabled(isChecking)
            }
        }
    }

    private func copyCommandButton(_ update: BrewUpdate) -> some View {
        Button("Copy Command") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(update.commandLine, forType: .string)
        }
        .help("Copies \(update.commandLine) to paste into Terminal, where brew can ask for your password")
    }

    /// A small button that shows what's new in a popover.
    private func notesButton(@ViewBuilder content: @escaping () -> ReleaseNotes) -> some View {
        Button("Release Notes", systemImage: "doc.text") { showsNotes = true }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .help("What's new in this version")
            .popover(isPresented: $showsNotes, arrowEdge: .bottom, content: content)
    }

    @ViewBuilder private var updateControl: some View {
        if let brewUpdate, !brewUpdate.isPinned || brewState != nil {
            brewControl(brewUpdate)
        } else if let install, install.isActive {
            InstallProgress(state: install)
        } else if case .updated? = install {
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if storeUpdated {
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if let release = sparkleRelease, let app = entry.sparkleApp {
            HStack(spacing: 8) {
                if release.notes != nil {
                    notesButton {
                        ReleaseNotes(title: release.title ?? "\(app.name) \(release.displayVersion)",
                                     text: ReleaseNotes.text(release))
                    }
                } else if let url = release.releaseNotesURL ?? release.infoURL {
                    Button("Release Notes", systemImage: "doc.text") { NSWorkspace.shared.open(url) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Open the release notes on the developer's website")
                }
                if release.isInformationOnly(installedVersion: app.version) {
                    if let url = release.infoURL ?? release.downloadURL {
                        Button("Get Update") { NSWorkspace.shared.open(url) }
                            .help("This version is only available from the developer's website")
                    }
                } else {
                    Button(install == nil ? "Update" : "Try Again") {
                        sparkle.dismissFailure(for: app)
                        onUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isChecking)
                }
            }
        } else if let listing = storeListing {
            HStack(spacing: 8) {
                if let notes = listing.notes {
                    notesButton {
                        ReleaseNotes(title: "\(entry.name) \(listing.version)", text: AttributedString(notes))
                    }
                }
                Button("Update", action: onUpdate)
                    .buttonStyle(.borderedProminent)
                    .help("Open \(entry.name) in the App Store, where its Update button is")
                    .disabled(isChecking)
            }
        } else if isChecking, isCheckedApp, !hasStatus {
            ProgressView().controlSize(.small)
        }
    }

    private var isCheckedApp: Bool { entry.sparkleApp != nil || entry.storeApp != nil || entry.cask != nil }
    private var hasStatus: Bool {
        if homebrew.isChecking, entry.cask != nil { return false }
        if let app = entry.sparkleApp { return sparkle.statuses[app.id] != nil }
        if let app = entry.storeApp { return store.statuses[app.id] != nil }
        return false
    }
}

/// Apps installed with Homebrew and deleted outside it, which Homebrew still lists.
private struct DeletedCasksRow: View {
    let casks: [BrewCask]
    let isWorking: Bool
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "questionmark.app.dashed")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(casks.count == 1 ? "Homebrew still lists 1 deleted app" : "Homebrew still lists \(casks.count) deleted apps")
                Text(casks.map(\.name).formatted(.list(type: .and)) + " · brew upgrade keeps trying to update them")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            if isWorking {
                ProgressView().controlSize(.small)
            } else {
                Button("Remove from Homebrew…", action: remove)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
    }
}

/// Files left by apps that are gone, which the Uninstaller page lists.
private struct LeftoversRow: View {
    let count: Int
    let size: Int64
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "questionmark.folder")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(count == 1 ? "Leftovers from 1 deleted app" : "Leftovers from \(count) deleted apps")
                Text("Settings, caches and saved data that stayed behind · \(size.bytesText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Review…", action: open)
                .controlSize(.small)
        }
        .padding(.vertical, 3)
    }
}

/// A Sparkle update's progress: waiting, downloading, unpacking or installing.
private struct InstallProgress: View {
    let state: AppUpdatesModel.InstallState

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let fraction {
                ProgressView(value: fraction).frame(width: 90)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var label: String {
        switch state {
        case .waiting: "Waiting"
        case .downloading: "Downloading"
        case .extracting: "Unpacking"
        case .installing: "Installing"
        case .updated, .failed: ""
        }
    }

    private var fraction: Double? {
        switch state {
        case .downloading(let progress): progress
        case .extracting(let progress): progress
        default: nil
        }
    }
}

/// What's new in an update: from the app's Sparkle feed (HTML, Markdown or plain text) or the
/// App Store's "What's New" (plain text).
private struct ReleaseNotes: View {
    let title: String
    let text: AttributedString

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                Text(text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 420, height: 320)
    }

    static func text(_ release: SparkleRelease) -> AttributedString {
        let notes = release.notes ?? ""
        switch release.notesFormat?.lowercased() {
        case "plain-text":
            return AttributedString(notes)
        case "markdown":
            return (try? AttributedString(markdown: notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(notes)
        default:
            return html(notes) ?? AttributedString(notes)
        }
    }

    /// HTML as styled text in the system font, without the page's own fonts and colors.
    private static func html(_ html: String) -> AttributedString? {
        let styled = "<style>body { font: -apple-system-body; }</style>" + html
        guard let data = styled.data(using: .utf8),
              let string = try? NSMutableAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil) else { return nil }
        let range = NSRange(location: 0, length: string.length)
        string.removeAttribute(.foregroundColor, range: range)
        string.removeAttribute(.backgroundColor, range: range)
        while string.string.hasSuffix("\n") {
            string.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
        }
        return try? AttributedString(string, including: \.appKit)
    }
}
