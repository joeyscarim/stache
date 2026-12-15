import StacheKit
import SwiftUI

/// One slice of the storage bar.
struct StorageSegment: Identifiable {
    var id: String { label }
    var label: String
    var bytes: Int64
    var color: Color
    var help: String
}

extension StorageSegment {
    /// Splits a disk the way Stache cares about: what it can clean is pulled out of "used".
    static func segments(for space: DiskSpace, cleanable: Int64) -> [StorageSegment] {
        let cleanable = min(max(cleanable, 0), space.used)
        return [
            StorageSegment(label: "Used", bytes: space.used - cleanable, color: .secondary.opacity(0.55),
                           help: "Apps, documents, the system and everything else."),
            StorageSegment(label: "Cleanable", bytes: cleanable, color: .accentColor,
                           help: "What Stache found that removing would free, on the pages you've scanned."),
            StorageSegment(label: "Purgeable", bytes: space.purgeable, color: .teal.opacity(0.6),
                           help: "Caches and snapshots macOS clears by itself when it needs the space."),
            StorageSegment(label: "Free", bytes: space.free, color: .secondary.opacity(0.15),
                           help: "Empty space."),
        ]
    }
}

/// A horizontal bar split into segments, sized by their share of `total`.
struct StorageBar: View {
    let segments: [StorageSegment]
    let total: Int64
    var height: CGFloat = 22

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: segments.count > 1 && height > 10 ? 2 : 0) {
                ForEach(segments.filter { $0.bytes > 0 }) { segment in
                    Rectangle()
                        .fill(segment.color)
                        .frame(width: max(height > 10 ? 3 : 1, proxy.size.width * fraction(segment)))
                        .help("\(segment.label): \(segment.bytes.bytesText)")
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: height / 3.5))
        .accessibilityElement()
        .accessibilityLabel(segments.map { "\($0.label) \($0.bytes.bytesText)" }.joined(separator: ", "))
    }

    private func fraction(_ segment: StorageSegment) -> CGFloat {
        total > 0 ? CGFloat(segment.bytes) / CGFloat(total) : 0
    }
}

/// Colored dots with labels and sizes under a storage bar.
struct StorageLegend: View {
    let segments: [StorageSegment]

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            ForEach(segments) { segment in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(segment.color)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(segment.label)
                            .font(.callout)
                        Text(segment.bytes.bytesText)
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .help(segment.help)
            }
        }
    }
}

/// The small disk meter at the bottom of the sidebar, shown on every page.
struct SidebarDiskMeter: View {
    let model: AppModel

    var body: some View {
        if let space = model.diskSpace {
            Button {
                model.selectedPage = .overview
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "internaldrive")
                        Text(space.volumeName)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                    StorageBar(segments: StorageSegment.segments(for: space, cleanable: model.totalReclaimable),
                               total: space.total, height: 6)

                    let available = Text("\(space.available.bytesText) available")
                        .font(.callout.weight(.semibold))
                    let total = Text("of \(space.total.bytesText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("\(available) \(total)")
                        .monospacedDigit()

                    if model.totalReclaimable > 0 {
                        Text("\(model.totalReclaimable.bytesText) cleanable")
                            .font(.caption)
                            .foregroundStyle(.tint)
                            .monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .help("Open Overview")
        }
    }
}
