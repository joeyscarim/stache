import AppKit
import StacheKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedPage) {
                SidebarLabel(title: "Overview", symbol: "chart.bar.horizontal.page")
                    .badge(model.totalReclaimable > 0 ? Text(model.totalReclaimable.bytesText) : nil)
                    .tag(Page.overview)
                ForEach(model.groups) { group in
                    Section(group.title) {
                        ForEach(group.pages) { page in
                            SidebarRow(page: page, model: model)
                                .tag(page)
                        }
                    }
                }
                Section("Stache") {
                    SidebarLabel(title: "Roadmap", symbol: "map")
                        .tag(Page.roadmap)
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220)
            .safeAreaInset(edge: .bottom) {
                SidebarDiskMeter(model: model)
            }
        } detail: {
            switch model.selectedPage {
            case .overview:
                OverviewView(model: model)
            case .cleaner(let id):
                if let cleaner = model.model(for: id) {
                    Group {
                        if id == HomebrewCleaner().id {
                            CleanerView(model: cleaner) {
                                HomebrewUpdatesSection(model: model.homebrewUpdates) { model.selectedPage = .allApps }
                            }
                            #if DEBUG
                            // STACHE_SNAPSHOT_SELECT=check checks for updates, for snapshots. Here rather than
                            // in the section, which isn't shown until the page's scan finishes.
                            .onReceive(NotificationCenter.default.publisher(for: .debugSelect)) { note in
                                if note.object as? String == "check" { model.homebrewUpdates.checkForUpdates() }
                            }
                            #endif
                        } else {
                            CleanerView(model: cleaner)
                        }
                    }
                    .id(id)
                }
            case .planned(let page):
                PlannedView(page: page)
            case .appleIntelligence:
                AppleIntelligenceView(model: model.appleIntelligence)
            case .allApps:
                AllAppsView(model: model)
            case .roadmap:
                RoadmapView()
            case nil:
                ContentUnavailableView("Pick a page", systemImage: "sidebar.left")
            }
        }
        .environment(model)
        // Scan every page on launch so the Overview can show what's cleanable right away.
        .task { model.scanEverythingIfNeeded() }
        // Disk space changes outside Stache too, so check it now and then.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                model.refreshDiskSpace()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshDiskSpace()
        }
    }
}

private struct SidebarRow: View {
    let page: Page
    let model: AppModel

    var body: some View {
        switch page {
        case .cleaner(let id):
            if let cleaner = model.model(for: id) {
                SidebarLabel(title: cleaner.cleaner.title, symbol: cleaner.cleaner.symbol)
                    .badge(badge(for: cleaner))
            }
        case .planned(let planned):
            SidebarLabel(title: planned.title, symbol: planned.symbol, isPlanned: true)
        case .appleIntelligence:
            SidebarLabel(title: "Apple Intelligence", symbol: "apple.intelligence")
        case .allApps:
            SidebarLabel(title: "All Apps", symbol: "square.grid.2x2")
                .badge(model.appUpdates.updateCount + model.appStoreUpdates.updateCount
                       + model.homebrewUpdates.appUpdateCount)
        case .overview, .roadmap:
            EmptyView()
        }
    }

    private func badge(for cleaner: CleanerModel) -> Text? {
        guard cleaner.hasScanned, cleaner.totalReclaimable > 0 else { return nil }
        return Text(cleaner.totalReclaimable.bytesText)
    }
}

/// A sidebar row's title and icon. Sidebars color their icons with the system accent color
/// and ignore `.tint`, so the icon gets the theme's accent here.
private struct SidebarLabel: View {
    let title: String
    let symbol: String
    var isPlanned = false
    @Environment(\.appTheme) private var theme

    var body: some View {
        Label {
            Text(title)
                .foregroundStyle(isPlanned ? .secondary : .primary)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(theme.accent)
                .opacity(isPlanned ? 0.6 : 1)
        }
    }
}

private struct PlannedView: View {
    let page: PlannedPage

    var body: some View {
        ContentUnavailableView {
            Label(page.title, systemImage: page.symbol)
        } description: {
            Text(page.summary)
            Text("Coming soon.")
                .foregroundStyle(.tertiary)
        }
        .navigationTitle(page.title)
    }
}
