import AppKit
import StacheKit
import SwiftUI

/// Apps from the Mac App Store: which have a newer version listed, and a button to update
/// each in the App Store app.
struct AppStoreUpdatesView: View {
    let model: AppStoreUpdatesModel

    var body: some View {
        Group {
            if !model.hasFoundApps {
                ProgressView()
            } else if model.apps.isEmpty {
                ContentUnavailableView {
                    Label("No App Store Apps", systemImage: "bag")
                } description: {
                    Text("None of the apps in Applications came from the Mac App Store.")
                }
            } else {
                list
            }
        }
        .navigationTitle("App Store Updates")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem {
                if model.isChecking {
                    ToolbarSpinner()
                } else {
                    Button("Check for Updates", systemImage: "arrow.clockwise") { model.checkForUpdates() }
                        .help("Ask the App Store for each app's current version")
                        .disabled(model.apps.isEmpty)
                }
            }
        }
        .task { await model.findAppsIfNeeded() }
        // Coming back from the App Store, see which apps it updated.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await model.refreshInstalledVersions() }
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
                Intro(model: model)
            }
            .listRowSeparator(.hidden)

            if let problem = model.problem {
                Section {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }
            if !model.available.isEmpty {
                Section("Updates Available") {
                    ForEach(model.available) { AppStoreRow(app: $0, model: model) }
                }
            }
            if !model.unavailable.isEmpty && model.problem == nil {
                Section("Couldn't Check") {
                    ForEach(model.unavailable) { AppStoreRow(app: $0, model: model) }
                }
            }
            if !model.upToDate.isEmpty {
                Section("Up to Date") {
                    ForEach(model.upToDate) { AppStoreRow(app: $0, model: model) }
                }
            }
            if !model.notChecked.isEmpty && model.problem == nil {
                Section(model.lastChecked == nil && !model.isChecking ? "Apps From the App Store" : "Checking") {
                    ForEach(model.notChecked) { AppStoreRow(app: $0, model: model) }
                }
            }
        }
        .listStyle(.inset)
    }

    private var subtitle: String {
        guard model.hasFoundApps, !model.apps.isEmpty else { return "" }
        if model.isChecking { return "Checking \(model.apps.count) apps…" }
        guard model.lastChecked != nil else { return "\(model.apps.count) apps from the App Store" }
        if model.problem != nil { return "Couldn't check" }
        switch model.updateCount {
        case 0: return "Everything's up to date"
        case 1: return "1 update available"
        case let count: return "\(count) updates available"
        }
    }
}

/// The top of the page: what checking does, and Check for Updates or the App Store's Updates page.
private struct Intro: View {
    let model: AppStoreUpdatesModel

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "bag")
                .font(.system(size: 28))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.headline)
                Text("Checking asks the App Store for each app's current version and changes nothing. Updates install in the App Store app, which is the only one allowed to install them.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if model.lastChecked == nil && !model.isChecking {
                Button("Check for Updates") { model.checkForUpdates() }
                    .buttonStyle(.borderedProminent)
            } else if model.updateCount > 1 {
                Button("Update All in App Store") { model.openUpdatesPage() }
                    .buttonStyle(.borderedProminent)
                    .help("Open the App Store's Updates page, which has Update All")
                    .disabled(model.isChecking)
            }
        }
        .padding(.vertical, 8)
    }

    private var headline: String {
        if model.isChecking { return "Checking for updates…" }
        if let checked = model.lastChecked {
            return "Checked at \(checked.formatted(date: .omitted, time: .shortened))"
        }
        return model.apps.count == 1 ? "1 app from the App Store" : "\(model.apps.count) apps from the App Store"
    }
}

private struct AppStoreRow: View {
    let app: AppStoreApp
    let model: AppStoreUpdatesModel
    @State private var showsNotes = false

    private var status: AppStoreStatus? { model.statuses[app.id] }
    private var isUpdated: Bool { model.updated.contains(app.id) }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name)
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
            Button("Open \(app.name)") { NSWorkspace.shared.open(app.url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([app.url]) }
            if let listing = status?.listing {
                Button("Show in App Store") { NSWorkspace.shared.open(listing.storeURL) }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if isUpdated {
            Text("Updated to \(app.version)")
        } else {
            switch status {
            case .available(let listing)?:
                Text(releaseLine(listing))
            case .needsNewerMacOS(let listing)?:
                Text("\(app.version) · \(listing.version) is out, but needs macOS \(listing.minimumSystemVersion ?? "")")
            case .notListed?:
                Text("\(app.version) · The App Store doesn't list it anymore")
            case .unavailable(let reason)?:
                Text("\(app.version) · \(reason)")
            case .upToDate?, nil:
                Text(app.version)
            }
        }
    }

    private func releaseLine(_ listing: AppStoreListing) -> String {
        var parts = ["\(app.version) → \(listing.version)"]
        if let date = listing.date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let size = listing.size { parts.append(size.bytesText) }
        if model.sentToStore.contains(app.id) { parts.append("Opened in the App Store") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        if isUpdated {
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if case .available(let listing)? = status {
            HStack(spacing: 8) {
                if let notes = listing.notes {
                    Button("Release Notes") { showsNotes = true }
                        .popover(isPresented: $showsNotes, arrowEdge: .bottom) {
                            ReleaseNotes(title: "\(app.name) \(listing.version)", notes: notes)
                        }
                }
                Button("Update") { model.openInStore(app) }
                    .buttonStyle(.borderedProminent)
                    .help("Open \(app.name) in the App Store, where its Update button is")
                    .disabled(model.isChecking)
            }
            .controlSize(.small)
        } else if status == nil, model.isChecking {
            ProgressView().controlSize(.small)
        }
    }
}

/// The App Store's "What's New", which is plain text.
private struct ReleaseNotes: View {
    let title: String
    let notes: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.headline)
                Text(notes)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 420, height: 320)
    }
}
