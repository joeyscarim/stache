import Foundation

/// Runs command-line tools like `xcrun simctl` and `brew`.
public enum Shell {
    /// Arguments for `/usr/bin/osascript` that run `command` as root after macOS asks for an
    /// administrator password. `command` and `prompt` must not contain straight double quotes.
    public static func administratorArguments(_ command: String, prompt: String) -> [String] {
        precondition(!command.contains("\"") && !prompt.contains("\""), "Quotes would end the AppleScript string")
        return ["-e", "do shell script \"\(command)\" with prompt \"\(prompt)\" with administrator privileges"]
    }

    public struct Output: Sendable {
        public var status: Int32
        public var data: Data
        public var errorText: String

        public var text: String { String(decoding: data, as: UTF8.self) }
    }

    /// Runs `executable` with `arguments` and collects its output.
    /// Throws only if the tool can't be started; check `status` for failures.
    /// With a `timeout`, the tool is stopped if it runs longer, and `status` is nonzero.
    public static func run(_ executable: String, _ arguments: [String], timeout: Duration? = nil) async throws -> Output {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            let out = Pipe()
            let err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.standardInput = FileHandle.nullDevice
            // Not waitUntilExit: it waits on this thread's run loop and can miss the exit,
            // leaving Stache waiting forever on a tool that has already finished.
            let (exits, exited) = AsyncStream<Int32>.makeStream()
            process.terminationHandler = { process in
                exited.yield(process.terminationStatus)
                exited.finish()
            }
            try process.run()
            if let timeout {
                let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                    if process.isRunning { process.terminate() }
                }
            }

            // Read both pipes while the process runs so neither fills up and blocks it.
            async let errorData = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }.value
            let data = out.fileHandleForReading.readDataToEndOfFile()
            let errors = await errorData
            var status: Int32 = -1
            for await code in exits { status = code }
            return Output(status: status, data: data,
                          errorText: String(decoding: errors, as: UTF8.self))
        }.value
    }
}
