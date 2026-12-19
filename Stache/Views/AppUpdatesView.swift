import AppKit
import StacheKit
import SwiftUI

/// Apps that update with Sparkle: which have an update waiting, and a button to install it.
struct AppUpdatesView: View {
    let model: AppUpdatesModel
    /// Apps waiting on "Quit and Update", because they're open.
    @State private var confirming: [SparkleApp] = []

    var body: some View {
        Group {
            if !model.hasFoundApps {
                ProgressView()
            } else if model.apps.isEmpty {
                ContentUnavailableView {
                    Label("No Sparkle Apps", systemImage: "arrow.down.app")
                } description: {
                    Text("None of the apps in Applications update with Sparkle.")
                }
            } else {
                list
            }
        }
        .navigationTitle("App Updates")
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem {
                Picker("Releases", selection: Binding(get: { model.channel }, set: { model.channel = $0 })) {
                    Text("Stable").tag(ReleaseChannel.stable)
                    Text("Beta").tag(ReleaseChannel.beta)
                }
                .pickerStyle(.segmented)
                .help("Stable offers what each app's own updater offers. Beta also offers the betas apps publish for testing.")
                .disabled(model.isChecking)
            }
            ToolbarItem {
                if model.isChecking {
                    ToolbarSpinner()
                } else {
                    Button("Check for Updates", systemImage: "arrow.clockwise") { model.checkForUpdates() }
                        .help("Check every app's update feed")
                        .disabled(model.apps.isEmpty)
                }
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { !confirming.isEmpty }, set: { if !$0 { confirming = [] } })) {
            Button(confirming.count == 1 ? "Quit and Update" : "Quit and Update All") {
                model.update(confirming)
                confirming = []
            }
            Button("Cancel", role: .cancel) { confirming = [] }
        } message: {
            Text(confirmMessage)
        }
        .task { await model.findAppsIfNeeded() }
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
                Intro(model: model, onUpdateAll: { update(model.installable) })
            }
            .listRowSeparator(.hidden)

            if !model.available.isEmpty {
                Section("Updates Available") {
                    ForEach(model.available) { app in
                        AppUpdateRow(app: app, model: model, onUpdate: { update([app]) })
                    }
                }
            }
            if !model.unavailable.isEmpty {
                Section("Couldn't Check") {
                    ForEach(model.unavailable) { app in
                        AppUpdateRow(app: app, model: model, onUpdate: {})
                    }
                }
            }
            if !model.upToDate.isEmpty {
                Section("Up to Date") {
                    ForEach(model.upToDate) { app in
                        AppUpdateRow(app: app, model: model, onUpdate: {})
                    }
                }
            }
            if !model.notChecked.isEmpty {
                Section(model.lastChecked == nil && !model.isChecking ? "Apps That Update With Sparkle" : "Checking") {
                    ForEach(model.notChecked) { app in
                        AppUpdateRow(app: app, model: model, onUpdate: {})
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    private var subtitle: String {
        guard model.hasFoundApps, !model.apps.isEmpty else { return "" }
        if model.isChecking { return "Checking \(model.apps.count) apps…" }
        guard model.lastChecked != nil else { return "\(model.apps.count) apps update with Sparkle" }
        switch model.updateCount {
        case 0: return "Everything's up to date"
        case 1: return "1 update available"
        case let count: return "\(count) updates available"
        }
    }

    /// Updates right away, or asks first when that would quit an open app.
    private func update(_ apps: [SparkleApp]) {
        if apps.contains(where: model.isRunning) {
            confirming = apps
        } else {
            model.update(apps)
        }
    }

    private var runningConfirming: [SparkleApp] { confirming.filter(model.isRunning) }

    private var confirmTitle: String {
        let running = runningConfirming
        return running.count == 1 ? "Quit \(running[0].name) to update it?" : "Quit \(running.count) apps to update them?"
    }

    private var confirmMessage: String {
        let names = runningConfirming.map(\.name).formatted(.list(type: .and))
        let verb = runningConfirming.count == 1 ? "quits, updates and opens" : "quit, update and open"
        return "\(names) \(verb) again. An app with unsaved changes may ask you to save them first."
    }
}

/// The top of the page: what checking does, and Check for Updates or Update All.
private struct Intro: View {
    let model: AppUpdatesModel
    let onUpdateAll: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "arrow.down.app")
                .font(.system(size: 30))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.headline)
                Text(explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if model.lastChecked == nil && !model.isChecking {
                Button("Check for Updates") { model.checkForUpdates() }
                    .buttonStyle(.borderedProminent)
            } else if model.installable.count > 1 {
                Button("Update All") { onUpdateAll() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isChecking)
            }
        }
        .padding(.vertical, 8)
    }

    private var explanation: String {
        let text = "Checking reads each app's update feed and changes nothing. Updates install with Sparkle, like the app's own Check for Updates, and must be signed by the app's developer."
        return model.channel == .beta ? text + " Betas are included and marked Beta." : text
    }

    private var headline: String {
        if model.isChecking { return "Checking for updates…" }
        if let checked = model.lastChecked {
            return "Checked at \(checked.formatted(date: .omitted, time: .shortened))"
        }
        return model.apps.count == 1 ? "1 app updates with Sparkle" : "\(model.apps.count) apps update with Sparkle"
    }
}

private struct AppUpdateRow: View {
    let app: SparkleApp
    let model: AppUpdatesModel
    let onUpdate: () -> Void
    @State private var showsNotes = false

    private var status: UpdateStatus? { model.statuses[app.id] }
    private var install: AppUpdatesModel.InstallState? { model.installs[app.id] }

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
            if let feed = app.feedURL {
                Button("Copy Update Feed Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(feed.absoluteString, forType: .string)
                }
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch (install, status) {
        case (.updated?, _):
            Text("Updated to \(app.displayVersion)")
        case (.failed(let message)?, _):
            Text(message).foregroundStyle(.red)
        case (_, .available(let release)?):
            Text(releaseLine(release))
        case (_, .upToDate?):
            Text(app.displayVersion)
        case (_, .unavailable(let reason)?):
            Text("\(app.displayVersion) · \(reason)")
        case (_, nil):
            Text(app.displayVersion)
        }
    }

    private func releaseLine(_ release: SparkleRelease) -> String {
        var parts = ["\(app.displayVersion) → \(release.displayVersion)"]
        if release.isBeta { parts.append("Beta") }
        if let date = release.date { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if let size = release.downloadSize { parts.append(size.bytesText) }
        if release.isCritical { parts.append("Important update") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var trailing: some View {
        if let install, install.isActive {
            InstallProgress(state: install)
        } else if case .updated? = install {
            Label("Updated", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else if case .available(let release)? = status {
            HStack(spacing: 8) {
                if release.notes != nil {
                    Button("Release Notes") { showsNotes = true }
                        .popover(isPresented: $showsNotes, arrowEdge: .bottom) { ReleaseNotes(release: release) }
                } else if let url = release.releaseNotesURL ?? release.infoURL {
                    Button("Release Notes") { NSWorkspace.shared.open(url) }
                }
                if release.isInformationOnly(installedVersion: app.version) {
                    if let url = release.infoURL ?? release.downloadURL {
                        Button("Get Update") { NSWorkspace.shared.open(url) }
                            .help("This version is only available from the developer's website")
                    }
                } else {
                    Button(install == nil ? "Update" : "Try Again") {
                        model.dismissFailure(for: app)
                        onUpdate()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isChecking)
                }
            }
            .controlSize(.small)
        } else if status == nil, model.isChecking {
            ProgressView().controlSize(.small)
        }
    }
}

private struct InstallProgress: View {
    let state: AppUpdatesModel.InstallState

    var body: some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.callout)
                .foregroundStyle(.secondary)
            if let fraction {
                ProgressView(value: fraction).frame(width: 90)
            } else {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var label: String {
        switch state {
        case .waiting: "Waiting"
        case .downloading: "Downloading"
        case .extracting: "Unpacking"
        case .installing: "Installing"
        case .updated, .failed: ""
        }
    }

    private var fraction: Double? {
        switch state {
        case .downloading(let progress): progress
        case .extracting(let progress): progress
        default: nil
        }
    }
}

/// The release notes from the feed: HTML, Markdown or plain text.
private struct ReleaseNotes: View {
    let release: SparkleRelease

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(release.title ?? "Version \(release.displayVersion)")
                    .font(.headline)
                Text(text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 420, height: 320)
    }

    private var text: AttributedString {
        let notes = release.notes ?? ""
        switch release.notesFormat?.lowercased() {
        case "plain-text":
            return AttributedString(notes)
        case "markdown":
            return (try? AttributedString(markdown: notes, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(notes)
        default:
            return Self.html(notes) ?? AttributedString(notes)
        }
    }

    /// HTML as styled text in the system font, without the page's own fonts and colors.
    private static func html(_ html: String) -> AttributedString? {
        let styled = "<style>body { font: -apple-system-body; }</style>" + html
        guard let data = styled.data(using: .utf8),
              let string = try? NSMutableAttributedString(
                data: data,
                options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                documentAttributes: nil) else { return nil }
        let range = NSRange(location: 0, length: string.length)
        string.removeAttribute(.foregroundColor, range: range)
        string.removeAttribute(.backgroundColor, range: range)
        while string.string.hasSuffix("\n") {
            string.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
        }
        return try? AttributedString(string, including: \.appKit)
    }
}
