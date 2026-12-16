import Foundation
import Testing
@testable import StacheKit

struct CommandLineToolTests {
    @Test func permissionsAreNamedForWhereStacheRuns() {
        #expect(PermissionHolder.name(bundleID: "com.joeyscarim.stache", environment: ["TERM_PROGRAM": "Apple_Terminal"]) == "Stache")
        #expect(PermissionHolder.name(bundleID: nil, environment: ["TERM_PROGRAM": "Apple_Terminal"]) == "Terminal")
        #expect(PermissionHolder.name(bundleID: "com.joeyscarim.stache.cli", environment: ["TERM_PROGRAM": "iTerm.app"]) == "iTerm")
        #expect(PermissionHolder.name(bundleID: nil, environment: ["__CFBundleIdentifier": "com.apple.Terminal"]) == "Terminal")
        #expect(PermissionHolder.name(bundleID: nil, environment: [:]) == "your terminal app")
    }

    /// A folder with two copies of Stache, each with its command, and an empty `bin`.
    private func setUp() throws -> (root: URL, tool: CommandLineTool, otherCopy: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "stache-cli-\(UUID().uuidString)")
        var commands: [URL] = []
        for app in ["Stache.app", "Old/Stache.app"] {
            let command = root.appending(path: "\(app)/Contents/Helpers/stache")
            try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: command.path, contents: Data("#!/bin/sh\n".utf8),
                                           attributes: [.posixPermissions: 0o755])
            commands.append(command)
        }
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
        let tool = CommandLineTool(app: root.appending(path: "Stache.app"), link: root.appending(path: "bin/stache"))
        return (root, tool, commands[1])
    }

    @Test func installsAndUninstallsALink() async throws {
        let (root, tool, _) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(tool.status() == .notInstalled)
        try await tool.install()
        #expect(tool.status() == .installed)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: tool.link.path) == tool.bundled.path)

        try await tool.uninstall()
        #expect(tool.status() == .notInstalled)
        #expect(FileManager.default.fileExists(atPath: tool.bundled.path))
    }

    @Test func replacesALinkToAnotherCopyOfStache() async throws {
        let (root, tool, otherCopy) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createSymbolicLink(at: tool.link, withDestinationURL: otherCopy)
        #expect(tool.status() == .linkedToOtherCopy(otherCopy.path))
        try await tool.install()
        #expect(tool.status() == .installed)
    }

    @Test func leavesSomethingElseCalledStacheAlone() async throws {
        let (root, tool, _) = try setUp()
        defer { try? FileManager.default.removeItem(at: root) }

        FileManager.default.createFile(atPath: tool.link.path, contents: Data("someone else's".utf8))
        #expect(tool.status() == .otherFile)
        await #expect(throws: CommandLineTool.InstallError.self) { try await tool.install() }
        await #expect(throws: CommandLineTool.InstallError.self) { try await tool.uninstall() }
        #expect(try String(contentsOf: tool.link, encoding: .utf8) == "someone else's")

        // A link to some other program counts too.
        try FileManager.default.removeItem(at: tool.link)
        try FileManager.default.createSymbolicLink(atPath: tool.link.path, withDestinationPath: "/usr/bin/true")
        #expect(tool.status() == .otherFile)
    }

    @Test func refusesToInstallFromATranslocatedApp() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "stache-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appending(path: "AppTranslocation/0A1B2C/d/Stache.app")
        let command = app.appending(path: "Contents/Helpers/stache")
        try FileManager.default.createDirectory(at: command.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: command.path, contents: Data(), attributes: [.posixPermissions: 0o755])
        try FileManager.default.createDirectory(at: root.appending(path: "bin"), withIntermediateDirectories: true)
        let tool = CommandLineTool(app: app, link: root.appending(path: "bin/stache"))

        #expect(tool.app.path == app.path)
        #expect(tool.status() == .temporaryLocation)
        await #expect(throws: CommandLineTool.InstallError.self) { try await tool.install() }
        #expect(!FileManager.default.fileExists(atPath: tool.link.path))

        // A link made earlier can still be removed.
        try FileManager.default.createSymbolicLink(at: tool.link, withDestinationURL: command)
        try await tool.uninstall()
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: tool.link.path)) == nil)
        #expect(!CommandLineTool.isTemporaryLocation(URL(fileURLWithPath: "/Applications/Stache.app")))
    }

    @Test func unavailableWithoutTheBundledCommand() throws {
        let tool = CommandLineTool(app: URL(fileURLWithPath: "/nonexistent/Stache.app"))
        #expect(tool.status() == .unavailable)
    }

    @Test func refusesPathsThatNeedEscaping() {
        #expect(throws: CommandLineTool.InstallError.self) {
            try CommandLineTool.requireSafe(URL(fileURLWithPath: "/Users/me/Joey's Apps/Stache.app"))
        }
        #expect((try? CommandLineTool.requireSafe(URL(fileURLWithPath: "/Applications/Stache.app"))) != nil)
    }
}
