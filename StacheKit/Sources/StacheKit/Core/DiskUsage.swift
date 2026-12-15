import Darwin
import Foundation

/// How much disk space a file or folder takes.
public struct DiskUsage: Sendable, Hashable {
    /// Bytes allocated on disk (what Finder's "on disk" shows).
    public var allocated: Int64
    /// Bytes that removing it would actually free. Lower than `allocated` when
    /// files share blocks with APFS clones elsewhere, since those blocks stay in use.
    public var reclaimable: Int64
    public var fileCount: Int

    public init(allocated: Int64, reclaimable: Int64, fileCount: Int) {
        self.allocated = allocated
        self.reclaimable = reclaimable
        self.fileCount = fileCount
    }

    /// For sizes reported by a tool, where clone sharing isn't known.
    public init(bytes: Int64) {
        self.init(allocated: bytes, reclaimable: bytes, fileCount: 0)
    }

    public static let zero = DiskUsage(allocated: 0, reclaimable: 0, fileCount: 0)

    public static func + (lhs: DiskUsage, rhs: DiskUsage) -> DiskUsage {
        DiskUsage(
            allocated: lhs.allocated + rhs.allocated,
            reclaimable: lhs.reclaimable + rhs.reclaimable,
            fileCount: lhs.fileCount + rhs.fileCount
        )
    }

    public static func += (lhs: inout DiskUsage, rhs: DiskUsage) { lhs = lhs + rhs }

    /// True when clones make the space freed noticeably smaller than the size on disk.
    public var isMostlyShared: Bool {
        allocated > 0 && Double(reclaimable) < Double(allocated) * 0.9
    }
}

/// Measures folders with `getattrlistbulk(2)`, which reads a whole directory's
/// attributes in one system call instead of one `stat` per file (the same call
/// `du` uses, and several times faster than `FileManager`'s enumerator).
///
/// It also asks APFS for each file's private size, the blocks not shared with
/// clones, which costs extra, so each tree is walked by several threads at once.
public enum DiskUsageScanner {
    /// Trees measured at the same time. Each one also uses `threadsPerTree` threads.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "stache.disk-usage"
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()

    static let threadsPerTree = max(2, ProcessInfo.processInfo.activeProcessorCount / 2)

    /// Measures the folders or files at `urls` together, off the calling thread.
    public static func measure(_ urls: [URL]) async -> DiskUsage {
        await withCheckedContinuation { continuation in
            queue.addOperation {
                continuation.resume(returning: measureNow(urls))
            }
        }
    }

    public static func measure(_ url: URL) async -> DiskUsage {
        await measure([url])
    }

    /// Measures on the current thread (plus helper threads). For tests and the command line.
    public static func measureNow(_ url: URL) -> DiskUsage {
        measureNow([url])
    }

    public static func measureNow(_ urls: [URL]) -> DiskUsage {
        let work = SharedWork()
        var usage = DiskUsage.zero

        for url in urls {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { continue }
            if (info.st_mode & S_IFMT) == S_IFDIR {
                work.pending.append(url.path)
            } else {
                usage += singleFile(url.path, info: info, links: work)
            }
        }
        guard !work.pending.isEmpty else { return usage }

        DispatchQueue.concurrentPerform(iterations: threadsPerTree) { _ in
            var walker = Walker(work: work)
            walker.run()
            work.addToTotal(walker.usage)
        }
        return usage + work.total
    }

    private static func singleFile(_ path: String, info: stat, links: SharedWork) -> DiskUsage {
        if info.st_nlink > 1, !links.firstSighting(of: UInt64(info.st_ino)) { return .zero }
        let allocated = Int64(info.st_blocks) * 512
        var reclaimable = allocated
        if (info.st_mode & S_IFMT) == S_IFREG, let size = privateSize(of: path) {
            reclaimable = min(size, allocated)
        }
        return DiskUsage(allocated: allocated, reclaimable: reclaimable, fileCount: 1)
    }

    private static func privateSize(of path: String) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var out = [UInt8](repeating: 0, count: 64)
        let result = out.withUnsafeMutableBytes { raw in
            getattrlist(path, &request, raw.baseAddress, raw.count,
                        UInt32(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED))
        }
        guard result == 0 else { return nil }
        return out.withUnsafeBytes { raw in
            let returned = raw.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
            guard returned.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0 else { return nil }
            return raw.loadUnaligned(fromByteOffset: 4 + MemoryLayout<attribute_set_t>.size, as: Int64.self)
        }
    }
}

// MARK: - Walking

/// Directories waiting to be read, shared by the threads walking one tree.
/// A thread waits for more work while others are still busy, and all stop once
/// nothing is pending and nobody is busy.
private final class SharedWork: @unchecked Sendable {
    private let condition = NSCondition()
    var pending: [String] = []
    private var busy = 0
    private var seenLinks = Set<UInt64>()
    private let linkLock = NSLock()
    private(set) var total = DiskUsage.zero

    func addToTotal(_ usage: DiskUsage) {
        linkLock.lock()
        total += usage
        linkLock.unlock()
    }

    func next() -> String? {
        condition.lock()
        defer { condition.unlock() }
        while pending.isEmpty && busy > 0 { condition.wait() }
        guard let directory = pending.popLast() else {
            condition.broadcast()
            return nil
        }
        busy += 1
        return directory
    }

    func finish(adding directories: [String]) {
        condition.lock()
        pending.append(contentsOf: directories)
        busy -= 1
        condition.broadcast()
        condition.unlock()
    }

    /// Files with more than one hard link are counted only the first time.
    func firstSighting(of fileID: UInt64) -> Bool {
        linkLock.lock()
        defer { linkLock.unlock() }
        return seenLinks.insert(fileID).inserted
    }
}

private struct Walker {
    let work: SharedWork
    var usage = DiskUsage.zero
    private var buffer = [UInt8](repeating: 0, count: 128 * 1024)

    init(work: SharedWork) { self.work = work }

    mutating func run() {
        while let directory = work.next() {
            var found: [String] = []
            read(directory, into: &found)
            work.finish(adding: found)
        }
    }

    private mutating func read(_ directory: String, into found: inout [String]) {
        let fd = open(directory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var request = BulkRequest.attributes
        let options = UInt64(FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED)

        while true {
            let count = buffer.withUnsafeMutableBytes { raw in
                getattrlistbulk(fd, &request, raw.baseAddress, raw.count, options)
            }
            guard count > 0 else { return }

            buffer.withUnsafeBytes { raw in
                var offset = 0
                for _ in 0..<count {
                    let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                    add(BulkEntry(raw, at: offset), in: directory, found: &found)
                    offset += length
                }
            }
        }
    }

    private mutating func add(_ entry: BulkEntry, in directory: String, found: inout [String]) {
        if entry.type == VDIR.rawValue {
            if let name = entry.name, name != ".", name != ".." {
                found.append(directory + "/" + name)
            }
            return
        }
        guard let allocated = entry.allocated else { return }
        if entry.linkCount > 1, let id = entry.fileID, !work.firstSighting(of: id) { return }
        let reclaimable = entry.privateSize.map { min($0, allocated) } ?? allocated
        usage += DiskUsage(allocated: allocated, reclaimable: reclaimable, fileCount: 1)
    }
}

// MARK: - getattrlistbulk parsing

private enum BulkRequest {
    static let common = attrgroup_t(ATTR_CMN_RETURNED_ATTRS)
        | attrgroup_t(ATTR_CMN_NAME) | attrgroup_t(ATTR_CMN_OBJTYPE) | attrgroup_t(ATTR_CMN_FILEID)
    static let file = attrgroup_t(ATTR_FILE_LINKCOUNT) | attrgroup_t(ATTR_FILE_ALLOCSIZE)
    static let extended = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)

    static var attributes: attrlist {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = common
        list.fileattr = file
        list.forkattr = extended
        return list
    }
}

/// One entry in a `getattrlistbulk` buffer. Attributes come packed in bit order
/// (common, then file, then extended), and only the ones the volume returned.
private struct BulkEntry {
    var name: String?
    var type: UInt32 = 0
    var fileID: UInt64?
    var linkCount: UInt32 = 1
    var allocated: Int64?
    var privateSize: Int64?

    init(_ raw: UnsafeRawBufferPointer, at start: Int) {
        var cursor = start + 4  // skip the entry length
        let returned = raw.loadUnaligned(fromByteOffset: cursor, as: attribute_set_t.self)
        cursor += MemoryLayout<attribute_set_t>.size

        if returned.commonattr & attrgroup_t(ATTR_CMN_NAME) != 0 {
            let reference = raw.loadUnaligned(fromByteOffset: cursor, as: attrreference_t.self)
            let nameStart = cursor + Int(reference.attr_dataoffset)
            let nameLength = Int(reference.attr_length) - 1  // drop the trailing NUL
            if nameLength > 0, nameStart + nameLength <= raw.count {
                name = String(decoding: UnsafeRawBufferPointer(rebasing: raw[nameStart..<nameStart + nameLength]),
                              as: UTF8.self)
            }
            cursor += MemoryLayout<attrreference_t>.size
        }
        if returned.commonattr & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            type = raw.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
            cursor += 4
        }
        if returned.commonattr & attrgroup_t(ATTR_CMN_FILEID) != 0 {
            fileID = raw.loadUnaligned(fromByteOffset: cursor, as: UInt64.self)
            cursor += 8
        }
        if returned.fileattr & attrgroup_t(ATTR_FILE_LINKCOUNT) != 0 {
            linkCount = raw.loadUnaligned(fromByteOffset: cursor, as: UInt32.self)
            cursor += 4
        }
        if returned.fileattr & attrgroup_t(ATTR_FILE_ALLOCSIZE) != 0 {
            allocated = raw.loadUnaligned(fromByteOffset: cursor, as: Int64.self)
            cursor += 8
        }
        if returned.forkattr & attrgroup_t(ATTR_CMNEXT_PRIVATESIZE) != 0 {
            privateSize = raw.loadUnaligned(fromByteOffset: cursor, as: Int64.self)
            cursor += 8
        }
    }
}
