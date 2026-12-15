import Foundation

/// An item that's been found but not yet measured.
public struct Candidate: Sendable {
    public var item: CleanableItem
    /// What to measure for its size. Empty when `item.usage` is already known,
    /// like a runtime whose size `simctl` reports.
    public var measure: [URL]

    public init(_ item: CleanableItem, measure: [URL]) {
        self.item = item
        self.measure = measure
    }

    /// Measures the same files the item removes.
    public init(_ item: CleanableItem) {
        self.item = item
        if case .files(let urls) = item.action {
            self.measure = urls
        } else {
            self.measure = []
        }
    }
}

/// One place a cleaner looks, like "Derived Data" or "Simulators".
public struct ScanSource: Sendable {
    public var name: String
    public var find: @Sendable () async throws -> [Candidate]

    public init(_ name: String, find: @escaping @Sendable () async throws -> [Candidate]) {
        self.name = name
        self.find = find
    }
}

public enum ScanStream {
    /// Runs every source at once and measures what they find, sending each item
    /// as soon as its size is known. Empty folders are left out. A source that
    /// fails becomes a notice instead of stopping the scan.
    public static func run(_ sources: [ScanSource]) -> AsyncStream<ScanEvent> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: Void.self) { group in
                    for source in sources {
                        group.addTask {
                            await scan(source, into: continuation)
                        }
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func scan(_ source: ScanSource, into continuation: AsyncStream<ScanEvent>.Continuation) async {
        let candidates: [Candidate]
        do {
            candidates = try await source.find()
        } catch {
            continuation.yield(.notice("Couldn't check \(source.name): \(error.localizedDescription)"))
            return
        }

        await withTaskGroup(of: Void.self) { group in
            for candidate in candidates {
                group.addTask {
                    guard !Task.isCancelled else { return }
                    var item = candidate.item
                    if !candidate.measure.isEmpty {
                        item.usage = await DiskUsageScanner.measure(candidate.measure)
                        guard item.usage.allocated > 0 else { return }
                    }
                    continuation.yield(.item(item))
                }
            }
        }
    }
}
