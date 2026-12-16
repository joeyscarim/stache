import StacheKit
import SwiftUI

@main
struct StacheApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Stache", id: "main") {
            ContentView(model: model)
                .frame(minWidth: 760, minHeight: 480)
                .themed()
                #if DEBUG
                .onAppear {
                    if let page = ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_PAGE"] {
                        model.selectedPage = model.page(page)
                    }
                    DebugSnapshot.scheduleIfRequested()
                }
                .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
                    // "all" selects everything on the current page, "older" its older versions; "expand" opens every category.
                    guard case .cleaner(let id) = model.selectedPage, let page = model.model(for: id) else { return }
                    let actions = (note.object as? String ?? "").split(separator: ",")
                    if actions.contains("all") { page.selectAll() }
                    if actions.contains("older") { page.selectOlderVersions() }
                    if actions.contains("first"), let item = page.sections.first?.items.first(where: \.isSelectable) {
                        page.toggle(item)
                    }
                    if actions.contains("expand") {
                        for section in page.sections where !page.isExpanded(section.category) {
                            page.toggleExpanded(section.category)
                        }
                    }
                }
                #endif
        }
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .environment(model)
                .themed()
        }
    }
}

extension Int64 {
    /// Sizes the way Finder shows them.
    var bytesText: String { self == 0 ? "0 KB" : formatted(.byteCount(style: .file)) }
}
