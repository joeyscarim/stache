import AppKit
import StacheKit
import SwiftUI

/// Command-line tools and other packages installed with Homebrew that have an update, and a
/// button to run `brew upgrade` for each. Apps from casks are updated on All Apps.
struct HomebrewUpdatesView: View {
    let model: HomebrewUpdatesModel
    /// Opens All Apps, where apps from casks are updated.
    let showApps: () -> Void
    /// What's waiting on "Quit and Update", because an app is open.
    @State private var confirming: [BrewUpdate] = []
    @State private var confirmingAll = false

    var body: some View {
        Group {
            if !model.isInstalled {
                ContentUnavailableView {
                    Label("Homebrew Isn't Installed", systemImage: "mug")
                } description: {
                    Text("Get it at brew.sh to install and update command-line tools and apps.")
                }
            } else {
                list
            }
        }
        .navigationTitle("Homebrew Updates")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem {
                if model.isChecking {
                    ToolbarSpinner()
                } else {
                    Button("Check for Updates", systemImage: "arrow.clockwise") { model.checkForUpdates() }
                        .help("Run brew update, then list what brew upgrade would update")
                        .disabled(!model.isInstalled)
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { !confirming.isEmpty }, set: { if !$0 { confirming = [] } })) {
            Button(confirming.count == 1 && !confirmingAll ? "Quit and Update" : "Quit and Update All") {
                if confirmingAll { model.updateAll() } else { model.update(confirming) }
                confirming = []
                confirmingAll = false
            }
            Button("Cancel", role: .cancel) {
                confirming = []
                confirmingAll = false
            }
        } message: {
            Text(confirmMessage)
        }
        #if DEBUG
        // STACHE_SNAPSHOT_SELECT=check checks for updates, for snapshots.
        .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
            if note.object as? String == "check" { model.checkForUpdates() }
        }
        #endif
    }

    private var list: some View {
        List {
            Section {
                Intro(model: model, onUpdateAll: updateAll)
            }
            .listRowSeparator(.hidden)

            if let problem = model.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            if !model.apps.isEmpty {
                Section("Apps") {
                    AppsElsewhereRow(apps: model.apps, onShow: showApps)
                }
            }
            if !model.tools.isEmpty || !model.dependencies.isEmpty {
                Section {
                    ForEach(model.tools) { item in
                        BrewUpdateRow(item: item, model: model, onUpdate: { update([item]) })
                    }
                } header: {
                    Text("Command-Line Tools")
                } footer: {
                    if !model.dependenciesLeft.isEmpty {
                        Text(dependencyNote)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .help(model.dependenciesLeft.map(\.name).formatted(.list(type: .and)))
                    }
                }
            }
            if !model.otherCasks.isEmpty {
                Section("Other Packages") {
                    ForEach(model.otherCasks) { item in
                        BrewUpdateRow(item: item, model: model, onUpdate: { update([item]) })
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var dependencyNote: String {
        let count = model.dependenciesLeft.count
        let things = count == 1 ? "1 tool other tools need also has an update" : "\(count) tools other tools need also have updates"
        return "\(things). Updating a tool updates what it needs, and Update All updates the rest."
    }

    private var subtitle: String {
        guard model.isInstalled else { return "" }
        if model.isRefreshing { return "Running brew update…" }
        if model.isChecking { return "Checking…" }
        guard model.lastChecked != nil else { return "" }
        switch model.updateCount {
        case 0: return "Everything's up to date"
        case 1: return "1 update available"
        case let count: return "\(count) updates available"
        }
    }

    /// Updates right away, or asks first when that would quit an open app.
    private func update(_ items: [BrewUpdate]) {
        if items.contains(where: model.isRunning) {
            confirming = items
        } else {
            model.update(items)
        }
    }

    private func updateAll() {
        let items = model.upgradableOnPage
        if items.contains(where: model.isRunning) {
            confirmingAll = true
            confirming = items
        } else {
            model.updateAll()
        }
    }

    private var runningConfirming: [BrewUpdate] { confirming.filter(model.isRunning) }

    private var confirmTitle: String {
        let running = runningConfirming
        return running.count == 1 ? "Quit \(running[0].title) to update it?" : "Quit \(running.count) apps to update them?"
    }

    private var confirmMessage: String {
        let names = runningConfirming.map(\.title).formatted(.list(type: .and))
        let verb = runningConfirming.count == 1 ? "quits, updates and opens" : "quit, update and open"
        return "\(names) \(verb) again. An app with unsaved changes may ask you to save them first."
    }
}

/// The top of the page: what checking does, and Check for Updates or Update All.
private struct Intro: View {
    let model: HomebrewUpdatesModel
    let onUpdateAll: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "mug")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.headline)
                Text("Checking runs brew update to refresh Homebrew's list of packages, then lists the command-line tools and other packages brew upgrade would update. Apps installed with Homebrew are on All Apps, with every other app.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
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
        if let checked = model.lastChecked {
            return "Checked at \(checked.formatted(date: .omitted, time: .shortened))"
        }
        return "Tools and packages installed with Homebrew"
    }
}

/// Apps from casks with updates, which All Apps updates alongside every other app.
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
                Text(apps.map(\.title).formatted(.list(type: .and)) + " · Update them on All Apps")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            Button("Show in All Apps", action: onShow)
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
