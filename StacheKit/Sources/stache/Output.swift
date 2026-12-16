import Foundation
import StacheKit

/// Text styling for Terminal. Plain when the output isn't a terminal or `NO_COLOR` is set.
enum Style {
    static let isEnabled = isatty(STDOUT_FILENO) != 0 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

    static func bold(_ text: String) -> String { wrap(text, "1") }
    static func dim(_ text: String) -> String { wrap(text, "2") }
    static func red(_ text: String) -> String { wrap(text, "31") }
    static func green(_ text: String) -> String { wrap(text, "32") }
    static func yellow(_ text: String) -> String { wrap(text, "33") }
    static func blue(_ text: String) -> String { wrap(text, "34") }

    private static func wrap(_ text: String, _ code: String) -> String {
        isEnabled && !text.isEmpty ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
    }
}

func bytes(_ value: Int64) -> String {
    value.formatted(.byteCount(style: .file))
}

/// Pads or cuts `text` to exactly `width` characters. Style text after padding it.
func pad(_ text: String, _ width: Int) -> String {
    text.count >= width ? String(text.prefix(width - 1)) + "…" : text + String(repeating: " ", count: width - text.count)
}

/// Right-aligns `text` in `width` characters.
func padLeft(_ text: String, _ width: Int) -> String {
    text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
}

func seconds(since start: Date) -> String {
    String(format: "%.1fs", Date().timeIntervalSince(start))
}

func printError(_ message: String) {
    fflush(stdout)
    FileHandle.standardError.write(Data((Style.red("error:") + " " + message + "\n").utf8))
}

/// Shows `message` on one line of Terminal while something runs, replaced by the next one.
/// Nothing is shown when the output goes to a file or another program.
enum Progress {
    static let isEnabled = isatty(STDERR_FILENO) != 0

    static func show(_ message: String) {
        guard isEnabled else { return }
        FileHandle.standardError.write(Data("\r\u{1B}[2K\(Style.dim(message))".utf8))
    }

    static func clear() {
        guard isEnabled else { return }
        FileHandle.standardError.write(Data("\r\u{1B}[2K".utf8))
    }
}

/// What one cleaner found.
struct ScanResult: Sendable {
    var cleaner: any Cleaner
    var items: [CleanableItem]
    var notices: [String]

    /// What removing everything found would free. Categories that aren't clutter,
    /// like installed apps on the Uninstaller page, are left out, as on the Overview.
    var reclaimable: Int64 {
        let counted = Set(cleaner.categories.filter(\.countsAsCleanable).map(\.id))
        return items.filter { counted.contains($0.categoryID) }.reduce(0) { $0 + $1.usage.reclaimable }
    }
}

func scan(_ cleaner: any Cleaner) async -> ScanResult {
    var result = ScanResult(cleaner: cleaner, items: [], notices: [])
    for await event in cleaner.scan() {
        switch event {
        case .item(let item): result.items.append(item)
        case .notice(let notice): result.notices.append(notice)
        }
    }
    return result
}

/// The Stache app's settings, like the removal mode and how much it has cleaned.
var appDefaults: UserDefaults? { UserDefaults(suiteName: "com.joeyscarim.stache") }
