import AppKit
import Observation
import StacheKit
import SwiftUI

/// What the Apple Intelligence page shows: model sizes and the menu and button switches.
@Observable
final class AppleIntelligenceModel {
    private(set) var groups: [AppleIntelligence.ModelGroup] = []
    /// False until the first load finishes.
    private(set) var hasLoaded = false
    /// False when macOS's asset service didn't answer.
    private(set) var canReadModels = true
    private(set) var turnedOff: Set<AppleIntelligence.FeatureFlag.ID> = []
    private(set) var busy: Set<AppleIntelligence.FeatureFlag.ID> = []
    /// Flags changed since launch: they take effect after a restart.
    private(set) var changedSinceLaunch: Set<AppleIntelligence.FeatureFlag.ID> = []
    var error: String?

    /// The flags this macOS has.
    let flags = AppleIntelligence.flags.filter { $0.exists() }

    var totalBytes: Int64 { groups.reduce(0) { $0 + $1.bytes } }

    func load() async {
        let assets = await Task.detached(priority: .userInitiated) { AppleIntelligence.installedAssets() }.value
        canReadModels = assets != nil
        groups = AppleIntelligence.groups(from: assets ?? [])
        readFlags()
        hasLoaded = true
    }

    private func readFlags() {
        turnedOff = Set(flags.filter { $0.isTurnedOff() }.map(\.id))
    }

    func isShown(_ flag: AppleIntelligence.FeatureFlag) -> Bool { !turnedOff.contains(flag.id) }

    func setShown(_ flag: AppleIntelligence.FeatureFlag, _ shown: Bool) async {
        guard !busy.contains(flag.id), shown != isShown(flag) else { return }
        busy.insert(flag.id)
        defer { busy.remove(flag.id) }
        do {
            try await flag.set(turnOff: !shown)
            changedSinceLaunch.formSymmetricDifference([flag.id])
        } catch {
            // Cancelling the password prompt isn't worth an alert.
            let message = error.localizedDescription
            if !message.contains("User canceled") && !message.contains("-128") { self.error = message }
        }
        readFlags()
    }
}

/// Apple Intelligence's on-device models, and switches for the menus and buttons Apple has no setting for.
struct AppleIntelligenceView: View {
    let model: AppleIntelligenceModel

    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!
    private static let removeMacAIURL = URL(string: "https://github.com/omlahore/RemoveMacAI")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ModelsCard(model: model, settingsURL: Self.settingsURL)
                if !model.flags.isEmpty {
                    MenusCard(model: model)
                }
                RemoveCompletelyCard(url: Self.removeMacAIURL)
            }
            .frame(maxWidth: 760)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Apple Intelligence")
        .navigationSubtitle(model.hasLoaded && model.canReadModels ? "\(model.totalBytes.bytesText) of on-device models" : "")
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.load() } }
            }
        }
        .alert("Couldn't change the setting", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .task { await model.load() }
    }
}

private struct ModelsCard: View {
    let model: AppleIntelligenceModel
    let settingsURL: URL

    var body: some View {
        AICard {
            VStack(alignment: .leading, spacing: 4) {
                Label("On-device models", systemImage: "apple.intelligence")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                if !model.hasLoaded {
                    ProgressView().controlSize(.small).padding(.vertical, 8)
                } else if !model.canReadModels {
                    Text("macOS didn't say how much space its models use.")
                        .foregroundStyle(.secondary)
                } else {
                    Text(model.totalBytes.bytesText)
                        .font(.system(size: 40, weight: .bold))
                        .monospacedDigit()
                    Text("Downloaded by macOS for Apple Intelligence, Siri, Photos and Xcode.")
                        .foregroundStyle(.secondary)
                }
            }

            if !model.groups.isEmpty {
                let largest = model.groups.map(\.bytes).max() ?? 1
                VStack(spacing: 12) {
                    ForEach(model.groups) { group in
                        ModelRow(group: group, fraction: Double(group.bytes) / Double(max(largest, 1)))
                    }
                }
                .padding(.top, 4)
            }

            Divider()

            Label {
                Text("These live in a folder macOS protects, so Stache can't delete them. Turn Apple Intelligence off and macOS removes its models on its own schedule. Xcode's model goes when you turn off predictive code completion in Xcode.")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "lock")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            Button("Open Apple Intelligence & Siri Settings") { NSWorkspace.shared.open(settingsURL) }
        }
    }
}

private struct ModelRow: View {
    let group: AppleIntelligence.ModelGroup
    let fraction: Double

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: group.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(group.title)
                    Spacer()
                    Text(group.bytes.bytesText)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                GeometryReader { proxy in
                    Capsule()
                        .fill(.tint)
                        .frame(width: max(4, proxy.size.width * fraction))
                }
                .frame(height: 5)
                Text(group.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !group.versions.isEmpty {
                    VersionList(group: group)
                        .padding(.top, 4)
                }
            }
        }
    }
}

/// The versions of a model macOS keeps, with the older ones marked as likely unused.
private struct VersionList: View {
    let group: AppleIntelligence.ModelGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(group.versions) { version in
                HStack(spacing: 8) {
                    Text("Version \(version.number)")
                        .font(.callout)
                    if version.isNewest {
                        Tag(text: "Newest", color: .green)
                    } else {
                        Tag(text: "Likely unused", color: .orange)
                    }
                    Spacer()
                    Text(version.bytes.bytesText)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            if group.sharedBytes > 0 {
                HStack {
                    Text("Shared files")
                        .font(.callout)
                    Spacer()
                    Text(group.sharedBytes.bytesText)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            Text("\(group.olderVersionBytes.bytesText) is older versions, likely left over from earlier updates. Only the newest is used, but macOS keeps the rest until the feature is turned off.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(.fill.quaternary, in: .rect(cornerRadius: 8))
    }
}

private struct Tag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
    }
}

private struct MenusCard: View {
    let model: AppleIntelligenceModel

    var body: some View {
        AICard {
            VStack(alignment: .leading, spacing: 4) {
                Text("Menus and buttons")
                    .font(.headline)
                Text("macOS has no setting for these. Stache turns them off with the same feature-flag overrides people use in Terminal, in /Library/Preferences/FeatureFlags. It asks for your password, and switching one back on undoes it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(model.flags) { flag in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flag.title)
                        Text(flag.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    if model.busy.contains(flag.id) {
                        ProgressView().controlSize(.small)
                    }
                    Toggle(flag.title, isOn: Binding(
                        get: { model.isShown(flag) },
                        set: { shown in Task { await model.setShown(flag, shown) } }))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .disabled(model.busy.contains(flag.id))
                }
            }

            if !model.changedSinceLaunch.isEmpty {
                Label("Restart your Mac to apply the change.", systemImage: "arrow.clockwise.circle")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        }
    }
}

private struct RemoveCompletelyCard: View {
    let url: URL

    var body: some View {
        AICard {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "trash.slash")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Removing the models completely")
                        .font(.headline)
                    Text("RemoveMacAI, a free open-source app, asks macOS's asset service to delete the models right away, switches off each feature one by one, and stops the models from downloading again. It installs a configuration profile you approve in System Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("RemoveMacAI on GitHub") { NSWorkspace.shared.open(url) }
                        .padding(.top, 2)
                }
            }
        }
    }
}

/// The rounded panel the Overview uses.
private struct AICard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)))
    }
}
