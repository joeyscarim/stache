import Foundation

/// One page in Stache: Xcode, Android Studio, Homebrew, and so on.
///
/// A cleaner only finds things. Removing them is shared work done by `Remover`,
/// which checks every path against `allowedRoots` before it touches anything.
public protocol Cleaner: Sendable {
    var id: String { get }
    var title: String { get }
    /// SF Symbol name.
    var symbol: String { get }
    /// The headings items are grouped under, in display order.
    var categories: [CleanCategory] { get }
    /// Folders this cleaner may remove things from. Paths outside these are refused.
    var allowedRoots: [URL] { get }
    /// Bundle IDs of apps that should be quit before cleaning (like Xcode).
    var relatedApps: [RelatedApp] { get }
    /// Files and folders this page lists from shared folders like `~/Library/Caches` and
    /// `~/Library/Logs`. The Maintenance page leaves them out so nothing is listed twice.
    var claimedPaths: [URL] { get }

    /// Finds items, sending each one as soon as its size is known.
    func scan() -> AsyncStream<ScanEvent>
}

public extension Cleaner {
    var claimedPaths: [URL] { [] }
}

public struct RelatedApp: Sendable, Hashable {
    public var bundleID: String
    public var name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

public enum ScanEvent: Sendable {
    case item(CleanableItem)
    /// Something the user should know about the scan, like a tool that's missing.
    case notice(String)
}
