import Foundation

/// Every cleaner Stache ships, in sidebar order.
public enum Cleaners {
    public static func all() -> [any Cleaner] {
        let pages: [any Cleaner] = [
            XcodeCleaner(), AndroidCleaner(), HomebrewCleaner(), ProjectsCleaner(), PackageCachesCleaner(), AIAgentsCleaner(),
        ]
        // Maintenance lists what's left in ~/Library/Caches and ~/Library/Logs once the other
        // pages (and App Leftovers) have taken theirs. Installed apps are measured
        // by `UninstallerCleaner(.apps)`, which the app's All Apps page runs; it has no page of its own.
        let maintenance = MaintenanceCleaner(claimed: { pages.flatMap(\.claimedPaths) })
        return pages + [maintenance, UninstallerCleaner(.leftovers)]
    }
}
