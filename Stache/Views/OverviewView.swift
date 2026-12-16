import AppKit
import StacheKit
import SwiftUI

/// The home page: how full the disk is, what each page found, the Trash, and
/// how much Stache has cleaned so far.
struct OverviewView: View {
    @Bindable var model: AppModel
    @State private var confirmsEmptyTrash = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let space = model.diskSpace {
                    StorageCard(space: space, cleanable: model.totalReclaimable)
                }
                CleanableCard(model: model)
                TrashCard(model: model) { confirmsEmptyTrash = true }
                CleanedFooter(model: model)
            }
            .frame(maxWidth: 760)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Overview")
        .navigationSubtitle(model.diskSpace.map { "\($0.available.bytesText) available on \($0.volumeName)" } ?? "")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    model.refreshDiskSpace()
                    Task { await model.refreshTrash() }
                }
            }
        }
        .alert("Empty the Trash?", isPresented: $confirmsEmptyTrash) {
            Button("Empty Trash", role: .destructive) {
                Task { _ = await model.emptyTrash() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes everything in the Trash\(model.trashUsage.map { " (\($0.allocated.bytesText))" } ?? ""), not just what Stache moved there.")
        }
        .task {
            model.refreshDiskSpace()
            await model.refreshTrash()
        }
    }
}

// MARK: - Storage

private struct StorageCard: View {
    let space: DiskSpace
    let cleanable: Int64
    @Environment(\.appTheme) private var theme

    var body: some View {
        let segments = StorageSegment.segments(for: space, cleanable: cleanable, theme: theme)
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(space.volumeName, systemImage: "internaldrive")
                            .font(.headline)
                            .foregroundStyle(.secondary)
                        Text("\(space.available.bytesText) available")
                            .font(.system(size: 34, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("\(Int((space.usedFraction * 100).rounded()))% used")
                            .font(.title3.weight(.medium))
                            .monospacedDigit()
                        Text("of \(space.total.bytesText)")
                            .foregroundStyle(.secondary)
                    }
                }

                StorageBar(segments: segments, total: space.total)
                StorageLegend(segments: segments)

                if cleanable > 0 {
                    let after = space.available + min(cleanable, space.used)
                    Label {
                        Text("Cleaning everything Stache found would take you to **\(after.bytesText) available**.")
                    } icon: {
                        Image(systemName: "sparkles").foregroundStyle(.tint)
                    }
                    .font(.callout)
                }
            }
        }
        .animation(.default, value: space)
    }
}

// MARK: - Cleanable

private struct CleanableCard: View {
    @Bindable var model: AppModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ready to Clean")
                            .font(.headline)
                        Text(summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        model.scanEverything()
                    } label: {
                        Label(model.isScanningAny ? "Scanning…" : "Scan Everything", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isScanningAny)
                }

                let largest = max(1, model.cleaners.map(\.totalReclaimable).max() ?? 1)
                ForEach(model.cleaners) { cleaner in
                    Divider()
                    CleanerSummaryRow(cleaner: cleaner, largest: largest) {
                        model.selectedPage = .cleaner(cleaner.id)
                    }
                }
            }
        }
    }

    private var summary: String {
        if model.isScanningAny { return "Scanning… \(model.totalReclaimable.bytesText) so far" }
        if model.totalReclaimable > 0 { return "\(model.totalReclaimable.bytesText) found across your tools" }
        return model.hasScannedAll ? "Nothing to clean right now." : "Scan to see what each tool is holding on to."
    }
}

private struct CleanerSummaryRow: View {
    let cleaner: CleanerModel
    let largest: Int64
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: cleaner.cleaner.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                Text(cleaner.cleaner.title)
                    .frame(width: 120, alignment: .leading)

                // Each page's share, relative to the biggest one.
                GeometryReader { proxy in
                    Capsule()
                        .fill(.tint.opacity(0.75))
                        .frame(width: max(cleaner.totalReclaimable > 0 ? 4 : 0,
                                          proxy.size.width * CGFloat(cleaner.totalReclaimable) / CGFloat(largest)))
                        .frame(maxHeight: .infinity)
                }
                .frame(height: 8)

                Group {
                    if cleaner.isScanning {
                        ProgressView().controlSize(.small)
                    } else if cleaner.hasScanned {
                        Text(cleaner.totalReclaimable.bytesText)
                            .monospacedDigit()
                    } else {
                        Text("Not scanned")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 100, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Trash

private struct TrashCard: View {
    let model: AppModel
    let emptyTrash: () -> Void

    var body: some View {
        Card {
            HStack(spacing: 12) {
                Image(systemName: model.trashUsage?.fileCount == 0 ? "trash" : "trash.fill")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trash").font(.headline)
                    if let usage = model.trashUsage {
                        Text(usage.fileCount == 0
                             ? "Empty."
                             : "\(usage.allocated.bytesText) still on disk. Files in the Trash use space until it's emptied.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Stache can't see inside the Trash. Give it Full Disk Access to show its size.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if model.trashUsage == nil {
                    Button("Open Trash") {
                        NSWorkspace.shared.open(model.trash.url)
                    }
                    Button("Open Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                } else if model.isEmptyingTrash {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Empty Trash…", action: emptyTrash)
                        .disabled(model.trashUsage?.fileCount == 0)
                }
            }
        }
    }
}

// MARK: - Running total

private struct CleanedFooter: View {
    let model: AppModel

    var body: some View {
        if model.totalCleaned > 0 {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
                Text("Stache has cleaned **\(model.totalCleaned.bytesText)** so far")
                if model.cleanedThisSession > 0 {
                    Text("· \(model.cleanedThisSession.bytesText) this session")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Card

private struct Card<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)))
    }
}
