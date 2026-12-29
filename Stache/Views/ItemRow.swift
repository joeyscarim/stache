import AppKit
import StacheKit
import SwiftUI

struct ItemRow: View {
    let item: CleanableItem
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { isSelected }, set: { _ in toggle() }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!item.isSelectable)

            icon
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .lineLimit(1)
                    ForEach(item.badges, id: \.self) { badge in
                        BadgeView(badge: badge)
                    }
                }
                if let detail = item.disabledReason ?? item.subtitle {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 12)

            if !item.isTask {
                SafetyIcon(safety: item.safety)
            }

            VStack(alignment: .trailing, spacing: 2) {
                if !item.isTask {
                    sizeAndDate
                }
            }
            .frame(minWidth: 90, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .opacity(item.isSelectable ? 1 : 0.55)
        .contentShape(.rect)
        .onTapGesture(perform: toggle)
        .contextMenu {
            if let url = item.revealURL {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.path, forType: .string)
                }
            }
        }
    }

    /// Apps show their own icon, like Finder, and projects their app icon; everything else shows its symbol.
    @ViewBuilder
    private var icon: some View {
        if let icon = item.icon, let image = IconImage.load(icon) {
            IconImage(icon: icon, image: image)
        } else if let url = item.revealURL, url.pathExtension == "app" {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 28, height: 28)
        } else {
            Image(systemName: item.symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var sizeAndDate: some View {
        // Like Time Machine snapshots or a pnpm prune: what it frees isn't known until it's done.
        let isUnknown = item.usage.allocated == 0 && item.badges.contains { $0.text == "Size unknown" }
        Text(isUnknown ? "—" : item.usage.allocated.bytesText)
            .monospacedDigit()
            .foregroundStyle(isUnknown ? .secondary : .primary)
        if item.usage.isMostlyShared {
            Text("frees \(item.usage.reclaimable.bytesText)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Some of this is shared with APFS clones elsewhere, so removing it frees less.")
        } else if let lastUsed = item.lastUsed {
            Text(lastUsed, format: .relative(presentation: .named))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Last used \(lastUsed.formatted(date: .abbreviated, time: .shortened))")
        }
    }
}

/// A picture from disk in place of a symbol, like a project's app icon. iOS icons are
/// stored square, so they get the rounded corners the Home Screen gives them.
struct IconImage: View {
    let icon: ImageIcon
    let image: NSImage
    var size: CGFloat = 28

    var body: some View {
        let picture = Image(nsImage: image).resizable().interpolation(.high).frame(width: size, height: size)
        if icon.isSquare {
            // Slightly smaller than a Mac icon's full frame, which has margins built in.
            picture
                .frame(width: size * 0.82, height: size * 0.82)
                .clipShape(.rect(cornerRadius: size * 0.82 * 0.2237, style: .continuous))
                .frame(width: size, height: size)
        } else {
            picture
        }
    }

    /// Icons are read once and kept, since rows redraw often.
    @MainActor private static var cache: [URL: NSImage] = [:]

    @MainActor static func load(_ icon: ImageIcon) -> NSImage? {
        if let image = cache[icon.url] { return image }
        guard let image = NSImage(contentsOf: icon.url) else { return nil }
        cache[icon.url] = image
        return image
    }
}

struct BadgeView: View {
    let badge: Badge

    var body: some View {
        Text(badge.text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
            .help(badge.help ?? "")
    }

    private var color: Color {
        switch badge.tone {
        case .neutral: .secondary
        case .good: .green
        case .warning: .orange
        }
    }
}

struct SafetyIcon: View {
    let safety: Safety

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .help(safety.label)
            .accessibilityLabel(safety.label)
            .frame(width: 18)
    }

    private var symbol: String {
        switch safety {
        case .rebuilds: "arrow.triangle.2.circlepath"
        case .redownloads: "icloud.and.arrow.down"
        case .permanent: "exclamationmark.triangle"
        }
    }

    private var color: Color {
        switch safety {
        case .rebuilds: .green
        case .redownloads: .blue
        case .permanent: .orange
        }
    }
}
