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
                // Checking for app updates reads feeds over the network, so give it longer.
                try? await Task.sleep(for: .seconds(selector == "check" ? (environment["STACHE_SNAPSHOT_CHECK_WAIT"].flatMap(Double.init) ?? 5) : 1))
            }
            // The Settings window when STACHE_SNAPSHOT_SETTINGS opened it, else the main window.
            let wantsSettings = environment["STACHE_SNAPSHOT_SETTINGS"] != nil
            guard let window = NSApp.windows.first(where: {
                $0.isVisible && $0.contentView != nil && (!wantsSettings || $0.identifier?.rawValue.contains("Settings") == true)
            }) ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }) else { exit(1) }
            // STACHE_SNAPSHOT_HEIGHT=2000 makes the window taller first, to see the bottom of long pages.
            if let height = environment["STACHE_SNAPSHOT_HEIGHT"].flatMap(Double.init) {
                var frame = window.frame
                frame.origin.y -= height - frame.height
                frame.size.height = height
                window.setFrame(frame, display: true)
                try? await Task.sleep(for: .seconds(1))
            }
            // A sheet is its own window: picture it instead when one is open.
            let shown = window.attachedSheet ?? window
            guard let view = shown.contentView?.superview ?? shown.contentView,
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
