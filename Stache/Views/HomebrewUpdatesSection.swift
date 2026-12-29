import AppKit
import StacheKit
import SwiftUI

/// The Homebrew page's updates: command-line tools and other packages installed with Homebrew
/// that have an update, and a button to run `brew upgrade` for each. Apps from casks are
/// updated on the Apps page. Nothing here has an app, so updating never needs to quit one.
struct HomebrewUpdatesSection: View {
    let model: HomebrewUpdatesModel
    /// Opens the Apps page, where apps from casks are updated.
    let showApps: () -> Void
    /// A long list starts folded, so it doesn't push the storage categories off the page.
    @State private var isExpanded = false

    /// Short lists are always shown; longer ones fold behind Show Updates.
    private static let alwaysShown = 5
    private var isFoldable: Bool { model.tools.count + model.otherCasks.count > Self.alwaysShown }
    private var showsList: Bool { isExpanded || !isFoldable }

    var body: some View {
        if model.isInstalled {
            Section("Updates") {
                Intro(model: model, onUpdateAll: model.updateAll,
                      isExpanded: isFoldable ? $isExpanded : nil)
                if let problem = model.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if !model.apps.isEmpty {
                    AppsElsewhereRow(apps: model.apps, onShow: showApps)
                }
                if showsList {
                    ForEach(model.tools) { item in
                        BrewUpdateRow(item: item, model: model, onUpdate: { model.update([item]) })
                    }
                    if !model.dependenciesLeft.isEmpty {
                        Text(dependencyNote)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .help(model.dependenciesLeft.map(\.name).formatted(.list(type: .and)))
                    }
                    ForEach(model.otherCasks) { item in
                        BrewUpdateRow(item: item, model: model, onUpdate: { model.update([item]) })
                    }
                }
            }
        }
    }

    private var dependencyNote: String {
        let count = model.dependenciesLeft.count
        let things = count == 1 ? "1 tool other tools need also has an update" : "\(count) tools other tools need also have updates"
        return "\(things). Updating a tool updates what it needs, and Update All updates the rest."
    }
}

/// The top of the Updates section: when Homebrew was checked, and Check for Updates or Update All.
private struct Intro: View {
    let model: HomebrewUpdatesModel
    let onUpdateAll: () -> Void
    /// Whether the list of updates is open, when it's long enough to fold.
    let isExpanded: Binding<Bool>?

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "mug")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if let isExpanded, !model.isChecking {
                Button(isExpanded.wrappedValue ? "Hide Updates" : "Show Updates") {
                    withAnimation(.snappy(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
                }
            }
            if model.lastChecked == nil && !model.isChecking {
                Button("Check for Updates") { model.checkForUpdates() }
                    .buttonStyle(.borderedProminent)
            } else if model.upgradableOnPage.count + (model.dependenciesLeft.isEmpty ? 0 : 1) > 1 {
                Button("Update All") { onUpdateAll() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isChecking)
            }
        }
        .padding(.vertical, 8)
    }

    private var headline: String {
        if model.isRefreshing { return "Updating Homebrew's package list…" }
        if model.isChecking { return "Checking for updates…" }
        guard model.lastChecked != nil else { return "Command-line tools and packages" }
        switch model.updateCount {
        case 0: return "Everything's up to date"
        case 1: return "1 update available"
        case let count: return "\(count) updates available"
        }
    }

    private var detail: String {
        if let checked = model.lastChecked, !model.isChecking {
            return "Checked at \(checked.formatted(date: .omitted, time: .shortened)). Apps installed with Homebrew update on the Apps page, with every other app."
        }
        return "Checking runs brew update to refresh Homebrew's list of packages, then lists the command-line tools and other packages brew upgrade would update. Apps installed with Homebrew update on the Apps page."
    }
}

/// Apps from casks with updates, which the Apps page updates alongside every other app.
private struct AppsElsewhereRow: View {
    let apps: [BrewUpdate]
    let onShow: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: -10) {
                ForEach(apps.prefix(3)) { item in
                    if let url = item.appURL {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                            .resizable()
                            .frame(width: 32, height: 32)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(apps.count == 1 ? "1 app has an update" : "\(apps.count) apps have updates")
                Text(apps.map(\.title).formatted(.list(type: .and)) + " · Update them on the Apps page")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            Button("Show in Apps", action: onShow)
                .controlSize(.small)
        }
        .padding(.vertical, 3)
    }
}

private struct BrewUpdateRow: View {
    let item: BrewUpdate
    let model: HomebrewUpdatesModel
    let onUpdate: () -> Void

    private var state: HomebrewUpdatesModel.State? { model.states[item.id] }
    private var needsPassword: Bool { item.needsPassword || state == .needsPassword }

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                detail
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, 3)
        .contextMenu {
            if let app = item.appURL {
                Button("Open \(item.title)") { NSWorkspace.shared.open(app) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app]) }
            }
            Button("Copy Update Command") { copy(item.commandLine) }
        }
    }

    @ViewBuilder private var icon: some View {
        if let app = item.appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
        } else {
            Image(systemName: item.kind == .cask ? "shippingbox" : "terminal")
                .font(.title2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var detail: some View {
        switch state {
        case .updated?:
            Text("Updated to \(Self.version(item.latestVersion))")
        case .failed(let message)?:
            Text(message).foregroundStyle(.red)
        default:
            if item.isPinned {
                Text("Pinned at \(Self.version(item.installedVersion)) · \(Self.version(item.latestVersion)) is out. Run brew unpin \(item.name) to update it.")
            } else if needsPassword {
                Text("\(versions) · Needs your administrator password, so run \(item.commandLine) in Terminal.")
            } else {
                Text([versions, item.summary].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }

    private var versions: String { "\(Self.version(item.installedVersion)) → \(Self.version(item.latestVersion))" }

    /// Cask versions can carry a build after a comma: "17.0.21,17.70.111" shows as 17.0.21.
    private static func version(_ version: String) -> String {
        String(version.split(separator: ",").first ?? Substring(version))
    }

    @ViewBuilder private var trailing: some View {
        switch state {
        case .waiting?, .upgrading?:
            HStack(spacing: 8) {
                Text(state == .waiting ? "Waiting" : "Updating")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ProgressView().controlSize(.small)
            }
        case .updated?:
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        default:
            if item.isPinned {
                Text("Pinned")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else if needsPassword {
                Button("Copy Command") { copy(item.commandLine) }
                    .controlSize(.small)
                    .help("Copies \(item.commandLine) to paste into Terminal, where brew can ask for your password")
            } else {
                Button(state == nil ? "Update" : "Try Again") {
                    model.dismissFailure(for: item)
                    onUpdate()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isChecking)
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
