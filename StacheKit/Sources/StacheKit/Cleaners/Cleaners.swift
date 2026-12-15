import Foundation

/// Every cleaner Stache ships, in sidebar order.
public enum Cleaners {
    public static func all() -> [any Cleaner] {
        [XcodeCleaner(), HomebrewCleaner(), ProjectsCleaner(), AIAgentsCleaner()]
    }
}
