#if DEBUG
import AppKit

/// Debug builds only: when launched with `STACHE_SNAPSHOT=/path/to/file.png`, saves a
/// picture of the main window after a few seconds, then quits. Lets layout be
/// checked from the command line without screen recording permission.
enum DebugSnapshot {
    static func scheduleIfRequested() {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STACHE_SNAPSHOT"] else { return }
        // STACHE_SNAPSHOT_DELAY=10 waits longer, for pages that take a while to scan.
        let delay = environment["STACHE_SNAPSHOT_DELAY"].flatMap(Double.init) ?? 4
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            if let selector = ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_SELECT"] {
                NotificationCenter.default.post(name: .debugSelect, object: selector)
                try? await Task.sleep(for: .seconds(1))
            }
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }
}

extension Notification.Name {
    static let debugSelect = Notification.Name("StacheDebugSelect")
}
#endif
