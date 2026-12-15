import StacheKit
import SwiftUI

/// One cleaner's page: its items grouped by category, with a bar for cleaning.
struct CleanerView: View {
    @Bindable var model: CleanerModel
    @Environment(AppModel.self) private var appModel
    @AppStorage("removalMode") private var removalMode: RemovalMode = .trash
    @State private var isConfirming = false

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
                        ProgressView().controlSize(.small)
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
            .alert(confirmTitle, isPresented: $isConfirming) {
                Button(model.cleanButtonTitle(mode: removalMode), role: .destructive) {
                    Task { await model.cleanSelected(mode: removalMode) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(confirmMessage)
            }
            .task { model.scanIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        let sections = model.sections
        if model.isScanning {
            // The list is built once the scan finishes: rows streamed into a macOS List
            // can keep wrong heights (an AppKit row-height bug), so show progress instead.
            ScanProgressView(model: model)
        } else if sections.isEmpty {
            ContentUnavailableView {
                Label("Nothing to clean", systemImage: "checkmark.seal")
            } description: {
                Text(model.notices.isEmpty ? "\(model.cleaner.title) is tidy." : model.notices.joined(separator: "\n"))
            }
        } else {
            List {
                // Like DevCleaner: one row per category with its total, opened for detail.
                ForEach(sections) { section in
                    CategoryRow(section: section, selection: $model.selection,
                                isExpanded: model.isExpanded(section.category)) {
                        model.toggleExpanded(section.category)
                    }
                    if model.isExpanded(section.category) {
                        ForEach(section.items) { item in
                            ItemRow(item: item, isSelected: model.isSelected(item)) { model.toggle(item) }
                                .padding(.leading, 28)
                        }
                    }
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

    private var subtitle: String {
        switch model.phase {
        case .idle: ""
        case .scanning: model.items.isEmpty ? "Scanning…" : "Scanning… \(model.totalFound.bytesText) so far"
        case .scanned:
            "\(model.totalFound.bytesText) found"
                + (model.totalReclaimable < model.totalFound ? " (frees \(model.totalReclaimable.bytesText))" : "")
                + (appModel.diskSpace.map { " · \($0.available.bytesText) available" } ?? "")
        }
    }

    /// "simctl", "brew" or "git", for the confirmation message.
    private static func toolName(_ item: CleanableItem) -> String? {
        guard case .command(let executable, let arguments) = item.action else { return nil }
        if arguments.first == "simctl" { return "simctl" }
        if arguments.contains(where: { $0.hasSuffix("/brew") }) { return "Homebrew" }
        return (executable as NSString).lastPathComponent
    }

    // MARK: Confirmation

    private var confirmTitle: String {
        let items = model.selectedItems
        let count = items.count == 1 ? "1 item" : "\(items.count) items"
        let size = model.selectedUsage.allocated.bytesText
        return model.selectionGoesToTrash(mode: removalMode)
            ? "Move \(count) (\(size)) to the Trash?"
            : "Remove \(count) (\(size))?"
    }

    private var confirmMessage: String {
        let items = model.selectedItems
        var lines: [String] = []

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
            lines.append("Everything selected is rebuilt or downloaded again when needed.")
        }
        return lines.joined(separator: "\n\n")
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

            Image(systemName: section.category.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(section.category.title)
                        .font(.headline)
                    Text(section.items.count == 1 ? "1 item" : "\(section.items.count) items")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(section.category.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(isExpanded ? nil : 1)
            }

            Spacer(minLength: 12)

            Text(section.total.bytesText)
                .font(.headline)
                .monospacedDigit()
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .onTapGesture { withAnimation(.snappy(duration: 0.2)) { toggleExpanded() } }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded ? "Collapse" : "Expand")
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
