import Foundation

/// A temporary folder that's deleted when the test ends.
final class TestFolder {
    let url: URL

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "StacheKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Use the real path (/private/var/…), the form directory listings return,
        // so paths compare equal. resolvingSymlinksInPath() would strip /private instead.
        guard let real = realpath(folder.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        url = URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func file(_ path: String, bytes: Int = 1024) throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Random bytes, so APFS can't compress or dedupe them.
        var data = Data(count: bytes)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, bytes) }
        try data.write(to: file)
        return file
    }

    @discardableResult
    func folder(_ path: String) throws -> URL {
        let folder = url.appending(path: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func plist(_ path: String, _ values: [String: Any]) throws {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
        try data.write(to: file)
    }
}
