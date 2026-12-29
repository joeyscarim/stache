import Foundation

/// A picture to show in place of a symbol, like a project's app icon.
public struct ImageIcon: Sendable, Hashable {
    public var url: URL
    /// iOS icons are stored as squares and shown with rounded corners. Mac icons
    /// already have their shape and transparent margins.
    public var isSquare: Bool

    public init(url: URL, isSquare: Bool) {
        self.url = url
        self.isSquare = isSquare
    }
}

/// Finds an Xcode project's app icon in its asset catalog, so the Projects page can
/// show it beside the project.
enum ProjectIcon {
    /// Folders that hold build output or dependencies, never the app's own assets.
    static let skippedNames: Set<String> = ["build", "Pods", "node_modules", "DerivedData", "Carthage", "vendor", "Library"]
    static let skippedExtensions: Set<String> = ["app", "xcodeproj", "xcworkspace", "framework", "bundle", "xcresult"]

    /// The nearest `AppIcon.appiconset`, searched a few folders deep. Alternate icons
    /// (`AppIcon-Ocean`) are left out.
    static func find(in project: URL, depth maxDepth: Int = 4) -> ImageIcon? {
        var level = [project]
        for _ in 0...maxDepth {
            var next: [URL] = []
            for folder in level.sorted(by: { $0.path < $1.path }) {
                for entry in LocalFiles.folders(in: folder) {
                    let name = entry.lastPathComponent
                    if entry.pathExtension == "xcassets" {
                        if let icon = icon(inSet: entry.appending(path: "AppIcon.appiconset")) { return icon }
                    } else if !skippedNames.contains(name), !skippedExtensions.contains(entry.pathExtension) {
                        next.append(entry)
                    }
                }
            }
            level = next
        }
        return nil
    }

    /// The image in an icon set's Contents.json that suits a small icon: the smallest
    /// at least 128 pixels wide, or else the largest. Dark and tinted variants are skipped.
    static func icon(inSet set: URL) -> ImageIcon? {
        guard let data = try? Data(contentsOf: set.appending(path: "Contents.json")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let images = json["images"] as? [[String: Any]] else { return nil }
        let candidates = images.compactMap { image -> (url: URL, pixels: Double, idiom: String)? in
            guard image["appearances"] == nil, let name = image["filename"] as? String else { return nil }
            let url = set.appending(path: name)
            guard LocalFiles.exists(url) else { return nil }
            let points = (image["size"] as? String)?.split(separator: "x").first.flatMap { Double($0) } ?? 1024
            let scale = (image["scale"] as? String)?.dropLast().description ?? "1"
            return (url, points * (Double(scale) ?? 1), image["idiom"] as? String ?? "universal")
        }
        let best = candidates.filter { $0.pixels >= 128 }.min { $0.pixels < $1.pixels }
            ?? candidates.max { $0.pixels < $1.pixels }
        return best.map { ImageIcon(url: $0.url, isSquare: $0.idiom != "mac") }
    }
}
