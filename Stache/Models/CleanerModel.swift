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
        var id: String { category.id }
        var total: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
        var selectableIDs: [CleanableItem.ID] { items.filter(\.isSelectable).map(\.id) }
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

    /// Categories in the cleaner's order, each sorted biggest first. Empty ones are left out.
    var sections: [Section] {
        let byCategory = Dictionary(grouping: items, by: \.categoryID)
        return cleaner.categories.compactMap { category in
            guard let items = byCategory[category.id], !items.isEmpty else { return nil }
            return Section(category: category, items: items.sorted(by: areInOrder))
        }
    }

    private func areInOrder(_ a: CleanableItem, _ b: CleanableItem) -> Bool {
        switch sortOrder {
        case .size:
            return a.usage.allocated > b.usage.allocated
        case .leastRecentlyUsed:
            // Never-used and unknown dates first, then oldest.
            return (a.lastUsed ?? .distantPast, b.usage.allocated) < (b.lastUsed ?? .distantPast, a.usage.allocated)
        case .name:
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    var totalFound: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
    /// What removing everything found would actually free (after clones and hard links).
    var totalReclaimable: Int64 { items.reduce(0) { $0 + $1.usage.reclaimable } }
    var hasScanned: Bool { if case .scanned = phase { true } else { false } }

    var selectedItems: [CleanableItem] {
        items.filter { selection.contains($0.id) && $0.isSelectable }
    }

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

    func isSelected(_ item: CleanableItem) -> Bool { selection.contains(item.id) }

    func toggle(_ item: CleanableItem) {
        guard item.isSelectable else { return }
        if selection.contains(item.id) {
            selection.remove(item.id)
        } else {
            selection.insert(item.id)
        }
    }

    func selectAll() {
        selection = Set(items.filter(\.isSelectable).map(\.id))
    }

    /// Items not used or changed for `months` months. Ones with no date are left out.
    func untouched(months: Int) -> [CleanableItem] {
        guard let cutoff = Calendar.current.date(byAdding: .month, value: -months, to: .now) else { return [] }
        return items.filter { $0.isSelectable && ($0.lastUsed.map { $0 < cutoff } ?? false) }
    }

    func selectUntouched(months: Int) {
        selection = Set(untouched(months: months).map(\.id))
    }

    func selectNone() {
        selection = []
    }

    // MARK: Cleaning

    /// True when at least one selected item is files that go to the Trash in this mode.
    func selectionGoesToTrash(mode: RemovalMode) -> Bool {
        mode == .trash && selectedItems.contains { !$0.action.isCommand }
    }

    func cleanButtonTitle(mode: RemovalMode) -> String {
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

    func cleanSelected(mode: RemovalMode) async {
        let targets = selectedItems
        guard !targets.isEmpty, !isCleaning else { return }
        isCleaning = true
        lastResult = nil
        defer { isCleaning = false }

        let remover = Remover(allowedRoots: cleaner.allowedRoots, mode: mode)
        let result = await remover.clean(targets)
        let removed = Set(result.removed.map(\.id))
        items.removeAll { removed.contains($0.id) }
        selection.subtract(removed)
        lastResult = result
        listGeneration += 1
        onClean?(result)
    }
}
