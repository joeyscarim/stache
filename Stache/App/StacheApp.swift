import AppKit
import StacheKit
import SwiftUI

@main
struct StacheApp: App {
    @State private var model = AppModel()
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some Scene {
        Window("Stache", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 760, minHeight: 480)
                .themed()
                .commandLineToolAlerts(model.commandLineTool)
                // Puts the icon chosen in Settings › App Icon on the Dock tile.
                .onAppear { model.dockIcon.start() }
                #if DEBUG
                .onAppear {
                    if let page = ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_PAGE"] {
                        model.selectedPage = model.page(page)
                    }
                    if ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_SETTINGS"] != nil { openSettings() }
                    DebugSnapshot.scheduleIfRequested()
                }
                .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
                    // "all" selects everything on the current page, "older" its older versions.
                    guard case .cleaner(let id) = model.selectedPage, let page = model.model(for: id) else { return }
                    let actions = (note.object as? String ?? "").split(separator: ",")
                    if actions.contains("all") { page.selectAll() }
                    if actions.contains("older") { page.selectOlderVersions() }
                    if actions.contains("first"), let item = page.sections.first?.items.first(where: \.isSelectable) {
                        page.toggle(item)
                    }
                    // "expand" opens everything; "expand=apple" opens only that category and its groups.
                    if let expand = actions.first(where: { $0 == "expand" || $0.hasPrefix("expand=") }) {
                        let only = expand.split(separator: "=").dropFirst().first.map(String.init)
                        for section in page.sections where only == nil || section.category.id == only {
                            if !page.isExpanded(section.category) { page.toggleExpanded(section.category) }
                            for case .group(let group, _) in section.rows where !page.isExpanded(group) {
                                page.toggleExpanded(group)
                            }
                        }
                    }
                }
                #endif
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appSettings) {
                CommandLineToolMenuItem(model: model.commandLineTool)
            }
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
    }
}

/// "Install Command Line Tool…" in the Stache menu, or "Uninstall" once it's installed.
private struct CommandLineToolMenuItem: View {
    let model: CommandLineToolModel

    var body: some View {
        switch model.status {
        // From a temporary location, installing explains that Stache has to be moved first.
        case .notInstalled, .linkedToOtherCopy, .temporaryLocation:
            Button("Install Command Line Tool…") { Task { await model.install(fromMenu: true) } }
                .disabled(model.isWorking)
        case .installed:
            Button("Uninstall Command Line Tool") { Task { await model.uninstall(fromMenu: true) } }
                .disabled(model.isWorking)
        case .otherFile, .unavailable:
            EmptyView()
        }
    }
}

private extension View {
    /// Says how to use the command after it's installed from the menu, and shows errors.
    func commandLineToolAlerts(_ model: CommandLineToolModel) -> some View {
        @Bindable var model = model
        return self
            .alert("The stache command is installed", isPresented: $model.showsInstalledAlert) {
                Button("OK") {}
            } message: {
                Text("Open a new Terminal window and run “stache help” to see what it can do, or “stache overview” to start.")
            }
            .alert("Couldn't change the stache command", isPresented: Binding(
                get: { model.menuErrorMessage != nil },
                set: { if !$0 { model.menuErrorMessage = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(model.menuErrorMessage ?? "")
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refresh()
            }
    }
}

extension Int64 {
    /// Sizes the way Finder shows them.
    var bytesText: String { self == 0 ? "0 KB" : formatted(.byteCount(style: .file)) }
}
