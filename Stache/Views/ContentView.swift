import AppKit
import StacheKit
import SwiftUI

struct ContentView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(selection: $model.selectedPage) {
                Label("Overview", systemImage: "chart.bar.horizontal.page")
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
                    CleanerView(model: cleaner)
                        .id(id)
                }
            case .planned(let page):
                PlannedView(page: page)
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
                Label(cleaner.cleaner.title, systemImage: cleaner.cleaner.symbol)
                    .badge(badge(for: cleaner))
            }
        case .planned(let planned):
            Label(planned.title, systemImage: planned.symbol)
                .foregroundStyle(.secondary)
        case .overview:
            EmptyView()
        }
    }

    private func badge(for cleaner: CleanerModel) -> Text? {
        guard cleaner.hasScanned, cleaner.totalReclaimable > 0 else { return nil }
        return Text(cleaner.totalReclaimable.bytesText)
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
