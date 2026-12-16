import Foundation

/// Every cleaner Stache ships, in sidebar order.
public enum Cleaners {
    public static func all() -> [any Cleaner] {
        let pages: [any Cleaner] = [
            XcodeCleaner(), AndroidCleaner(), HomebrewCleaner(), ProjectsCleaner(), PackageCachesCleaner(), AIAgentsCleaner(),
        ]
        // Maintenance lists what's left in ~/Library/Caches and ~/Library/Logs once the other
        // pages (and the Uninstaller's leftovers) have taken theirs.
        let maintenance = MaintenanceCleaner(claimed: { pages.flatMap(\.claimedPaths) })
        return pages + [maintenance, UninstallerCleaner()]
    }
}
