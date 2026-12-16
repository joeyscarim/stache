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
    static func segments(for space: DiskSpace, cleanable: Int64, theme: AppTheme) -> [StorageSegment] {
        let cleanable = min(max(cleanable, 0), space.used)
        return [
            StorageSegment(label: "Used", bytes: space.used - cleanable, color: .secondary.opacity(0.55),
                           help: "Apps, documents, the system and everything else."),
            StorageSegment(label: "Cleanable", bytes: cleanable, color: theme.accent,
                           help: "What Stache found that removing would free, on the pages you've scanned."),
            StorageSegment(label: "Purgeable", bytes: space.purgeable, color: theme.purgeable,
                           help: "Caches and snapshots macOS clears by itself when it needs the space."),
            StorageSegment(label: "Free", bytes: space.free, color: .secondary.opacity(0.15),
                           help: "Empty space."),
        ]
    }
}

/// A horizontal bar split into segments, sized by their share of `total`.
///
/// The full-size bar shows a card with the segment's size as soon as the pointer is
/// over it, following the pointer. The small sidebar meter uses plain tooltips instead.
struct StorageBar: View {
    let segments: [StorageSegment]
    let total: Int64
    var height: CGFloat = 22

    /// The segment under the pointer and where the pointer is, in the bar's coordinates.
    @State private var hover: (id: StorageSegment.ID, x: CGFloat)?
    @State private var width: CGFloat = 0
    @State private var cardSize: CGSize = .zero

    private var showsHoverCard: Bool { height > 10 }
    private var spacing: CGFloat { segments.count > 1 && showsHoverCard ? 2 : 0 }
    private var visible: [StorageSegment] { segments.filter { $0.bytes > 0 } }

    var body: some View {
        // GeometryReader takes the width it's offered, whatever its contents, so measuring
        // it can't feed back into the segment widths.
        GeometryReader { proxy in
            HStack(spacing: spacing) {
                ForEach(Array(zip(visible, widths(in: proxy.size.width))), id: \.0.id) { segment, segmentWidth in
                    Rectangle()
                        .fill(segment.color)
                        .opacity(hover == nil || hover?.id == segment.id ? 1 : 0.45)
                        .frame(width: segmentWidth)
                        .help(showsHoverCard ? "" : "\(segment.label): \(segment.bytes.bytesText)")
                }
            }
            .frame(width: proxy.size.width, alignment: .leading)
        }
        .frame(height: height)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipShape(.rect(cornerRadius: height / 3.5))
        .contentShape(.rect)
        .onContinuousHover { phase in
            guard showsHoverCard else { return }
            switch phase {
            case .active(let point):
                hover = segment(at: point.x).map { ($0.id, point.x) }
            case .ended:
                hover = nil
            }
        }
        .animation(.easeOut(duration: 0.12), value: hover?.id)
        .overlay(alignment: .topLeading) {
            if let hover, let segment = visible.first(where: { $0.id == hover.id }) {
                StorageHoverCard(segment: segment, total: total)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
                    // Centered on the pointer, kept inside the bar, sitting just above it.
                    .offset(x: min(max(hover.x - cardSize.width / 2, 0), max(width - cardSize.width, 0)),
                            y: -cardSize.height - 8)
                    // Hidden for the first frame, before its size is known.
                    .opacity(cardSize == .zero ? 0 : 1)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .zIndex(hover == nil ? 0 : 1)
        .accessibilityElement()
        .accessibilityLabel(segments.map { "\($0.label) \($0.bytes.bytesText)" }.joined(separator: ", "))
        #if DEBUG
        // STACHE_SNAPSHOT_HOVER=Cleanable shows that segment's card, for checking it in snapshots.
        // Segments fill in as pages finish scanning, so this waits for the one asked for.
        .onChange(of: visible.map(\.label), initial: true) { _, labels in
            guard showsHoverCard, hover == nil, width > 0,
                  let label = ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_HOVER"],
                  let index = labels.firstIndex(of: label) else { return }
            let widths = widths(in: width)
            let x = widths[..<index].reduce(0, +) + spacing * CGFloat(index) + widths[index] / 2
            hover = (visible[index].id, x)
        }
        #endif
    }

    /// Each visible segment's width: its share of the bar, but never too thin to see.
    private func widths(in width: CGFloat) -> [CGFloat] {
        visible.map { max(showsHoverCard ? 3 : 1, width * fraction($0)) }
    }

    private func segment(at x: CGFloat) -> StorageSegment? {
        var start: CGFloat = 0
        for (segment, segmentWidth) in zip(visible, widths(in: width)) {
            // Half the gap on each side belongs to the segment, so there's no dead zone.
            if x < start + segmentWidth + spacing / 2 { return segment }
            start += segmentWidth + spacing
        }
        return visible.last
    }

    private func fraction(_ segment: StorageSegment) -> CGFloat {
        total > 0 ? CGFloat(segment.bytes) / CGFloat(total) : 0
    }
}

/// The card shown above a storage bar segment: its name, size, share of the disk and what it means.
private struct StorageHoverCard: View {
    let segment: StorageSegment
    let total: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(segment.color).frame(width: 8, height: 8)
                Text(segment.label)
                    .font(.callout.weight(.semibold))
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(segment.bytes.bytesText)
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                Text(share)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Text(segment.help)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 220, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: .rect(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    /// "13% of disk", or "under 1% of disk" for slivers.
    private var share: String {
        guard total > 0 else { return "" }
        let fraction = Double(segment.bytes) / Double(total)
        return fraction < 0.01 ? "under 1% of disk" : "\(fraction.formatted(.percent.precision(.fractionLength(0)))) of disk"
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
    @Environment(\.appTheme) private var theme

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

                    StorageBar(segments: StorageSegment.segments(for: space, cleanable: model.totalReclaimable, theme: theme),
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
