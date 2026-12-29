import StacheKit
import SwiftUI

/// One cleaner's page: its items grouped by category, with a bar for cleaning. A page can put
/// its own sections above the categories, like the Homebrew page's updates.
struct CleanerView<Header: View>: View {
    @Bindable var model: CleanerModel
    let header: Header
    @Environment(AppModel.self) private var appModel
    @AppStorage("removalMode") private var removalMode: RemovalMode = .trash
    @State private var isConfirming = false

    init(model: CleanerModel, @ViewBuilder header: () -> Header) {
        self.model = model
        self.header = header()
    }

    private var hasHeader: Bool { Header.self != EmptyView.self }

    var body: some View {
        content
            .navigationTitle(model.cleaner.title)
            .navigationSubtitle(subtitle)
            .toolbar {
                ToolbarItem {
                    Menu {
                        Picker("Sort By", selection: $model.sortOrder) {
                            ForEach(CleanerModel.SortOrder.allCases) { order in
                                Text(order.label).tag(order)
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                    .help("Sort items within each category")
                }
                ToolbarItem {
                    if model.isScanning {
                        ToolbarSpinner()
                    } else {
                        Button("Scan Again", systemImage: "arrow.clockwise") { model.scan() }
                            .keyboardShortcut("r")
                            .disabled(model.isCleaning)
                    }
                }
            }
            .safeAreaBar(edge: .bottom) {
                CleanBar(model: model, removalMode: removalMode) { isConfirming = true }
            }
            .sheet(isPresented: $isConfirming) {
                // Running tasks removes nothing, so it isn't styled as destructive.
                // Largest first, then tasks.
                ReviewSheet(items: model.selectedRemovals.sorted { $0.usage.allocated > $1.usage.allocated } + model.selectedTasks,
                            title: confirmTitle, message: confirmMessage,
                            confirmTitle: model.cleanButtonTitle(mode: removalMode),
                            isDestructive: !model.selectedRemovals.isEmpty) { keeping, sizes in
                    Task { await model.cleanSelected(mode: removalMode, keeping: keeping, sizes: sizes) }
                }
            }
            .task { model.scanIfNeeded() }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
                // "review" opens the review sheet, after the other actions select things.
                if (note.object as? String ?? "").split(separator: ",").contains("review") {
                    Task { isConfirming = true }
                }
            }
            #endif
    }

    @ViewBuilder
    private var content: some View {
        let sections = model.sections
        if model.isScanning {
            // The list is built once the scan finishes: rows streamed into a macOS List
            // can keep wrong heights (an AppKit row-height bug), so show progress instead.
            ScanProgressView(model: model)
        } else {
            List {
                header
                if hasHeader {
                    Section("Storage") { categoryRows(sections) }
                } else {
                    categoryRows(sections)
                }
                if !model.notices.isEmpty {
                    Section {
                        ForEach(model.notices, id: \.self) { notice in
                            Label(notice, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .disabled(model.isCleaning)
            .id("\(model.listGeneration)-\(model.sortOrder.rawValue)")
        }
    }

    @ViewBuilder
    private func categoryRows(_ sections: [CleanerModel.Section]) -> some View {
        if model.items.isEmpty {
            Label("Nothing to clean right now. Here's everything this page checks.", systemImage: "checkmark.seal")
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        }
        // Like DevCleaner: one row per category with its total, opened for detail.
        ForEach(sections) { section in
            CategoryRow(section: section, selection: $model.selection,
                        isExpanded: model.isExpanded(section.category)) {
                model.toggleExpanded(section.category)
            }
            if model.isExpanded(section.category) && !section.items.isEmpty {
                ForEach(section.rows) { row in
                    switch row {
                    case .item(let item):
                        ItemRow(item: item, isSelected: model.isSelected(item)) { model.toggle(item) }
                            .padding(.leading, 28)
                    case .group(let group, let items):
                        // The chevron sits left of the checkbox, so the checkbox lines up with its neighbours'.
                        GroupRow(group: group, items: items, selection: $model.selection,
                                 isExpanded: model.isExpanded(group)) {
                            model.toggleExpanded(group)
                        }
                        .padding(.leading, 6)
                        if model.isExpanded(group) {
                            ForEach(items) { item in
                                ItemRow(item: item, isSelected: model.isSelected(item)) { model.toggle(item) }
                                    .padding(.leading, 56)
                            }
                        }
                    }
                }
            }
        }
    }

    private var subtitle: String {
        switch model.phase {
        case .idle: ""
        case .scanning: model.items.isEmpty ? "Scanning…" : "Scanning… \(model.totalFound.bytesText) so far"
        case .scanned:
            "\(model.totalFound.bytesText) found"
                + (model.totalFoundReclaimable < model.totalFound ? " (frees \(model.totalFoundReclaimable.bytesText))" : "")
                + (appModel.diskSpace.map { " · \($0.available.bytesText) available" } ?? "")
        }
    }

    /// "simctl", "brew" or "git", for the confirmation message.
    private static func toolName(_ item: CleanableItem) -> String? {
        guard case .command(let executable, let arguments) = item.action else { return nil }
        if arguments.first == "simctl" { return "simctl" }
        if arguments.contains(where: { $0.hasSuffix("/brew") }) { return "Homebrew" }
        if executable == "/usr/bin/osascript", let script = arguments.last {
            if script.contains("application \"Finder\"") { return "Finder" }
            // `do shell script "/usr/bin/tmutil …" … with administrator privileges`
            if let tool = script.firstMatch(of: /do shell script "(\S+)/).map({ ($0.1 as NSString).lastPathComponent }) {
                return tool == "rm" ? "Stache as an administrator" : tool
            }
        }
        return (executable as NSString).lastPathComponent
    }

    // MARK: Confirmation

    private var confirmTitle: String {
        let items = model.selectedRemovals
        let tasks = model.selectedTasks
        let taskCount = tasks.count == 1 ? "1 task" : "\(tasks.count) tasks"
        if items.isEmpty {
            return tasks.count == 1 ? "Run \u{201C}\(tasks[0].title)\u{201D}?" : "Run \(taskCount)?"
        }
        let count = items.count == 1 ? "1 item" : "\(items.count) items"
        let size = model.selectedUsage.allocated.bytesText
        let andRun = tasks.isEmpty ? "" : " and run \(taskCount)"
        return model.selectionGoesToTrash(mode: removalMode)
            ? "Move \(count) (\(size)) to the Trash\(andRun)?"
            : "Remove \(count) (\(size))\(andRun)?"
    }

    private var confirmMessage: String {
        let items = model.selectedRemovals
        let tasks = model.selectedTasks
        var lines: [String] = []

        let needPassword = (items + tasks).filter { $0.badges.contains { $0.text == "Asks for password" } }
        if !needPassword.isEmpty {
            // Tasks are named with a verb ("Flush the DNS cache"); items aren't ("Old system logs").
            let actions = needPassword.map { $0.isTask ? $0.title.lowercasedFirst : "remove " + $0.title.lowercasedFirst }
            lines.append("macOS will ask for your administrator password to \(actions.formatted(.list(type: .and))).")
        }
        if tasks.contains(where: { $0.badges.contains { $0.text == "Restart after" } }) {
            lines.append("Restart your Mac afterwards to finish clearing font caches.")
        }

        let permanent = items.filter { $0.safety == .permanent }
        if !permanent.isEmpty {
            let names = permanent.prefix(3).map(\.title).joined(separator: ", ")
            let more = permanent.count > 3 ? " and \(permanent.count - 3) more" : ""
            lines.append("Can't be recovered once deleted: \(names)\(more).")
        }
        let commands = items.filter(\.action.isCommand)
        if !commands.isEmpty {
            let tools = Set(commands.compactMap(Self.toolName)).sorted().formatted(.list(type: .and))
            lines.append(commands.count == items.count
                ? "These are removed by \(tools) and don't go to the Trash."
                : "\(commands.count) of these are removed by \(tools) and don't go to the Trash.")
        }
        let running = model.runningRelatedApps.map(\.name)
        if !running.isEmpty {
            lines.append("\(running.formatted(.list(type: .and))) is open. Quit it first so it doesn't recreate files while Stache cleans.")
        }
        if lines.isEmpty {
            lines.append(items.isEmpty
                ? "None of your files are removed."
                : "Everything selected is rebuilt or downloaded again when needed.")
        }
        return lines.joined(separator: "\n\n")
    }
}

extension CleanerView where Header == EmptyView {
    init(model: CleanerModel) {
        self.init(model: model) { EmptyView() }
    }
}

/// Shown while scanning, like OnyX's maintenance run: each category with a spinner
/// until its first results arrive, and a running total.
private struct ScanProgressView: View {
    let model: CleanerModel

    var body: some View {
        let found = Dictionary(grouping: model.items, by: \.categoryID)
        VStack(alignment: .leading, spacing: 14) {
            Text("Scanning \(model.cleaner.title)…")
                .font(.title2.weight(.semibold))
                .padding(.bottom, 6)
            ForEach(model.cleaner.categories) { category in
                let items = found[category.id] ?? []
                HStack(spacing: 10) {
                    Image(systemName: category.symbol)
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    Text(category.title)
                    Spacer(minLength: 24)
                    if items.isEmpty {
                        ProgressView().controlSize(.small)
                    } else if items.allSatisfy(\.isTask) {
                        Text(items.count == 1 ? "1 task" : "\(items.count) tasks")
                            .foregroundStyle(.secondary)
                    } else {
                        Text(items.reduce(Int64(0)) { $0 + $1.usage.allocated }.bytesText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                    }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.default, value: model.items.count)
    }
}

/// A category with a checkbox that selects all of its items, opened and closed by clicking.
private struct CategoryRow: View {
    let section: CleanerModel.Section
    @Binding var selection: Set<CleanableItem.ID>
    let isExpanded: Bool
    let toggleExpanded: () -> Void

    private var isEmpty: Bool { section.items.isEmpty }
    private var countText: String {
        let count = section.items.count
        if isEmpty { return "Nothing found" }
        if section.isTasks { return count == 1 ? "1 task" : "\(count) tasks" }
        return count == 1 ? "1 item" : "\(count) items"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded && !isEmpty ? 90 : 0))
                .frame(width: 12)
                .opacity(isEmpty ? 0 : 1)

            Toggle(sources: itemBindings, isOn: \.self) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(itemBindings.isEmpty)
                // With no items, a select-all checkbox reads as "all selected", so hide it.
                .opacity(isEmpty ? 0 : 1)

            Image(systemName: section.category.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(section.category.title)
                        .font(.headline)
                    Text(countText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(section.category.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(isExpanded || isEmpty ? nil : 1)
            }

            Spacer(minLength: 12)

            // Tasks free no space, so they show no size.
            Text(isEmpty ? "—" : section.isTasks ? "" : section.total.bytesText)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(isEmpty ? .secondary : .primary)
        }
        .padding(.vertical, 6)
        .opacity(isEmpty ? 0.6 : 1)
        .contentShape(.rect)
        .onTapGesture {
            guard !isEmpty else { return }
            withAnimation(.snappy(duration: 0.2)) { toggleExpanded() }
        }
        .accessibilityAddTraits(isEmpty ? [] : .isButton)
        .accessibilityHint(isEmpty ? "Nothing found" : isExpanded ? "Collapse" : "Expand")
    }

    private var itemBindings: [Binding<Bool>] {
        section.selectableIDs.map { id in
            Binding(
                get: { selection.contains(id) },
                set: { isOn in
                    if isOn { selection.insert(id) } else { selection.remove(id) }
                })
        }
    }
}

/// Items gathered under one row, like a folder: a checkbox for all of them, its total,
/// and opened to show each one.
private struct GroupRow: View {
    let group: ItemGroup
    let items: [CleanableItem]
    @Binding var selection: Set<CleanableItem.ID>
    let isExpanded: Bool
    let toggleExpanded: () -> Void

    private var total: Int64 { items.reduce(0) { $0 + $1.usage.allocated } }
    private var lastUsed: Date? { items.compactMap(\.lastUsed).max() }
    /// Shown when every item is equally safe to remove.
    private var safety: Safety? { Set(items.map(\.safety)).count == 1 ? items.first?.safety : nil }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12)

            Toggle(sources: itemBindings, isOn: \.self) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(itemBindings.isEmpty)

            Group {
                if let icon = group.icon, let image = IconImage.load(icon) {
                    IconImage(icon: icon, image: image)
                } else {
                    Image(systemName: group.symbol)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(group.title)
                        .lineLimit(1)
                    Text(items.count == 1 ? "1 item" : "\(items.count) items")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let subtitle = group.subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 12)

            if let safety {
                SafetyIcon(safety: safety)
            }

            VStack(alignment: .trailing, spacing: 2) {
                Text(total.bytesText)
                    .monospacedDigit()
                if let lastUsed {
                    Text(lastUsed, format: .relative(presentation: .named))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("Last used \(lastUsed.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .frame(minWidth: 90, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { toggleExpanded() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded ? "Collapse" : "Expand")
    }

    private var itemBindings: [Binding<Bool>] {
        items.filter(\.isSelectable).map(\.id).map { id in
            Binding(
                get: { selection.contains(id) },
                set: { isOn in
                    if isOn { selection.insert(id) } else { selection.remove(id) }
                })
        }
    }
}

private extension String {
    /// "Flush the DNS cache" → "flush the DNS cache", for use mid-sentence.
    /// "Old system logs" → "old system logs", but names like "Time Machine snapshots" stay as they are.
    var lowercasedFirst: String {
        let names = ["Time Machine", "Xcode", "Finder", "Spotlight", "Homebrew", "Gradle", "Android", "Safari"]
        if names.contains(where: hasPrefix) { return self }
        return prefix(1).lowercased() + dropFirst()
    }
}
