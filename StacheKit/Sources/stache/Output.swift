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

/// How wide the terminal is, so output fits a phone as well as a wide window.
enum Terminal {
    /// `COLUMNS` if it's exported (`COLUMNS=40 stache overview`), else the terminal's
    /// width, else 120 when writing to a file or another program.
    static let width: Int = {
        if let columns = ProcessInfo.processInfo.environment["COLUMNS"].flatMap(Int.init), columns > 0 { return max(columns, 30) }
        var size = winsize()
        if isatty(STDOUT_FILENO) != 0, ioctl(STDOUT_FILENO, TIOCGWINSZ, &size) == 0, size.ws_col > 0 {
            return max(Int(size.ws_col), 30)
        }
        return 120
    }()

    /// Narrow enough that the item tables go on two lines each, like on a phone.
    static var isNarrow: Bool { width < 90 }
}

/// Prints `text`, wrapping lines that are wider than the terminal at spaces. Continuation
/// lines line up with the second column of a two-column line (like help's option lists),
/// or are indented a little more than the line they continue.
func out(_ text: String = "") {
    Swift.print(text.split(separator: "\n", omittingEmptySubsequences: false)
        .map { wrapped(String($0), width: Terminal.width) }
        .joined(separator: "\n"))
}

func wrapped(_ line: String, width: Int, continuingAt hang: Int? = nil) -> String {
    guard visibleCount(line) > width else { return line }
    let plain = stripStyle(line)
    let leading = plain.prefix(while: { $0 == " " }).count
    // Indented lines continue a little further in, so a wrapped example command doesn't
    // look like two. Lines at the edge, like paragraphs, continue at the edge.
    var indent = hang ?? (leading == 0 ? 0 : leading + 2)
    // A two-column line, like "--yes   Don't ask first": the second column starts after
    // the first run of 2+ spaces. Wrapped text lines up with it if it's in the left half;
    // otherwise the second column moves to its own lines below the first.
    if hang == nil, let gap = line.dropFirst(leading).firstMatch(of: /\S {2,}(?=\S)/) {
        let column = visibleCount(String(line[..<gap.range.upperBound]))
        if column <= width / 2 {
            indent = column
        } else {
            let first = String(line[..<gap.range.lowerBound]) + String(gap.output.prefix(1))
            let second = String(repeating: " ", count: leading + 4) + line[gap.range.upperBound...]
            return wrapped(first, width: width) + "\n" + wrapped(second, width: width, continuingAt: leading + 4)
        }
    }

    var lines: [String] = []
    var current = ""
    // Each token is its spaces and the word after them, so columns keep their spacing.
    for token in tokens(line) {
        if current.isEmpty || visibleCount(current + token) <= width {
            current += token
        } else {
            lines.append(current)
            current = String(repeating: " ", count: indent) + token.drop(while: \.isWhitespace)
        }
    }
    lines.append(current)
    return lines.joined(separator: "\n")
}

/// Each word with the spaces before it. A size's unit stays with its number ("41.3 MB").
private func tokens(_ line: String) -> [String] {
    var tokens: [String] = []
    for match in line.matches(of: /\ *[^ ]+/) {
        let token = String(match.output)
        if !tokens.isEmpty, stripStyle(token).wholeMatch(of: /\ (bytes|kB|MB|GB|TB)\W*/) != nil {
            tokens[tokens.count - 1] += token
        } else {
            tokens.append(token)
        }
    }
    return tokens
}

func stripStyle(_ text: String) -> String {
    text.replacing(/\x{1B}\[[0-9;]*m/, with: "")
}

func visibleCount(_ text: String) -> Int { stripStyle(text).count }

/// Cuts plain `text` to `width` characters, ending with "…" if it was longer.
func truncated(_ text: String, _ width: Int) -> String {
    text.count > width ? String(text.prefix(max(0, width - 1))) + "…" : text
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
        // One line only: a wrapped line can't be cleared with \r.
        let line = truncated(message, Terminal.width - 1)
        FileHandle.standardError.write(Data("\r\u{1B}[2K\(Style.dim(line))".utf8))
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
