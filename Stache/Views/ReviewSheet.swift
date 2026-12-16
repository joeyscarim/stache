import AppKit
import StacheKit
import SwiftUI

/// Shown before cleaning: every selected item, with the exact files it removes or the
/// command it runs. Files can be unticked to keep them.
struct ReviewSheet: View {
    let items: [CleanableItem]
    let title: String
    let message: String
    let confirmTitle: String
    let isDestructive: Bool
    let home: URL
    let confirm: (_ keeping: [String: Set<URL>], _ sizes: [URL: DiskUsage]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var expanded: Set<String> = []
    @State private var kept: [String: Set<URL>] = [:]
    @State private var sizes: [URL: DiskUsage] = [:]

    init(items: [CleanableItem], title: String, message: String, confirmTitle: String, isDestructive: Bool,
         home: URL = FileManager.default.homeDirectoryForCurrentUser,
         confirm: @escaping (_ keeping: [String: Set<URL>], _ sizes: [URL: DiskUsage]) -> Void) {
        self.items = items
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.isDestructive = isDestructive
        self.home = home
        self.confirm = confirm
        // One item: show its files straight away.
        _expanded = State(initialValue: items.count == 1 ? [items[0].id] : [])
    }

    private var keptFiles: Int { kept.values.reduce(0) { $0 + $1.count } }
    /// True when every file of every item is unticked, so there's nothing left to do.
    private var nothingLeft: Bool {
        items.allSatisfy { item in
            !item.files.isEmpty && item.files.allSatisfy { kept[item.id]?.contains($0) == true }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.title3.bold())
                Text(message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        ReviewItem(
                            item: item, home: home,
                            isExpanded: Binding(
                                get: { expanded.contains(item.id) },
                                set: { if $0 { expanded.insert(item.id) } else { expanded.remove(item.id) } }),
                            kept: Binding(get: { kept[item.id] ?? [] }, set: { kept[item.id] = $0 }),
                            sizes: $sizes)
                        Divider()
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(minHeight: 140, idealHeight: 340, maxHeight: 440)

            Divider()

            HStack(spacing: 10) {
                if keptFiles > 0 {
                    Text(keptFiles == 1 ? "Keeping 1 file" : "Keeping \(keptFiles) files")
                        .foregroundStyle(.secondary)
                } else if items.contains(where: { $0.files.count > 1 }) {
                    Text("Untick a file to keep it.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(confirmTitle, role: isDestructive ? .destructive : nil) {
                    let keeping = kept.filter { !$0.value.isEmpty }
                    let sizes = sizes
                    dismiss()
                    confirm(keeping, sizes)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(nothingLeft)
            }
            .padding(16)
        }
        .frame(width: 640)
    }
}

/// One selected item: a summary line that opens to its files or its command.
private struct ReviewItem: View {
    let item: CleanableItem
    let home: URL
    @Binding var isExpanded: Bool
    @Binding var kept: Set<URL>
    @Binding var sizes: [URL: DiskUsage]

    private var files: [URL] { item.files }

    private var summary: String {
        if let command = item.action.commandLine { return item.isTask ? "Runs \(command)" : "Removed by \(command)" }
        if files.count == 1 { return LocalFiles.abbreviate(files[0].path, home: home) }
        return "\(files.count) files and folders"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12)
                    Image(systemName: item.symbol)
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .lineLimit(1)
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 12)
                    if !item.isTask {
                        Text(item.usage.allocated.bytesText)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if isExpanded {
                Group {
                    if let command = item.action.commandLine {
                        Text(command)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.fill.quaternary, in: .rect(cornerRadius: 6))
                    } else {
                        ForEach(files, id: \.self) { url in
                            FileLine(url: url, home: home, size: files.count == 1 ? item.usage : sizes[url],
                                     canUntick: files.count > 1,
                                     isKept: Binding(
                                        get: { kept.contains(url) },
                                        set: { if $0 { kept.insert(url) } else { kept.remove(url) } }))
                        }
                    }
                }
                .padding(.leading, 40)
                .task {
                    // Sizes of each file, so unticking one can show what it keeps.
                    guard files.count > 1 else { return }
                    for url in files where sizes[url] == nil {
                        let usage = await DiskUsageScanner.measure(url)
                        sizes[url] = usage
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
}

private struct FileLine: View {
    let url: URL
    let home: URL
    let size: DiskUsage?
    let canUntick: Bool
    @Binding var isKept: Bool

    var body: some View {
        HStack(spacing: 8) {
            if canUntick {
                Toggle("", isOn: Binding(get: { !isKept }, set: { isKept = !$0 }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .controlSize(.small)
            }
            Image(systemName: LocalFiles.isFolder(url) ? "folder" : "doc")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 14)
            Text(LocalFiles.abbreviate(url.path, home: home))
                .font(.caption)
                .lineLimit(1)
                .truncationMode(.middle)
                .strikethrough(isKept)
                .foregroundStyle(isKept ? .secondary : .primary)
                .help(url.path)
            Spacer(minLength: 8)
            if let size {
                Text(size.allocated.bytesText)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
    }
}
