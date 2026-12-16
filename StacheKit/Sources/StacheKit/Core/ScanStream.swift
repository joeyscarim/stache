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

/// What a source found, plus anything the user should know about it.
public struct ScanFindings: Sendable {
    public var candidates: [Candidate]
    public var notices: [String]

    public init(_ candidates: [Candidate], notices: [String] = []) {
        self.candidates = candidates
        self.notices = notices
    }
}

/// One place a cleaner looks, like "Derived Data" or "Simulators".
public struct ScanSource: Sendable {
    public var name: String
    public var find: @Sendable () async throws -> ScanFindings

    public init(_ name: String, find: @escaping @Sendable () async throws -> [Candidate]) {
        self.name = name
        self.find = { ScanFindings(try await find()) }
    }

    /// A source that can also send notices, like "App Management access is off".
    public init(_ name: String, findings: @escaping @Sendable () async throws -> ScanFindings) {
        self.name = name
        self.find = findings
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
        let findings: ScanFindings
        do {
            findings = try await source.find()
        } catch {
            continuation.yield(.notice("Couldn't check \(source.name): \(error.localizedDescription)"))
            return
        }
        for notice in findings.notices { continuation.yield(.notice(notice)) }
        let candidates = findings.candidates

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
