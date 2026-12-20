import AppKit
import SwiftUI

/// Something Stache doesn't clean yet.
struct RoadmapIdea: Identifiable {
    enum Status: CaseIterable {
        case next, planned, idea, limited

        var label: String {
            switch self {
            case .next: "Next up"
            case .planned: "Planned"
            case .idea: "Idea"
            case .limited: "Limited by macOS"
            }
        }

        var help: String {
            switch self {
            case .next: "Being built next."
            case .planned: "Worked out, waiting its turn."
            case .idea: "Worth doing, not designed yet."
            case .limited: "macOS protects these files, so Stache can show them and point you to the right setting, but not remove them itself."
            }
        }
    }

    var id: String { title }
    var title: String
    var summary: String
    var symbol: String
    var status: Status
    /// A short caveat, like "Needs Full Disk Access".
    var note: String?
    /// A button that opens the setting that does the job, for things only macOS can do.
    var link: (title: String, url: URL)?
}

struct RoadmapSection: Identifiable {
    var id: String { title }
    var title: String
    var symbol: String
    var ideas: [RoadmapIdea]
}

enum Roadmap {
    static let sections: [RoadmapSection] = [
        RoadmapSection(title: "AI on your Mac", symbol: "sparkles", ideas: [
            RoadmapIdea(
                title: "Siri voices and language downloads",
                summary: "Each Siri voice, dictation and translation language macOS downloaded, with where to remove it. The Apple Intelligence page shows their total today.",
                symbol: "waveform", status: .limited,
                note: "Stored with macOS's system assets"),
            RoadmapIdea(
                title: "Apple Intelligence caches",
                summary: "Caches from Apple Intelligence, Visual Intelligence and Siri services. Already listed under Maintenance › System Caches; this would group them in one place.",
                symbol: "brain", status: .idea),
            RoadmapIdea(
                title: "More local AI apps",
                summary: "Models downloaded by Jan, GPT4All, Msty, Draw Things, DiffusionBee and ComfyUI, alongside the Ollama, LM Studio and Hugging Face models on the AI Agents page.",
                symbol: "cpu", status: .planned),
        ]),
        RoadmapSection(title: "Mac", symbol: "macwindow", ideas: [
            RoadmapIdea(
                title: "Update downloads left behind",
                summary: "Updates Sparkle apps downloaded but never installed, kept in each app's Caches folder. Maintenance › App Caches lists them inside each app's caches today; this would call them out.",
                symbol: "arrow.down.app", status: .idea),
            RoadmapIdea(
                title: "iPhone and iPad backups",
                summary: "Old device backups in MobileSync, often tens of gigabytes each, with the device name and date.",
                symbol: "iphone", status: .planned, note: "Needs Full Disk Access"),
            RoadmapIdea(
                title: "Installers in Downloads",
                summary: "Disk images, packages and zips for apps you've already installed, plus macOS installers and iPhone firmware files.",
                symbol: "arrow.down.circle", status: .planned),
            RoadmapIdea(
                title: "Large and forgotten files",
                summary: "The biggest files in your home folder that you haven't opened in a year, like old videos and exports.",
                symbol: "doc.badge.clock", status: .idea),
            RoadmapIdea(
                title: "Duplicate files",
                summary: "Identical files in Downloads, Documents and Desktop, keeping the newest copy.",
                symbol: "doc.on.doc", status: .idea),
            RoadmapIdea(
                title: "Messages and Mail attachments",
                summary: "Photos, videos and files saved from conversations and email, largest first.",
                symbol: "paperclip", status: .idea, note: "Needs Full Disk Access"),
            RoadmapIdea(
                title: "Login items and background apps",
                summary: "What starts when you log in, including helpers left behind by deleted apps, with a switch to turn each off.",
                symbol: "power", status: .idea),
            RoadmapIdea(
                title: "Aerial wallpaper videos",
                summary: "The moving wallpaper and screen saver videos macOS downloads. It fetches one again when you pick it.",
                symbol: "mountain.2", status: .planned),
            RoadmapIdea(
                title: "Optional Apple apps",
                summary: "GarageBand and its sound library, iMovie, Keynote, Numbers and Pages: free to download again from the App Store.",
                symbol: "music.note", status: .idea),
            RoadmapIdea(
                title: "Screenshots and recordings",
                summary: "Old screenshots and screen recordings piling up on the Desktop.",
                symbol: "camera.viewfinder", status: .idea),
        ]),
        RoadmapSection(title: "Apps", symbol: "square.grid.2x2", ideas: [
            RoadmapIdea(
                title: "One page for apps",
                summary: "All Apps now updates every app. Next, move the Uninstaller's app list here too, leaving the Uninstaller to find what deleted apps left behind.",
                symbol: "square.grid.2x2", status: .next),
        ]),
        RoadmapSection(title: "Developer", symbol: "hammer", ideas: [
            RoadmapIdea(
                title: "Old Xcode versions",
                summary: "Extra copies of Xcode, like Xcode-16.4.app from Xcodes, each over 10 GB.",
                symbol: "hammer", status: .planned),
            RoadmapIdea(
                title: "Old language versions",
                summary: "Node, Python, Ruby, Java and Rust versions installed by nvm, fnm, Volta, pyenv, rbenv, mise, SDKMAN and rustup that no project uses anymore.",
                symbol: "square.stack.3d.up", status: .planned),
            RoadmapIdea(
                title: "Editor storage",
                summary: "VS Code, Cursor, Windsurf and Zed: data for workspaces whose folders are gone, and old extension versions.",
                symbol: "chevron.left.forwardslash.chevron.right", status: .planned),
            RoadmapIdea(
                title: "JetBrains IDEs",
                summary: "Caches, logs and settings from older IntelliJ, WebStorm, PyCharm and other versions, the way the Android Studio page handles them.",
                symbol: "curlybraces", status: .planned),
            RoadmapIdea(
                title: "Conda packages",
                summary: "Downloaded packages and tarballs in Conda and Mamba, cleaned with conda clean.",
                symbol: "shippingbox", status: .planned),
            RoadmapIdea(
                title: "Docker's disk image",
                summary: "Docker Desktop's disk image doesn't shrink after a prune. Show its real size and run Docker's own reclaim.",
                symbol: "cube", status: .idea),
            RoadmapIdea(
                title: "Game engines",
                summary: "Unity, Unreal and Godot caches and build folders.",
                symbol: "gamecontroller", status: .idea),
            RoadmapIdea(
                title: "Git repositories",
                summary: "Repositories whose history could shrink with git gc, and large files that crept into history.",
                symbol: "arrow.triangle.branch", status: .idea),
        ]),
        RoadmapSection(title: "Stache", symbol: "wand.and.sparkles", ideas: [
            RoadmapIdea(
                title: "Never-touch list",
                summary: "Folders and items you never want listed, set from a right-click.",
                symbol: "hand.raised", status: .planned),
            RoadmapIdea(
                title: "Scheduled scans and low-space alerts",
                summary: "A weekly scan, and a notification when the disk gets nearly full, with what to clean.",
                symbol: "bell.badge", status: .idea),
            RoadmapIdea(
                title: "Menu bar meter",
                summary: "Free space and cleanable space at a glance, from the menu bar.",
                symbol: "menubar.rectangle", status: .idea),
            RoadmapIdea(
                title: "Clean history",
                summary: "A log of what was removed and when, with a way to put back anything still in the Trash.",
                symbol: "list.bullet.clipboard", status: .idea),
            RoadmapIdea(
                title: "Cleaning from the command line",
                summary: "stache clean <page>, for scripts and CI machines. The command line only scans today.",
                symbol: "terminal", status: .idea),
        ]),
    ]
}

/// What Stache doesn't clean yet, and what's next.
struct RoadmapView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("What Stache doesn't clean yet, and ideas for what's next.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        ForEach(RoadmapIdea.Status.allCases, id: \.self) { status in
                            StatusPill(status: status)
                        }
                    }
                }

                ForEach(Roadmap.sections) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Label(section.title, systemImage: section.symbol)
                            .font(.title2.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14, alignment: .top),
                                            GridItem(.flexible(), spacing: 14, alignment: .top)],
                                  alignment: .leading, spacing: 14) {
                            ForEach(section.ideas) { idea in
                                IdeaCard(idea: idea)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Roadmap")
        .navigationSubtitle("\(Roadmap.sections.reduce(0) { $0 + $1.ideas.count }) ideas")
    }
}

private struct IdeaCard: View {
    let idea: RoadmapIdea

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: idea.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 24)
                Text(idea.title)
                    .font(.headline)
                Spacer(minLength: 8)
                StatusPill(status: idea.status)
            }
            Text(idea.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 34)
            if let note = idea.note {
                Label(note, systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 34)
            }
            if let link = idea.link {
                Button(link.title) { NSWorkspace.shared.open(link.url) }
                    .controlSize(.small)
                    .padding(.leading, 34)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.fill.quinary, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.5)))
    }
}

private struct StatusPill: View {
    let status: RoadmapIdea.Status
    @Environment(\.appTheme) private var theme

    var body: some View {
        Text(status.label)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: .capsule)
            .help(status.help)
    }

    private var color: Color {
        switch status {
        case .next: theme.accent
        case .planned: .green
        case .idea: .secondary
        case .limited: .orange
        }
    }
}
