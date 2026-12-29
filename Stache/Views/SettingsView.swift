import AppKit
import StacheKit
import SwiftUI

struct SettingsView: View {
    #if DEBUG
    // STACHE_SNAPSHOT_SETTINGS=command-line opens Settings on that tab, for snapshots.
    @State private var tab = ProcessInfo.processInfo.environment["STACHE_SNAPSHOT_SETTINGS"] ?? "general"
    #else
    @State private var tab = "general"
    #endif

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: "general") {
                GeneralSettings()
            }
            Tab("Appearance", systemImage: "paintpalette", value: "appearance") {
                AppearanceSettings()
            }
            Tab("App Icon", systemImage: "app.badge", value: "app-icon") {
                AppIconSettings()
            }
            Tab("Projects", systemImage: "folder.badge.gearshape", value: "projects") {
                ProjectFolderSettings()
            }
            Tab("Command Line", systemImage: "terminal", value: "command-line") {
                CommandLineSettings()
            }
        }
        .frame(width: 500)
    }
}

/// Light or dark mode, and the color theme.
private struct AppearanceSettings: View {
    @AppStorage(AppTheme.storageKey) private var themeID = AppTheme.default.rawValue
    @AppStorage(AppAppearance.storageKey) private var appearanceID = AppAppearance.system.rawValue

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("Mode:", selection: $appearanceID) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(appearance.title).tag(appearance.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()

            VStack(alignment: .leading, spacing: 8) {
                Text("Theme")
                    .font(.headline)
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(AppTheme.allCases) { theme in
                        ThemeSwatch(theme: theme, isSelected: theme.rawValue == themeID) {
                            themeID = theme.rawValue
                        }
                    }
                }
            }
        }
        .padding(20)
    }
}

/// The icon the app wears in the Dock.
private struct AppIconSettings: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                ForEach(MacAppIcon.allCases) { icon in
                    choice(icon)
                }
            }
            .frame(maxWidth: .infinity)

            Text("The icon you choose is the one in the Dock. Keep Stache in the Dock and it stays there while the app is closed too. Finder and Spotlight always show Classic, the app's own icon.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }

    private func choice(_ icon: MacAppIcon) -> some View {
        let dockIcon = appModel.dockIcon
        let isChosen = dockIcon.icon == icon
        return Button {
            dockIcon.icon = icon
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: dockIcon.picture(of: icon))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 84, height: 84)
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(isChosen ? Color.accentColor.opacity(0.18) : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2)
                    )
                Text(icon.name)
                    .font(.callout)
                    .foregroundStyle(isChosen ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A tiny Stache window in the theme's colors: a storage bar and a selected row.
private struct ThemeSwatch: View {
    let theme: AppTheme
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 2) {
                        Capsule().fill(.secondary.opacity(0.55)).frame(width: 46)
                        Capsule().fill(theme.accent).frame(width: 22)
                        Capsule().fill(theme.purgeable).frame(width: 8)
                        Capsule().fill(.secondary.opacity(0.15))
                    }
                    .frame(height: 6)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(theme.accent.opacity(0.85))
                        .frame(width: 60, height: 7)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(.secondary.opacity(0.25))
                        .frame(width: 44, height: 7)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: .rect(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isSelected ? theme.accent : Color.primary.opacity(0.12),
                                      lineWidth: isSelected ? 2.5 : 0.5)
                }

                HStack(spacing: 4) {
                    Text(theme.name)
                    if isSelected {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(theme.accent)
                    }
                }
                .font(.callout)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct GeneralSettings: View {
    @AppStorage("removalMode") private var removalMode: RemovalMode = .trash
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Form {
            Picker("When cleaning:", selection: $removalMode) {
                ForEach(RemovalMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)

            Text(removalMode == .trash
                 ? "Files go to the Trash so you can put them back. The space is freed when you empty the Trash."
                 : "Files are deleted right away and can't be put back.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Simulators, runtimes, Homebrew packages and git worktrees are always removed by their own tools and don't go to the Trash.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Picker("App updates:", selection: Binding(get: { appModel.appUpdates.channel },
                                                      set: { appModel.appUpdates.channel = $0 })) {
                Text("Stable releases").tag(ReleaseChannel.stable)
                Text("Stable and beta releases").tag(ReleaseChannel.beta)
            }
            .pickerStyle(.radioGroup)
            .padding(.top, 8)

            Text("For apps that update with Sparkle. Stable offers what each app's own updater offers; beta also offers the betas apps publish for testing, marked Beta on the Apps page.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }
}

/// The folders the Projects page searches for node_modules and other build folders.
private struct ProjectFolderSettings: View {
    @Environment(AppModel.self) private var appModel
    @State private var folders: [URL] = ProjectFolders.current()
    @State private var isCustom = ProjectFolders.defaults.stringArray(forKey: ProjectFolders.key) != nil
    @State private var selection: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Projects searches these folders, and every folder inside them, for node_modules and other build folders.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(selection: $selection) {
                ForEach(folders, id: \.self) { folder in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.lastPathComponent)
                            Text(LocalFiles.abbreviate(folder.path, home: FileManager.default.homeDirectoryForCurrentUser))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: LocalFiles.isFolder(folder) ? "folder" : "questionmark.folder")
                    }
                    .tag(folder)
                }
            }
            .frame(height: 180)
            .overlay {
                if folders.isEmpty {
                    Text("No folders. Add the ones that hold your code.")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Button("Add Folder…", systemImage: "plus", action: addFolder)
                Button("Remove", systemImage: "minus") {
                    folders.removeAll { $0 == selection }
                    selection = nil
                    save()
                }
                .disabled(selection == nil)
                Spacer()
                Button("Use Detected Folders") {
                    ProjectFolders.save(nil)
                    folders = ProjectFolders.detected()
                    isCustom = false
                    rescan()
                }
                .disabled(!isCustom)
                .help("Go back to the common code folders Stache found in your home folder, like ~/projects and ~/Developer.")
            }
        }
        .padding(20)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders that hold your projects."
        guard panel.runModal() == .OK else { return }
        folders = ProjectFolders.unique(folders + panel.urls)
        save()
    }

    private func save() {
        ProjectFolders.save(folders)
        isCustom = true
        rescan()
    }

    private func rescan() {
        appModel.model(for: "projects")?.scan()
    }
}

/// Installs the `stache` command, so Stache's pages can be used from Terminal.
private struct CommandLineSettings: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        let model = appModel.commandLineTool
        VStack(alignment: .leading, spacing: 14) {
            Text("The stache command shows the Overview, lists what any page finds, and runs Maintenance, from Terminal.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                ForEach(Self.examples, id: \.command) { example in
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(example.command)
                            .font(.callout.monospaced())
                            .frame(width: 230, alignment: .leading)
                        Text(example.summary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .textSelection(.enabled)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))

            Divider()

            status(model)

            if let error = model.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .onAppear { model.refresh() }
    }

    @ViewBuilder
    private func status(_ model: CommandLineToolModel) -> some View {
        switch model.status {
        case .installed:
            HStack {
                Label("Installed at \(model.linkPath)", systemImage: "checkmark.circle.fill")
                    .symbolRenderingMode(.multicolor)
                Spacer()
                Button("Uninstall") { Task { await model.uninstall() } }
                    .disabled(model.isWorking)
            }
        case .notInstalled:
            HStack(alignment: .firstTextBaseline) {
                Text("Adds a link to \(model.linkPath), so it updates with the app. macOS may ask for your password.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Install") { Task { await model.install() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isWorking)
            }
        case .linkedToOtherCopy(let path):
            VStack(alignment: .leading, spacing: 8) {
                Label("Installed from another copy of Stache", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text(path)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("Uninstall") { Task { await model.uninstall() } }
                    Button("Use This Copy") { Task { await model.install() } }
                        .buttonStyle(.borderedProminent)
                }
                .disabled(model.isWorking)
            }
        case .temporaryLocation:
            Label("Stache is running from a disk image or a temporary folder. Drag it to the Applications folder and open it from there to install the command.",
                  systemImage: "exclamationmark.circle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        case .otherFile:
            Label("Another command called stache is already at \(model.linkPath). Stache leaves it alone.",
                  systemImage: "info.circle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .unavailable:
            Label("This copy of Stache doesn't include the command. Build it with make cli.", systemImage: "info.circle")
                .foregroundStyle(.secondary)
        }
    }

    private static let examples: [(command: String, summary: String)] = [
        ("stache overview", "Disk space and what's cleanable"),
        ("stache xcode", "List what a page finds"),
        ("stache maintenance run", "Clean caches and logs"),
        ("stache help", "Everything else"),
    ]
}
