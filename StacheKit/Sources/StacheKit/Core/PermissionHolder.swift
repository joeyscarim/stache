import CoreServices
import Foundation

/// The app macOS checks permissions against, like Full Disk Access, for messages that tell
/// you which one to turn on. That's Stache in the app. For the `stache` command, macOS asks
/// about the terminal app it runs in, not about Stache.
public enum PermissionHolder {
    public static let appBundleID = "com.joeyscarim.stache"

    /// "Stache", "Terminal", "iTerm" and so on, or "your terminal app" if it can't tell.
    public static var name: String {
        name(bundleID: Bundle.main.bundleIdentifier, environment: ProcessInfo.processInfo.environment)
    }

    static func name(bundleID: String?, environment: [String: String]) -> String {
        if bundleID == appBundleID { return "Stache" }
        // launchd sets this to the app a command was started from.
        if let host = environment["__CFBundleIdentifier"], let name = appName(bundleID: host) { return name }
        let known = ["Apple_Terminal": "Terminal", "iTerm.app": "iTerm", "WarpTerminal": "Warp", "ghostty": "Ghostty"]
        if let program = environment["TERM_PROGRAM"], let name = known[program] { return name }
        return "your terminal app"
    }

    private static func appName(bundleID: String) -> String? {
        guard bundleID != appBundleID,
              let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL],
              let bundle = urls.first.flatMap(Bundle.init(url:))
        else { return nil }
        return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") ?? bundle.object(forInfoDictionaryKey: "CFBundleName")) as? String
    }
}
