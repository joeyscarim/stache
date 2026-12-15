import Foundation

public struct SimulatorDevice: Sendable, Hashable {
    public var udid: String
    public var name: String
    public var state: String
    public var isAvailable: Bool
    public var availabilityError: String?
    public var lastUsed: Date?
    /// The device's folder, `~/Library/Developer/CoreSimulator/Devices/<udid>`.
    public var folder: URL?
    /// Like `com.apple.CoreSimulator.SimRuntime.iOS-27-0`.
    public var runtimeID: String

    public var isBooted: Bool { state == "Booted" }

    public init(udid: String, name: String, state: String, isAvailable: Bool,
                availabilityError: String? = nil, lastUsed: Date? = nil, folder: URL? = nil, runtimeID: String) {
        self.udid = udid
        self.name = name
        self.state = state
        self.isAvailable = isAvailable
        self.availabilityError = availabilityError
        self.lastUsed = lastUsed
        self.folder = folder
        self.runtimeID = runtimeID
    }
}

public struct SimulatorRuntime: Sendable, Hashable {
    /// The disk image's ID, which `simctl runtime delete` takes.
    public var identifier: String
    public var version: String
    public var build: String
    /// Like `com.apple.platform.iphonesimulator`.
    public var platformID: String
    /// Like `com.apple.CoreSimulator.SimRuntime.iOS-27-0`.
    public var runtimeID: String?
    public var sizeBytes: Int64
    public var isDeletable: Bool
    public var state: String
    public var lastUsed: Date?

    public init(identifier: String, version: String, build: String, platformID: String, runtimeID: String?,
                sizeBytes: Int64, isDeletable: Bool, state: String, lastUsed: Date?) {
        self.identifier = identifier
        self.version = version
        self.build = build
        self.platformID = platformID
        self.runtimeID = runtimeID
        self.sizeBytes = sizeBytes
        self.isDeletable = isDeletable
        self.state = state
        self.lastUsed = lastUsed
    }
}

/// Where simulator devices and runtimes come from. `Simctl` in the app, a fake in tests.
public protocol SimulatorProviding: Sendable {
    func devices() async throws -> [SimulatorDevice]
    func runtimes() async throws -> [SimulatorRuntime]
}

/// Reads simulators and runtimes from `xcrun simctl … -j`.
public struct Simctl: SimulatorProviding {
    public static let xcrun = "/usr/bin/xcrun"

    public init() {}

    public func devices() async throws -> [SimulatorDevice] {
        let json = try await runJSON(["simctl", "list", "devices", "-j"])
        return try Self.parseDevices(json)
    }

    public func runtimes() async throws -> [SimulatorRuntime] {
        let json = try await runJSON(["simctl", "runtime", "list", "-j"])
        return try Self.parseRuntimes(json)
    }

    private func runJSON(_ arguments: [String]) async throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: Self.xcrun) else { throw SimctlError.missingTools }
        let output = try await Shell.run(Self.xcrun, arguments)
        guard output.status == 0 else {
            throw SimctlError.failed(output.errorText.isEmpty ? "exit code \(output.status)" : output.errorText)
        }
        // simctl sometimes prints progress before the JSON; start at the first brace.
        guard let start = output.data.firstIndex(of: UInt8(ascii: "{")) else { throw SimctlError.unreadable }
        return output.data[start...]
    }

    // MARK: Parsing

    public static func parseDevices(_ json: Data) throws -> [SimulatorDevice] {
        struct List: Decodable { var devices: [String: [Device]] }
        struct Device: Decodable {
            var udid: String
            var name: String
            var state: String?
            var isAvailable: Bool?
            var availabilityError: String?
            var lastUsedAt: String?
            var dataPath: String?
        }
        let list = try JSONDecoder().decode(List.self, from: json)
        return list.devices.flatMap { runtimeID, devices in
            devices.map { device in
                SimulatorDevice(
                    udid: device.udid,
                    name: device.name,
                    state: device.state ?? "Shutdown",
                    isAvailable: device.isAvailable ?? true,
                    availabilityError: device.availabilityError,
                    lastUsed: device.lastUsedAt.flatMap(parseDate),
                    folder: device.dataPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent() },
                    runtimeID: runtimeID
                )
            }
        }
    }

    public static func parseRuntimes(_ json: Data) throws -> [SimulatorRuntime] {
        struct Runtime: Decodable {
            var identifier: String
            var version: String?
            var build: String?
            var platformIdentifier: String?
            var runtimeIdentifier: String?
            var sizeBytes: Int64?
            var deletable: Bool?
            var state: String?
            var lastUsedAt: String?
        }
        let runtimes = try JSONDecoder().decode([String: Runtime].self, from: json)
        return runtimes.values.map { runtime in
            SimulatorRuntime(
                identifier: runtime.identifier,
                version: runtime.version ?? "?",
                build: runtime.build ?? "",
                platformID: runtime.platformIdentifier ?? "",
                runtimeID: runtime.runtimeIdentifier,
                sizeBytes: runtime.sizeBytes ?? 0,
                isDeletable: runtime.deletable ?? true,
                state: runtime.state ?? "Ready",
                lastUsed: runtime.lastUsedAt.flatMap(parseDate)
            )
        }
    }

    static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-27-0" → "iOS 27.0"
    public static func runtimeName(_ runtimeID: String) -> String {
        guard let last = runtimeID.split(separator: ".").last else { return runtimeID }
        let parts = last.split(separator: "-")
        guard let platform = parts.first, parts.count > 1 else { return String(last) }
        return "\(platform) " + parts.dropFirst().joined(separator: ".")
    }

    /// "com.apple.platform.iphonesimulator" → "iOS"
    public static func platformName(_ platformID: String) -> String {
        switch platformID.split(separator: ".").last {
        case "iphonesimulator": "iOS"
        case "appletvsimulator": "tvOS"
        case "watchsimulator": "watchOS"
        case "xrsimulator": "visionOS"
        case let other?: String(other)
        case nil: platformID
        }
    }
}

public enum SimctlError: LocalizedError {
    case missingTools
    case failed(String)
    case unreadable

    public var errorDescription: String? {
        switch self {
        case .missingTools: "Xcode's command line tools aren't installed."
        case .failed(let message): message.trimmingCharacters(in: .whitespacesAndNewlines)
        case .unreadable: "simctl returned something Stache couldn't read."
        }
    }
}
