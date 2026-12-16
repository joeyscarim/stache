import Foundation
import Observation
import StacheKit

/// Installing the `stache` command that ships inside the app, from Settings or the app menu.
@Observable
final class CommandLineToolModel {
    let tool = CommandLineTool(app: Bundle.main.bundleURL)
    private(set) var status: CommandLineTool.Status = .notInstalled
    private(set) var isWorking = false
    /// What went wrong the last time, shown until the next try.
    var errorMessage: String?
    /// Set after installing from the app menu, to say how to use it.
    var showsInstalledAlert = false
    /// An error from the app menu, shown in an alert (Settings shows `errorMessage` itself).
    var menuErrorMessage: String?

    init() {
        refresh()
    }

    func refresh() {
        status = tool.status()
    }

    var linkPath: String { tool.link.path }

    func install(fromMenu: Bool = false) async {
        await run { try await tool.install() }
        guard fromMenu else { return }
        if status == .installed { showsInstalledAlert = true }
        menuErrorMessage = errorMessage
    }

    func uninstall(fromMenu: Bool = false) async {
        await run { try await tool.uninstall() }
        if fromMenu { menuErrorMessage = errorMessage }
    }

    private func run(_ work: () async throws -> Void) async {
        isWorking = true
        errorMessage = nil
        defer {
            isWorking = false
            refresh()
        }
        do {
            try await work()
        } catch is CancellationError {
            // The password prompt was cancelled.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
