import Foundation

/// Apple Intelligence's on-device models and the feature flags behind its menus and buttons.
///
/// The models live in `/System/Library/AssetsV2`, which System Integrity Protection guards,
/// so Stache only reports their size. Turning the features off in System Settings is what
/// lets macOS remove them. (The asset service's inventory was mapped by pared,
/// github.com/4evy/pared, and RemoveMacAI, github.com/omlahore/RemoveMacAI, both MIT.)
public enum AppleIntelligence {
    // MARK: Models

    /// One downloaded model file set, like `com.apple.fm.code.generate_small_v3.base`.
    public struct Asset: Sendable, Hashable {
        /// Like `com.apple.MobileAsset.UAF.FM.CodeLM`.
        public var type: String
        /// Like `com.apple.fm.code.generate_small_v3.base`. Empty when macOS doesn't say.
        public var specifier: String
        public var bytes: Int64

        public init(type: String, specifier: String, bytes: Int64) {
            self.type = type
            self.specifier = specifier
            self.bytes = bytes
        }
    }

    /// A group of model downloads that one feature or app uses, like Siri or Xcode.
    public struct ModelGroup: Identifiable, Sendable, Hashable {
        public var id: String { title }
        public var title: String
        /// What uses the models, and where they're turned off.
        public var detail: String
        public var symbol: String
        public var bytes: Int64
        /// Set when the group holds more than one version of the same model, newest first.
        /// Only the newest is likely in use: older ones stay behind after updates.
        public var versions: [ModelVersion] = []

        /// Space taken by versions older than the newest.
        public var olderVersionBytes: Int64 { versions.filter { !$0.isNewest }.reduce(0) { $0 + $1.bytes } }
        /// What's left once the versions are counted, like a shared safety filter.
        public var sharedBytes: Int64 { bytes - versions.reduce(0) { $0 + $1.bytes } }
    }

    /// One version of a model that macOS keeps several of, like Xcode's `generate_small_v2`.
    public struct ModelVersion: Identifiable, Sendable, Hashable {
        public var id: String { "\(family)_v\(number)" }
        /// Like `com.apple.fm.code.generate_small`.
        public var family: String
        public var number: Int
        public var bytes: Int64
        public var isNewest: Bool
    }

    /// Every model asset on disk, from Apple's asset service. Nil if the service can't be
    /// asked (it's private, so a future macOS may change it).
    public static func installedAssets() -> [Asset]? {
        let framework = "/System/Library/PrivateFrameworks/UnifiedAssetFramework.framework/UnifiedAssetFramework"
        guard dlopen(framework, RTLD_NOW) != nil,
              let manager = NSClassFromString("UAFAssetSetManager") as? NSObject.Type else { return nil }
        let selector = NSSelectorFromString("generateInformationWithError:")
        guard manager.responds(to: selector) else { return nil }
        // Read-only: the service describes what's installed. Nil for the error pointer.
        var info: Any? = manager.perform(selector, with: nil)?.takeUnretainedValue()
        if let text = info as? String {
            info = try? JSONSerialization.jsonObject(with: Data(text.utf8))
        }
        guard let info = info as? [String: Any] else { return nil }
        return parseInventory(info)
    }

    /// The assets that are present, with their unpacked size.
    static func parseInventory(_ info: [String: Any]) -> [Asset] {
        (info["SystemAssets"] as? [[String: Any]] ?? []).compactMap { asset in
            guard asset["isPresentOnDevice"] as? Bool == true,
                  let metadata = asset["metadata"] as? [String: Any],
                  let type = metadata["AssetType"] as? String else { return nil }
            let size = metadata["com.apple.UnifiedAssetFramework.UnarchivedSize"] ?? metadata["_UnarchivedSize"]
            let specifier = metadata["com.apple.UnifiedAssetFramework.AssetSpecifier"] ?? metadata["AssetSpecifier"]
            return Asset(type: type, specifier: specifier as? String ?? "", bytes: Int64("\(size ?? 0)") ?? 0)
        }
    }

    /// `com.apple.fm.code.generate_small_v2.base` → (`com.apple.fm.code.generate_small`, 2).
    static func version(of specifier: String) -> (family: String, number: Int)? {
        guard let match = specifier.wholeMatch(of: /(.+)_v(\d+)(\.[^.]+)?/), let number = Int(match.2) else { return nil }
        return (String(match.1), number)
    }

    /// Smaller numbered files are prompt settings, like `photos_memories_global_traits_v2`
    /// and `_v3`, which macOS uses side by side. Real model versions are gigabytes.
    static let minimumVersionBytes: Int64 = 50_000_000

    /// Versions of the same model within a group, newest first. Empty unless a model has
    /// at least two versions on disk, each big enough to be a model.
    static func versions(of assets: [Asset]) -> [ModelVersion] {
        var bytes: [String: [Int: Int64]] = [:]
        for asset in assets {
            guard let version = version(of: asset.specifier) else { continue }
            bytes[version.family, default: [:]][version.number, default: 0] += asset.bytes
        }
        return bytes.keys.sorted().flatMap { family -> [ModelVersion] in
            let numbers = bytes[family]!
            guard numbers.count > 1, numbers.values.allSatisfy({ $0 >= minimumVersionBytes }),
                  let newest = numbers.keys.max() else { return [] }
            return numbers.keys.sorted(by: >).map { number in
                ModelVersion(family: family, number: number, bytes: numbers[number]!, isNewest: number == newest)
            }
        }
    }

    private struct GroupInfo {
        var title: String
        var detail: String
        var symbol: String
        /// Asset type names after `com.apple.MobileAsset.UAF.`, matched by prefix.
        var prefixes: [String]
    }

    private static let groupInfo: [GroupInfo] = [
        GroupInfo(title: "Foundation models",
                  detail: "Writing Tools, summaries, Siri and apps that use Apple's on-device model. Turned off in Apple Intelligence & Siri settings.",
                  symbol: "apple.intelligence", prefixes: ["FM.GenerativeModels", "FM.Overrides", "SummarizationKit"]),
        GroupInfo(title: "Xcode code completion",
                  detail: "Xcode's predictive code completion. Turned off in Xcode › Settings › Text Editing.",
                  symbol: "hammer", prefixes: ["FM.CodeLM"]),
        GroupInfo(title: "Images and Genmoji",
                  detail: "Image Playground and Genmoji.",
                  symbol: "face.smiling", prefixes: ["FM.Visual", "Handwriting"]),
        GroupInfo(title: "Siri",
                  detail: "Understanding requests, Siri's voice, and planning actions across apps.",
                  symbol: "waveform", prefixes: ["Siri.", "IF.", "Shortcuts."]),
        GroupInfo(title: "Language data",
                  detail: "Shared language resources for text features, Siri and dictation.",
                  symbol: "character.book.closed", prefixes: ["LinguisticData"]),
        GroupInfo(title: "Photos",
                  detail: "Spatial Photos and Clean Up in Photos.",
                  symbol: "photo", prefixes: ["Photos."]),
        GroupInfo(title: "Dictation and speech",
                  detail: "Speech recognition for dictation. Not part of Apple Intelligence, and kept when it's off.",
                  symbol: "mic", prefixes: ["Speech."]),
        GroupInfo(title: "Search and translation",
                  detail: "Spotlight query understanding and on-device translation.",
                  symbol: "magnifyingglass", prefixes: ["SearchQueryUnderstanding", "Translation."]),
    ]

    /// Groups installed assets into what uses them, largest first. Empty groups are left out.
    public static func groups(from assets: [Asset]) -> [ModelGroup] {
        let prefix = "com.apple.MobileAsset.UAF."
        var byGroup: [String: [Asset]] = [:]
        var other: [Asset] = []
        for asset in assets where asset.bytes > 0 {
            let name = asset.type.hasPrefix(prefix) ? String(asset.type.dropFirst(prefix.count)) : asset.type
            if let group = groupInfo.first(where: { $0.prefixes.contains(where: name.hasPrefix) }) {
                byGroup[group.title, default: []].append(asset)
            } else {
                other.append(asset)
            }
        }
        func total(_ assets: [Asset]) -> Int64 { assets.reduce(0) { $0 + $1.bytes } }
        var groups = groupInfo.compactMap { info -> ModelGroup? in
            guard let assets = byGroup[info.title], total(assets) > 0 else { return nil }
            return ModelGroup(title: info.title, detail: info.detail, symbol: info.symbol, bytes: total(assets),
                              versions: versions(of: assets))
        }
        if total(other) > 0 {
            groups.append(ModelGroup(title: "Other", detail: "Smaller models and settings for other system features.",
                                     symbol: "ellipsis.circle", bytes: total(other), versions: versions(of: other)))
        }
        return groups.sorted { $0.bytes > $1.bytes }
    }

    // MARK: Menus and buttons

    /// A macOS feature flag that Apple has no setting for. Turning one off writes
    /// `/Library/Preferences/FeatureFlags/Domain/<domain>.plist`, which needs an
    /// administrator password and takes effect after a restart.
    public struct FeatureFlag: Identifiable, Sendable, Hashable {
        public var id: String { "\(domain).\(key)" }
        public var domain: String
        public var key: String
        public var title: String
        public var detail: String

        /// Where macOS reads local overrides. Replaced in tests.
        public static let overridesFolder = URL(fileURLWithPath: "/Library/Preferences/FeatureFlags/Domain")
        /// Where macOS lists its own flags, used to check this one exists on the running macOS.
        public static let systemFolder = URL(fileURLWithPath: "/System/Library/FeatureFlags/Domain")

        /// True when this Mac's macOS has the flag at all.
        public func exists(in folder: URL = systemFolder) -> Bool {
            NSDictionary(contentsOf: folder.appending(path: "\(domain).plist"))?[key] != nil
        }

        /// True when a local override turns the feature off.
        public func isTurnedOff(in folder: URL = overridesFolder) -> Bool {
            let overrides = NSDictionary(contentsOf: folder.appending(path: "\(domain).plist"))
            return (overrides?[key] as? [String: Any])?["Enabled"] as? Bool == false
        }

        /// The shell command, run as root, that turns the feature off or back on.
        public func command(turnOff: Bool, folder: URL = overridesFolder) -> String {
            let file = folder.appending(path: domain).path
            return turnOff
                ? "/bin/mkdir -p \(folder.path) && /usr/bin/defaults write \(file) \(key) -dict Enabled -bool false && /bin/chmod 644 \(file).plist"
                : "/usr/bin/defaults delete \(file) \(key)"
        }

        /// Asks for an administrator password and writes the override.
        public func set(turnOff: Bool) async throws {
            let prompt = turnOff ? "Stache wants to turn off \(title)." : "Stache wants to turn \(title) back on."
            let output = try await Shell.run("/usr/bin/osascript", Shell.administratorArguments(command(turnOff: turnOff), prompt: prompt))
            guard output.status == 0 else {
                throw RemovalError.commandFailed(output.errorText.isEmpty ? output.text : output.errorText)
            }
        }
    }

    public static let flags = [
        FeatureFlag(domain: "IntelligenceFlow", key: "Campo", title: "“Ask Siri” in menus",
                    detail: "The Ask Siri item macOS adds to right-click menus in every app."),
        FeatureFlag(domain: "WritingTools", key: "LightweightUI_macOS", title: "Siri's floating buttons",
                    detail: "The Write with Siri and Writing Tools buttons that appear when you hover over or select text."),
    ]
}
