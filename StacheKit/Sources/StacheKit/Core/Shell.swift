import Foundation

/// Runs command-line tools like `xcrun simctl` and `brew`.
public enum Shell {
    public struct Output: Sendable {
        public var status: Int32
        public var data: Data
        public var errorText: String

        public var text: String { String(decoding: data, as: UTF8.self) }
    }

    /// Runs `executable` with `arguments` and collects its output.
    /// Throws only if the tool can't be started; check `status` for failures.
    public static func run(_ executable: String, _ arguments: [String]) async throws -> Output {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            try process.run()

            // Read both pipes while the process runs so neither fills up and blocks it.
            async let errorData = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }.value
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errors = await errorData
            process.waitUntilExit()
            return Output(status: process.terminationStatus, data: data,
                          errorText: String(decoding: errors, as: UTF8.self))
        }.value
    }
}
