import Foundation
import Sparkle
import StacheKit

/// Installs one app's update with Sparkle, the way the app's own Check for Updates would.
///
/// Sparkle runs against the other app's bundle (`SPUUpdater(hostBundle:)`), so it reads that
/// app's update feed and public key, checks the download's signature against them, replaces
/// the app, and opens it again if it was open. This user driver answers every question
/// Sparkle would ask in its own windows and reports progress instead.
final class SparkleInstaller: NSObject, SPUUserDriver, SPUUpdaterDelegate {
    enum Event {
        /// Download progress from 0 to 1, or nil until the size is known.
        case downloading(Double?)
        case extracting(Double)
        case installing
        case finished
        case failed(String)
    }

    private let app: SparkleApp
    private let release: SparkleRelease
    private let relaunch: Bool
    private let onEvent: (Event) -> Void
    private var updater: SPUUpdater?
    private var expectedBytes: UInt64 = 0
    private var receivedBytes: UInt64 = 0
    private var isDone = false
    private var continuation: CheckedContinuation<Void, Never>?

    /// - Parameter relaunch: Open the app after updating. Pass whether it was open.
    init(app: SparkleApp, release: SparkleRelease, relaunch: Bool, onEvent: @escaping (Event) -> Void) {
        self.app = app
        self.release = release
        self.relaunch = relaunch
        self.onEvent = onEvent
    }

    /// Runs the update and returns once it has finished or failed.
    func run() async {
        guard let bundle = Bundle(url: app.url) else {
            finish(.failed("\(app.name) isn't at \(app.url.path) anymore."))
            return
        }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            let updater = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: self)
            self.updater = updater
            do {
                try updater.start()
                updater.checkForUpdates()
            } catch {
                finish(.failed(error.localizedDescription))
            }
        }
    }

    private func finish(_ event: Event) {
        guard !isDone else { return }
        isDone = true
        onEvent(event)
        continuation?.resume()
        continuation = nil
        updater = nil
    }

    // MARK: SPUUpdaterDelegate

    func feedURLString(for updater: SPUUpdater) -> String? {
        app.feedURL?.absoluteString
    }

    /// Only the default channel, as the check used.
    /// The default channel, plus the beta's channel when the page offered a beta.
    func allowedChannels(for updater: SPUUpdater) -> Set<String> { release.channel.map { [$0] } ?? [] }

    /// The release the page showed, so what's installed is what was offered.
    func bestValidUpdate(in appcast: SUAppcast, for updater: SPUUpdater) -> SUAppcastItem? {
        appcast.items.first { $0.versionString == release.version } ?? SUAppcastItem.empty()
    }

    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool { false }

    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool { relaunch }

    // MARK: SPUUserDriver

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        // Not reached (permission prompts are turned off above). Answer without changing anything.
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: updater?.automaticallyChecksForUpdates ?? false,
                                         sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}

    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if appcastItem.isInformationOnlyUpdate {
            reply(.dismiss)
            finish(.failed("This version is only available from the developer's website."))
            return
        }
        onEvent(.downloading(nil))
        reply(.install)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(.failed("Sparkle didn't find version \(release.displayVersion) for \(app.name) anymore. Check again."))
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(.failed(error.localizedDescription))
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        onEvent(.downloading(nil))
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expectedBytes = expectedContentLength
        receivedBytes = 0
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedBytes += length
        onEvent(.downloading(expectedBytes > 0 ? min(1, Double(receivedBytes) / Double(expectedBytes)) : nil))
    }

    func showDownloadDidStartExtractingUpdate() {
        onEvent(.extracting(0))
    }

    func showExtractionReceivedProgress(_ progress: Double) {
        onEvent(.extracting(progress))
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(.install)
    }

    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        onEvent(.installing)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        acknowledgement()
        finish(.finished)
    }

    func showUpdateInFocus() {}

    func dismissUpdateInstallation() {
        // Sparkle ends every session here. If nothing was reported yet, it stopped early,
        // like when the app refused to quit.
        finish(.failed("The update stopped before it was installed."))
    }
}
