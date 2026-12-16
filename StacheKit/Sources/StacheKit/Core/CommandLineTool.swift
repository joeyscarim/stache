import Foundation

/// The `stache` command that ships inside the app (`Stache.app/Contents/Helpers/stache`),
/// and the link in `/usr/local/bin` that puts it on the PATH.
///
/// Installing makes a symbolic link rather than a copy, so the command updates with the app.
/// If `/usr/local/bin` isn't writable, macOS asks for an administrator password.
public struct CommandLineTool: Sendable {
    /// The command inside the app.
    public let bundled: URL
    /// Where the link goes.
    public let link: URL

    public static let defaultLink = URL(fileURLWithPath: "/usr/local/bin/stache")

    public init(bundled: URL, link: URL = Self.defaultLink) {
        self.bundled = bundled
        self.link = link
    }

    /// The command inside the app at `appURL`.
    public init(app appURL: URL, link: URL = Self.defaultLink) {
        self.init(bundled: appURL.appending(path: "Contents/Helpers/stache"), link: link)
    }

    public enum Status: Sendable, Equatable {
        /// This copy of the app has no command to install (like a build without it).
        case unavailable
        /// The app is running from a disk image, or from the temporary copy macOS makes of an
        /// app opened from Downloads. A link to it would break, so Stache has to be moved first.
        case temporaryLocation
        case notInstalled
        /// The link points at this app's command.
        case installed
        /// The link points at another copy of Stache, like an older one. Installing replaces it.
        case linkedToOtherCopy(String)
        /// Something else called `stache` is there. Stache leaves it alone.
        case otherFile
    }

    public func status() -> Status {
        guard FileManager.default.isExecutableFile(atPath: bundled.path) else { return .unavailable }
        if Self.isTemporaryLocation(app) { return .temporaryLocation }
        return linkStatus()
    }

    /// What's at `link`, wherever this copy of the app is running from.
    private func linkStatus() -> Status {
        // Not following the link: what's at `link` itself.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: link.path) else { return .notInstalled }
        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink,
              let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)
        else { return .otherFile }

        let target = URL(fileURLWithPath: destination, relativeTo: link.deletingLastPathComponent()).standardizedFileURL
        if Self.canonical(target) == Self.canonical(bundled) { return .installed }
        return target.path.hasSuffix(".app/Contents/Helpers/stache") ? .linkedToOtherCopy(target.path) : .otherFile
    }

    /// The app the command is in: `Stache.app` for `Stache.app/Contents/Helpers/stache`.
    public var app: URL {
        bundled.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// True for an app on a disk image (or any read-only disk), or one macOS translocated: when an
    /// app downloaded from the internet is opened where it is, macOS runs it from a random
    /// read-only folder that goes away when the app quits.
    public static func isTemporaryLocation(_ app: URL) -> Bool {
        if app.path.contains("/AppTranslocation/") { return true }
        return (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly == true
    }

    public enum InstallError: LocalizedError {
        case temporaryLocation
        case occupied(String)
        case unsafePath(String)
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .temporaryLocation:
                "Stache is running from a disk image or a temporary folder, so the command would stop working. Drag Stache to the Applications folder, open it from there, and try again."
            case .occupied(let path): "Another command is already installed at \(path). Stache leaves it alone."
            case .unsafePath(let path): "Stache can't install from \(path). Move Stache to the Applications folder and try again."
            case .failed(let message): message
            }
        }
    }

    /// Links the command into place, replacing a link to another copy of Stache.
    public func install() async throws {
        switch status() {
        case .installed: return
        case .unavailable: throw InstallError.failed("This copy of Stache doesn't include the command.")
        case .temporaryLocation: throw InstallError.temporaryLocation
        case .otherFile: throw InstallError.occupied(link.path)
        case .notInstalled, .linkedToOtherCopy: break
        }
        let folder = link.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: folder.path) {
            try? FileManager.default.removeItem(at: link)
            do {
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bundled)
            } catch {
                throw InstallError.failed(error.localizedDescription)
            }
        } else {
            try Self.requireSafe(bundled)
            try Self.requireSafe(link)
            // `-h` replaces an existing link instead of following it.
            try await runAsAdministrator(
                "/bin/mkdir -p '\(folder.path)' && /bin/ln -sfh '\(bundled.path)' '\(link.path)'",
                prompt: "Stache wants to install the stache command in \(folder.path).")
        }
    }

    /// Removes the link, if it points at a copy of Stache.
    /// Works from a temporary location too, so a link can always be taken away.
    public func uninstall() async throws {
        switch linkStatus() {
        case .installed, .linkedToOtherCopy: break
        case .notInstalled, .unavailable, .temporaryLocation: return
        case .otherFile: throw InstallError.occupied(link.path)
        }
        if FileManager.default.isWritableFile(atPath: link.deletingLastPathComponent().path) {
            do {
                try FileManager.default.removeItem(at: link)
            } catch {
                throw InstallError.failed(error.localizedDescription)
            }
        } else {
            try Self.requireSafe(link)
            try await runAsAdministrator("/bin/unlink '\(link.path)'",
                                         prompt: "Stache wants to remove the stache command.")
        }
    }

    /// Paths go inside single quotes in a shell command that's inside an AppleScript string.
    static func requireSafe(_ url: URL) throws {
        guard !url.path.contains(where: { "'\"\\".contains($0) }) else { throw InstallError.unsafePath(url.path) }
    }

    private func runAsAdministrator(_ command: String, prompt: String) async throws {
        let output = try await Shell.run("/usr/bin/osascript", Shell.administratorArguments(command, prompt: prompt))
        guard output.status == 0 else {
            // -128: the password prompt was cancelled.
            if output.errorText.contains("-128") { throw CancellationError() }
            throw InstallError.failed(output.errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func canonical(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
}
