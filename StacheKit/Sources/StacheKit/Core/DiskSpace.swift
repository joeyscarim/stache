import Foundation

/// How full a volume is, split the way Finder's storage view does.
public struct DiskSpace: Sendable, Equatable {
    public var volumeName: String
    /// The volume's size (the whole APFS container, shared by its volumes).
    public var total: Int64
    /// Space that's empty right now.
    public var free: Int64
    /// Free space plus purgeable space macOS clears on its own when needed.
    /// This is what Finder calls "available".
    public var available: Int64

    public init(volumeName: String, total: Int64, free: Int64, available: Int64) {
        self.volumeName = volumeName
        self.total = total
        self.free = free
        self.available = max(available, free)
    }

    /// Caches and snapshots macOS removes by itself when space runs low.
    public var purgeable: Int64 { available - free }
    public var used: Int64 { max(0, total - available) }
    public var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    /// Reads the volume that holds `url` (by default, the home folder's volume).
    public static func current(for url: URL = FileManager.default.homeDirectoryForCurrentUser) -> DiskSpace? {
        let keys: Set<URLResourceKey> = [
            .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, let free = values.volumeAvailableCapacity else { return nil }
        return DiskSpace(
            volumeName: values.volumeLocalizedName ?? "Disk",
            total: Int64(total),
            free: Int64(free),
            available: values.volumeAvailableCapacityForImportantUsage ?? Int64(free))
    }
}

/// The user's Trash, which holds what Stache moved there until it's emptied.
public struct Trash: Sendable {
    public let url: URL

    public init(url: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")) {
        self.url = url
    }

    /// The Trash's size, or nil if macOS doesn't let Stache read it
    /// (that needs Full Disk Access on some setups).
    public func measure() async -> DiskUsage? {
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { return nil }
        return await DiskUsageScanner.measure(url)
    }

    /// Deletes everything in the Trash for good.
    public func empty() async -> CleanResult {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: [])) ?? []
        let item = CleanableItem(
            id: url.path, categoryID: "trash", title: "Trash", safety: .permanent, action: .files(entries))
        return await Remover(allowedRoots: [url], mode: .delete).clean(entries.isEmpty ? [] : [item])
    }
}
