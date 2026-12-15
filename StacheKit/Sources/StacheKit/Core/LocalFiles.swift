import Foundation

/// Small file-system helpers shared by cleaners.
public enum LocalFiles {
    /// Visible entries in a folder, or none if it can't be read.
    public static func contents(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])) ?? []
    }

    /// Visible subfolders (not symlinks to folders).
    public static func folders(in url: URL) -> [URL] {
        contents(of: url).filter(isFolder)
    }

    public static func isFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    public static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// The newest modification date among a folder's direct entries (and the folder itself).
    public static func newestModification(in url: URL) -> Date? {
        ([url] + contents(of: url)).compactMap(modificationDate).max()
    }

    /// "/Users/me/projects/x" → "~/projects/x" when `home` is "/Users/me".
    public static func abbreviate(_ path: String, home: URL) -> String {
        let homePath = home.path
        return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
    }

    /// Reads at most `limit` bytes from the start of a file.
    public static func head(of url: URL, limit: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: limit)
    }
}
