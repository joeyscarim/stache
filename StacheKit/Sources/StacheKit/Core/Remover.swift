import Foundation

public enum RemovalMode: String, Sendable, CaseIterable, Identifiable {
    /// Move files to the Trash. The space is freed when the Trash is emptied.
    case trash
    /// Delete files right away.
    case delete

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .trash: "Move to Trash"
        case .delete: "Delete Immediately"
        }
    }
}

public struct CleanResult: Sendable {
    public var removed: [CleanableItem] = []
    public var failures: [Failure] = []
    public var mode: RemovalMode

    public init(mode: RemovalMode) {
        self.mode = mode
    }

    public struct Failure: Sendable, Identifiable {
        public var id: String { item.id }
        public var item: CleanableItem
        public var message: String
    }

    /// Items that were removed, leaving out tasks that ran.
    public var removedFiles: [CleanableItem] { removed.filter { !$0.isTask } }
    /// Tasks that ran without errors.
    public var tasksRun: [CleanableItem] { removed.filter(\.isTask) }

    /// Space freed, or moved to the Trash in `.trash` mode.
    public var bytes: Int64 { removed.reduce(0) { $0 + $1.usage.reclaimable } }
    /// Bytes that went to the Trash rather than being deleted.
    public var bytesInTrash: Int64 {
        guard mode == .trash else { return 0 }
        return removed.filter { !$0.action.isCommand }.reduce(0) { $0 + $1.usage.reclaimable }
    }
}

/// Removes items, refusing any path outside the cleaner's allowed roots.
public struct Remover: Sendable {
    public var guardrail: PathGuard
    public var mode: RemovalMode

    public init(allowedRoots: [URL], mode: RemovalMode) {
        self.guardrail = PathGuard(allowedRoots: allowedRoots)
        self.mode = mode
    }

    public func clean(_ items: [CleanableItem]) async -> CleanResult {
        var result = CleanResult(mode: mode)
        for item in items {
            do {
                try await remove(item)
                result.removed.append(item)
            } catch {
                result.failures.append(.init(item: item, message: error.localizedDescription))
            }
        }
        return result
    }

    private func remove(_ item: CleanableItem) async throws {
        guard item.isSelectable else {
            throw RemovalError.notSelectable(item.disabledReason ?? "")
        }
        switch item.action {
        case .files(let urls):
            // Check every path before touching any of them.
            for url in urls { try guardrail.check(url) }
            let mode = mode
            try await Task.detached(priority: .userInitiated) {
                for url in urls { try Self.remove(url, mode: mode) }
            }.value
        case .command(let executable, let arguments):
            let output = try await Shell.run(executable, arguments)
            guard output.status == 0 else {
                throw RemovalError.commandFailed(output.errorText.isEmpty ? output.text : output.errorText)
            }
        }
    }

    private static func remove(_ url: URL, mode: RemovalMode) throws {
        let manager = FileManager.default
        // Already gone counts as done.
        guard (try? url.checkResourceIsReachable()) == true || manager.fileExists(atPath: url.path) else { return }
        switch mode {
        case .trash: try manager.trashItem(at: url, resultingItemURL: nil)
        case .delete: try manager.removeItem(at: url)
        }
    }
}

public enum RemovalError: LocalizedError {
    case outsideAllowedRoots(String)
    case notSelectable(String)
    case commandFailed(String)

    public var errorDescription: String? {
        switch self {
        case .outsideAllowedRoots(let path): "Refused to remove \(path): it's outside the folders this page cleans."
        case .notSelectable(let reason): "Skipped: \(reason)"
        case .commandFailed(let message): message.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Only allows paths strictly inside one of the allowed roots.
///
/// Paths containing `..` are refused outright. Symlinks in parent folders are resolved
/// with `realpath`, so a linked folder can't lead a delete somewhere else. The item
/// itself isn't resolved: a symlink is removed as a link, never by following it.
public struct PathGuard: Sendable {
    public let allowedRoots: [URL]
    private let rootComponents: [[String]]

    public init(allowedRoots: [URL]) {
        self.allowedRoots = allowedRoots
        self.rootComponents = allowedRoots.map { Self.canonical($0.path).pathComponents }
    }

    public func isAllowed(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/") else { return false }
        let components = url.pathComponents
        guard !components.contains(".."), let name = components.last, name != "/" else { return false }

        let parent = Self.canonical(url.deletingLastPathComponent().path)
        let target = (parent as NSString).appendingPathComponent(name).pathComponents
        return rootComponents.contains { root in
            root.count > 1 && target.count > root.count && Array(target.prefix(root.count)) == root
        }
    }

    public func check(_ url: URL) throws {
        guard isAllowed(url) else { throw RemovalError.outsideAllowedRoots(url.path) }
    }

    /// `realpath` of the longest part of `path` that exists, with the rest appended.
    static func canonical(_ path: String) -> String {
        var existing = (path as NSString).standardizingPath
        var missing: [String] = []
        while true {
            if let real = realpath(existing, nil) {
                defer { free(real) }
                return missing.reduce(String(cString: real)) { ($0 as NSString).appendingPathComponent($1) }
            }
            guard existing != "/", !existing.isEmpty else { return path }
            missing.insert((existing as NSString).lastPathComponent, at: 0)
            existing = (existing as NSString).deletingLastPathComponent
        }
    }
}

private extension String {
    var pathComponents: [String] { (self as NSString).pathComponents }
}
