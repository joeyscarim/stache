import AppKit
import Observation
import StacheKit

/// The state of one cleaner's page: what it found, what's selected, and cleaning.
@Observable
final class CleanerModel: Identifiable {
    enum Phase: Equatable {
        case idle
        case scanning
        case scanned(Date)
    }

    struct Section: Identifiable {
        var category: CleanCategory
        var items: [CleanableItem]
        /// The items as listed: each on its own, or gathered under its group's row.
        var rows: [Row] = []
        var id: String { category.id }
        var total: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
        var selectableIDs: [CleanableItem.ID] { items.filter(\.isSelectable).map(\.id) }
        /// Upkeep tasks, like rebuilding Launch Services: they're run, not removed.
        var isTasks: Bool { !items.isEmpty && items.allSatisfy(\.isTask) }
    }

    /// One line in a category: an item, or a group that opens to show its items.
    enum Row: Identifiable {
        case item(CleanableItem)
        case group(ItemGroup, [CleanableItem])

        var id: String {
            switch self {
            case .item(let item): item.id
            case .group(let group, _): "group:" + group.id
            }
        }

        var items: [CleanableItem] {
            switch self {
            case .item(let item): [item]
            case .group(_, let items): items
            }
        }

        fileprivate var title: String {
            switch self {
            case .item(let item): item.title
            case .group(let group, _): group.title
            }
        }

        fileprivate var size: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
        /// A group was last used when its most recently used item was.
        fileprivate var lastUsed: Date? { items.compactMap(\.lastUsed).max() }
    }

    enum SortOrder: String, CaseIterable, Identifiable {
        case size, leastRecentlyUsed, name
        var id: String { rawValue }
        var label: String {
            switch self {
            case .size: "Size"
            case .leastRecentlyUsed: "Least Recently Used"
            case .name: "Name"
            }
        }
    }

    let cleaner: any Cleaner
    var id: String { cleaner.id }
    var sortOrder: SortOrder = .size

    private(set) var items: [CleanableItem] = []
    private(set) var phase: Phase = .idle
    private(set) var notices: [String] = []
    private(set) var isCleaning = false
    var selection: Set<CleanableItem.ID> = []
    var lastResult: CleanResult?
    /// Changes when the list should be rebuilt from scratch (after a scan or a clean),
    /// which sidesteps stale row heights in AppKit's table.
    private(set) var listGeneration = 0
    /// Categories opened to show their items. All start closed.
    private(set) var expanded: Set<CleanCategory.ID> = []
    /// Groups opened to show their items. All start closed.
    private(set) var expandedGroups: Set<ItemGroup.ID> = []

    /// Called after every clean, so the app can refresh disk space and its running total.
    var onClean: ((CleanResult) -> Void)?

    private var scanTask: Task<Void, Never>?

    init(cleaner: any Cleaner) {
        self.cleaner = cleaner
    }

    // MARK: Scanning

    var isScanning: Bool { phase == .scanning }

    func scanIfNeeded() {
        if phase == .idle { scan() }
    }

    func scan() {
        scanTask?.cancel()
        items = []
        notices = []
        selection = []
        phase = .scanning
        scanTask = Task {
            // Items arrive in bursts; adding them a few times a second keeps the list
            // from re-laying out for every single one.
            var pending: [CleanableItem] = []
            var lastFlush = ContinuousClock.now - .seconds(1)
            for await event in cleaner.scan() {
                switch event {
                case .item(let item): pending.append(item)
                case .notice(let notice): notices.append(notice)
                }
                if ContinuousClock.now - lastFlush > .milliseconds(150) {
                    items.append(contentsOf: pending)
                    pending = []
                    lastFlush = .now
                }
            }
            guard !Task.isCancelled else { return }
            items.append(contentsOf: pending)
            phase = .scanned(.now)
            listGeneration += 1
        }
    }

    // MARK: Lists and totals

    /// Every category in the cleaner's order, each sorted by the chosen order. Empty ones
    /// are kept, so the page always shows everything it checks, but they sit below the ones
    /// with something in them.
    var sections: [Section] {
        let byCategory = Dictionary(grouping: items, by: \.categoryID)
        let sections = cleaner.categories.map { category in
            let items = byCategory[category.id] ?? []
            // Tasks have no size or date, so they keep a steady order by name.
            let isTasks = items.allSatisfy(\.isTask)
            let byName: (Row, Row) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            let order = isTasks ? byName : areInOrder
            var groups: [ItemGroup: [CleanableItem]] = [:]
            var rows: [Row] = []
            for item in items {
                if let group = item.group { groups[group, default: []].append(item) } else { rows.append(.item(item)) }
            }
            rows += groups.map { group, items in .group(group, items.map(Row.item).sorted(by: order).flatMap(\.items)) }
            rows.sort(by: order)
            return Section(category: category, items: rows.flatMap(\.items), rows: rows)
        }
        return sections.filter { !$0.items.isEmpty } + sections.filter(\.items.isEmpty)
    }

    private func areInOrder(_ a: Row, _ b: Row) -> Bool {
        switch sortOrder {
        case .size:
            return a.size > b.size
        case .leastRecentlyUsed:
            // Never-used and unknown dates first, then oldest.
            return (a.lastUsed ?? .distantPast, b.size) < (b.lastUsed ?? .distantPast, a.size)
        case .name:
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    var totalFound: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
    /// What removing everything on the page would free, apps included.
    var totalFoundReclaimable: Int64 { items.reduce(0) { $0 + $1.usage.reclaimable } }
    /// What removing everything found would actually free (after clones and hard links).
    /// Categories that aren't clutter, like installed apps, are left out.
    var totalReclaimable: Int64 {
        let counted = Set(cleaner.categories.filter(\.countsAsCleanable).map(\.id))
        return items.filter { counted.contains($0.categoryID) }.reduce(0) { $0 + $1.usage.reclaimable }
    }
    var hasScanned: Bool { if case .scanned = phase { true } else { false } }

    var selectedItems: [CleanableItem] {
        items.filter { selection.contains($0.id) && $0.isSelectable }
    }

    /// Selected things to remove, leaving out tasks.
    var selectedRemovals: [CleanableItem] { selectedItems.filter { !$0.isTask } }
    var selectedTasks: [CleanableItem] { selectedItems.filter(\.isTask) }

    var selectedUsage: DiskUsage {
        selectedItems.reduce(.zero) { $0 + $1.usage }
    }

    func isExpanded(_ category: CleanCategory) -> Bool { expanded.contains(category.id) }

    func toggleExpanded(_ category: CleanCategory) {
        if expanded.contains(category.id) {
            expanded.remove(category.id)
        } else {
            expanded.insert(category.id)
        }
    }

    func isExpanded(_ group: ItemGroup) -> Bool { expandedGroups.contains(group.id) }

    func toggleExpanded(_ group: ItemGroup) {
        if expandedGroups.contains(group.id) {
            expandedGroups.remove(group.id)
        } else {
            expandedGroups.insert(group.id)
        }
    }

    func isSelected(_ item: CleanableItem) -> Bool { selection.contains(item.id) }

    func toggle(_ item: CleanableItem) {
        guard item.isSelectable else { return }
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
    }

    /// Selects everything to remove. Tasks are left for picking one by one.
    func selectAll() {
        selection = Set(items.filter { $0.isSelectable && !$0.isTask }.map(\.id))
    }

    /// Items not used or changed for `months` months. Ones with no date are left out.
    func untouched(months: Int) -> [CleanableItem] {
        guard let cutoff = Calendar.current.date(byAdding: .month, value: -months, to: .now) else { return [] }
        return items.filter { $0.isSelectable && ($0.lastUsed.map { $0 < cutoff } ?? false) }
    }

    func selectUntouched(months: Int) {
        selection = Set(untouched(months: months).map(\.id))
    }

    /// Items with a newer version of the same thing on disk.
    var olderVersions: [CleanableItem] {
        items.filter { $0.isSelectable && $0.isOlderVersion }
    }

    func selectOlderVersions() {
        selection = Set(olderVersions.map(\.id))
    }

    func selectNone() {
        selection = []
    }

    // MARK: Cleaning

    /// True when at least one selected item is files that go to the Trash in this mode.
    func selectionGoesToTrash(mode: RemovalMode) -> Bool {
        mode == .trash && selectedRemovals.contains { !$0.action.isCommand }
    }

    func cleanButtonTitle(mode: RemovalMode) -> String {
        if !selectedTasks.isEmpty && selectedRemovals.isEmpty { return "Run" }
        if !selectedTasks.isEmpty { return "Clean and Run" }
        if selectionGoesToTrash(mode: mode) { return "Move to Trash" }
        if selectedItems.isEmpty { return mode == .trash ? "Move to Trash" : "Delete" }
        return "Remove"
    }

    /// Related apps (like Xcode) that are open right now.
    var runningRelatedApps: [RelatedApp] {
        cleaner.relatedApps.filter {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty
        }
    }

    /// Cleans the selected items.
    /// - Parameters:
    ///   - keeping: Files unticked in the review sheet, by item ID. They aren't removed,
    ///     and stay listed as a smaller item.
    ///   - sizes: Measured sizes of individual files, to split an item's size.
    func cleanSelected(mode: RemovalMode, keeping: [String: Set<URL>] = [:], sizes: [URL: DiskUsage] = [:]) async {
        var targets: [CleanableItem] = []
        var remainders: [String: CleanableItem] = [:]
        for item in selectedItems {
            guard let kept = keeping[item.id], !kept.isEmpty else {
                targets.append(item)
                continue
            }
            let split = item.splitting(keeping: kept, sizes: sizes)
            if let removed = split.removed { targets.append(removed) }
            if let rest = split.kept { remainders[item.id] = rest }
        }
        guard !targets.isEmpty, !isCleaning else { return }
        isCleaning = true
        lastResult = nil
        defer { isCleaning = false }

        let remover = Remover(allowedRoots: cleaner.allowedRoots, mode: mode)
        let result = await remover.clean(targets)
        let removed = Set(result.removed.map(\.id))
        // Tasks stay listed, ready to run again, and so do files that were kept.
        items = items.compactMap { item in
            guard removed.contains(item.id), !item.isTask else { return item }
            return remainders[item.id]
        }
        selection.subtract(removed)
        lastResult = result
        listGeneration += 1
        onClean?(result)
        refreshQuietly()
    }

    /// Scans again without clearing the list, so the rows a clean left are up to date: a
    /// runtime's count of simulators after one is deleted, a size that changed, a row that
    /// appeared. The list changes once, when the scan is done.
    private func refreshQuietly() {
        guard !isScanning else { return }
        scanTask?.cancel()
        scanTask = Task {
            var fresh: [CleanableItem] = []
            var freshNotices: [String] = []
            for await event in cleaner.scan() {
                switch event {
                case .item(let item): fresh.append(item)
                case .notice(let notice): freshNotices.append(notice)
                }
            }
            guard !Task.isCancelled, !isCleaning else { return }
            // Rebuilding the list resets its scrolling, so only do it when rows came or went.
            let rowsChanged = Set(fresh.map(\.id)) != Set(items.map(\.id))
            items = fresh
            notices = freshNotices
            selection.formIntersection(fresh.map(\.id))
            phase = .scanned(.now)
            if rowsChanged { listGeneration += 1 }
        }
    }
}
