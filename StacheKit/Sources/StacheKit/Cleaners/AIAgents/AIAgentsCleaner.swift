import Foundation

/// Conversations, caches, logs, workspaces and local models left by AI coding tools:
/// Claude Code, the Claude app, T3 Code, Codex, Gemini CLI, Cursor, OpenCode, Ollama,
/// LM Studio and Hugging Face.
public struct AIAgentsCleaner: Cleaner {
    public let id = "ai-agents"
    public let title = "AI Agents"
    public let symbol = "brain"

    public let relatedApps = [
        RelatedApp(bundleID: "com.anthropic.claudefordesktop", name: "Claude"),
        RelatedApp(bundleID: "com.todesktop.230313mzl4w4u92", name: "Cursor"),
        RelatedApp(bundleID: "com.openai.chat", name: "ChatGPT"),
    ]

    public enum Category {
        public static let conversations = "conversations"
        public static let workspaces = "workspaces"
        public static let caches = "caches"
        public static let models = "models"
    }

    public let categories = [
        CleanCategory(id: Category.conversations, title: "Conversations",
                      summary: "Saved agent sessions for each folder. Once removed, they can't be resumed or searched.",
                      symbol: "bubble.left.and.text.bubble.right"),
        CleanCategory(id: Category.workspaces, title: "Agent Workspaces",
                      summary: "Git worktrees and scratch folders agents created. Worktrees with uncommitted changes are left alone.",
                      symbol: "arrow.triangle.branch"),
        CleanCategory(id: Category.caches, title: "Caches and Logs",
                      summary: "App caches, logs and old app versions. Apps rebuild what they need.",
                      symbol: "tray.full"),
        CleanCategory(id: Category.models, title: "Local Models",
                      summary: "Downloaded model weights. They can be downloaded again, but they're large.",
                      symbol: "cube"),
    ]

    let home: URL

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    private func path(_ relative: String) -> URL { home.appending(path: relative) }
    private var appSupport: URL { path("Library/Application Support") }

    /// Electron apps whose browser caches can be cleared: (folder in Application Support, display name).
    static let electronApps = [
        ("Claude", "Claude"),
        ("Cursor", "Cursor"),
        ("t3code-v2", "T3 Code"),
        ("ChatGPT", "ChatGPT"),
        ("Windsurf", "Windsurf"),
    ]

    /// Chromium cache folders inside an Electron app's data folder. Cookies, local
    /// storage and IndexedDB are never touched, so nobody gets signed out.
    static let electronCacheFolders = [
        "Cache", "Code Cache", "GPUCache", "GPUPersistentCache", "DawnCache",
        "DawnGraphiteCache", "DawnWebGPUCache", "GraphiteDawnCache", "CachedData", "CachedExtensionVSIXs",
    ]

    public var allowedRoots: [URL] {
        [
            path(".claude/projects"), path(".claude"), path(".codex"), path(".gemini"), path(".t3"),
            path(".local/share/opencode"), path(".ollama"), path(".lmstudio/models"), path(".cache/huggingface/hub"),
            path("Library/Caches"), path("Library/Logs"),
        ] + Self.electronApps.map { appSupport.appending(path: $0.0) }
    }

    public func scan() -> AsyncStream<ScanEvent> {
        ScanStream.run([
            ScanSource("Claude Code conversations") { findClaudeConversations() },
            ScanSource("Codex conversations") { findCodexConversations() },
            ScanSource("T3 Code workspaces") { findT3Workspaces() },
            ScanSource("caches and logs") { findCaches() },
            ScanSource("local models") { findModels() },
        ])
    }

    // MARK: Conversations

    /// One item per folder in `~/.claude/projects`, named after the folder the sessions ran in.
    ///
    /// Only session transcripts (`<uuid>.jsonl`) and their per-session folders (`<uuid>/`)
    /// are removed. Anything else there, notably Claude Code's `memory/` folder, is kept.
    func findClaudeConversations() -> [Candidate] {
        LocalFiles.folders(in: path(".claude/projects")).compactMap { folder in
            let entries = LocalFiles.contents(of: folder)
            let sessions = entries.filter { $0.pathExtension == "jsonl" && Self.isSessionID($0.deletingPathExtension().lastPathComponent) }
            guard !sessions.isEmpty else { return nil }
            let sessionIDs = Set(sessions.map { $0.deletingPathExtension().lastPathComponent })
            let sessionFolders = entries.filter { sessionIDs.contains($0.lastPathComponent) && LocalFiles.isFolder($0) }

            let dated = sessions.map { (url: $0, date: LocalFiles.modificationDate($0) ?? .distantPast) }
            let newest = dated.max { $0.date < $1.date }?.url
            let info = newest.map(Self.sessionInfo) ?? SessionInfo()
            let lastUsed = dated.map(\.date).max()
            let workingFolder = info.workingDirectory
            let isThread = workingFolder?.contains("/.t3/") == true

            var badges: [Badge] = []
            if let workingFolder, !LocalFiles.exists(URL(fileURLWithPath: workingFolder)) {
                badges.append(Badge("Folder deleted", tone: .good, help: "The folder these sessions ran in no longer exists."))
            }
            if isThread {
                badges.append(Badge("T3 thread"))
            }
            if let lastUsed, lastUsed > Date.now.addingTimeInterval(-10 * 60) {
                badges.append(Badge("In use", tone: .warning, help: "A session here was active in the last 10 minutes."))
            }

            // A T3 thread's folder name is a slug; the session's own title reads better.
            let folderName = workingFolder.map { URL(fileURLWithPath: $0).lastPathComponent }
            let title = (isThread ? info.title : nil) ?? folderName ?? folder.lastPathComponent
            let count = sessions.count == 1 ? "1 session" : "\(sessions.count) sessions"
            let place = workingFolder.map { LocalFiles.abbreviate($0, home: home) }
            return Candidate(CleanableItem(
                id: folder.path, categoryID: Category.conversations,
                title: title, subtitle: ["Claude Code", count, place].compactMap { $0 }.joined(separator: " · "),
                symbol: "terminal", lastUsed: lastUsed, safety: .permanent, badges: badges,
                action: .files(sessions + sessionFolders)))
        }
    }

    struct SessionInfo {
        var workingDirectory: String?
        var title: String?
    }

    /// Reads the `"cwd"` and `"customTitle"` recorded near the start of a Claude Code session.
    /// The first lines can hold large file snapshots, so this looks at up to 1 MB.
    static func sessionInfo(_ url: URL) -> SessionInfo {
        guard let data = LocalFiles.head(of: url, limit: 1024 * 1024) else { return SessionInfo() }
        let text = String(decoding: data, as: UTF8.self)
        func value(_ key: String) -> String? {
            // Matches "key": "value", allowing escaped characters inside the value.
            let pattern = "\"\(key)\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
            guard let regex = try? Regex<(Substring, Substring)>(pattern),
                  let match = text.firstMatch(of: regex) else { return nil }
            return String(match.1).replacingOccurrences(of: "\\/", with: "/")
        }
        return SessionInfo(workingDirectory: value("cwd"), title: value("customTitle"))
    }

    static func isSessionID(_ name: String) -> Bool {
        UUID(uuidString: name) != nil
    }

    /// Codex keeps sessions in `~/.codex/sessions/YYYY/MM/DD`; one item per month.
    func findCodexConversations() -> [Candidate] {
        LocalFiles.folders(in: path(".codex/sessions")).flatMap { year in
            LocalFiles.folders(in: year).map { month in
                let date = DateComponents(calendar: .current, year: Int(year.lastPathComponent), month: Int(month.lastPathComponent)).date
                let title = date.map { $0.formatted(.dateTime.month(.wide).year()) } ?? "\(year.lastPathComponent)-\(month.lastPathComponent)"
                return Candidate(CleanableItem(
                    id: month.path, categoryID: Category.conversations,
                    title: title, subtitle: "Codex", symbol: "terminal",
                    lastUsed: LocalFiles.newestModification(in: month), safety: .permanent, action: .files([month])))
            }
        }
    }

    // MARK: Workspaces

    func findT3Workspaces() -> [Candidate] {
        let worktrees = LocalFiles.folders(in: path(".t3/worktrees")).flatMap { repo in
            LocalFiles.folders(in: repo).map { worktree in worktreeCandidate(worktree, repo: repo.lastPathComponent) }
        }
        let scratch = LocalFiles.folders(in: path(".t3/scratch")).map { folder in
            Candidate(CleanableItem(
                id: folder.path, categoryID: Category.workspaces,
                title: folder.lastPathComponent, subtitle: "T3 Code scratch folder", symbol: "folder",
                lastUsed: LocalFiles.newestModification(in: folder), safety: .permanent, action: .files([folder])))
        }
        return worktrees + scratch
    }

    private func worktreeCandidate(_ worktree: URL, repo: String) -> Candidate {
        let gitDir = Self.worktreeGitDir(worktree)
        let branch = gitDir.flatMap(Self.branch)
        let action: CleanAction
        var badges: [Badge] = []
        if gitDir != nil {
            // `git worktree remove` (without --force) refuses if there are uncommitted
            // changes, and also updates the main repository's worktree list.
            action = .command(executable: "/usr/bin/git",
                              arguments: ["-C", worktree.path, "worktree", "remove", worktree.path])
        } else {
            action = .files([worktree])
            badges.append(Badge("Not a worktree", help: "No git link found, so the folder is removed directly."))
        }
        return Candidate(CleanableItem(
            id: worktree.path, categoryID: Category.workspaces,
            title: branch ?? worktree.lastPathComponent,
            subtitle: "T3 Code worktree · \(repo)", symbol: "arrow.triangle.branch",
            lastUsed: LocalFiles.newestModification(in: worktree), safety: .permanent, badges: badges,
            action: action), measure: [worktree])
    }

    /// A worktree's `.git` file reads "gitdir: /repo/.git/worktrees/<name>".
    static func worktreeGitDir(_ worktree: URL) -> URL? {
        guard let text = try? String(contentsOf: worktree.appending(path: ".git"), encoding: .utf8),
              text.hasPrefix("gitdir:") else { return nil }
        let path = text.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(fileURLWithPath: path)
    }

    static func branch(gitDir: URL) -> String? {
        guard let head = try? String(contentsOf: gitDir.appending(path: "HEAD"), encoding: .utf8) else { return nil }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("ref: refs/heads/") else { return nil }
        return String(trimmed.dropFirst("ref: refs/heads/".count))
    }

    // MARK: Caches and logs

    public var claimedPaths: [URL] { Self.cachePlaces.map { path($0.relative) } }

    typealias CachePlace = (title: String, subtitle: String, relative: String, symbol: String, safety: Safety)
    static let cachePlaces: [CachePlace] = [
        ("Claude Code shell snapshots", "Saved shell environments, recreated per session", ".claude/shell-snapshots", "terminal", .rebuilds),
        ("Claude Code debug logs", "Logs written with --debug", ".claude/debug", "doc.text", .permanent),
        ("Claude Code todo lists", "Task lists from past sessions", ".claude/todos", "checklist", .permanent),
        ("Claude Code edit checkpoints", "File backups used to rewind edits in past sessions", ".claude/file-history", "clock.arrow.circlepath", .permanent),
        ("Claude Code cache", "Changelog and model list, downloaded again", ".claude/cache", "arrow.down.circle", .rebuilds),
        ("Claude Code logs", "MCP server and CLI logs", "Library/Caches/claude-cli-nodejs", "doc.text", .rebuilds),
        ("Claude logs", "Logs from the Claude app", "Library/Logs/Claude", "doc.text", .permanent),
        ("Claude virtual machine", "The Linux VM the Claude app downloads for agent tasks", "Library/Application Support/Claude/vm_bundles", "shippingbox", .redownloads),
        ("T3 Code logs", "Server, desktop and provider logs", ".t3/userdata/logs", "doc.text", .permanent),
        ("T3 Code caches", "Provider and pull request caches", ".t3/caches", "arrow.down.circle", .rebuilds),
        ("Codex logs", "Logs from the Codex CLI", ".codex/log", "doc.text", .permanent),
        ("Gemini CLI temporary files", "Per-project checkpoints and logs", ".gemini/tmp", "doc.text", .permanent),
        ("OpenCode logs", "Logs from OpenCode", ".local/share/opencode/log", "doc.text", .permanent),
        ("Cursor compile cache", "Compiled code cache", "Library/Caches/cursor-compile-cache", "hammer", .rebuilds),
    ]

    func findCaches() -> [Candidate] {
        var candidates = Self.cachePlaces.compactMap { place -> Candidate? in
            let url = path(place.relative)
            guard LocalFiles.exists(url) else { return nil }
            return Candidate(CleanableItem(
                id: url.path, categoryID: Category.caches, title: place.title, subtitle: place.subtitle,
                symbol: place.symbol, lastUsed: LocalFiles.newestModification(in: url),
                safety: place.safety, action: .files([url])))
        }

        for (folder, name) in Self.electronApps {
            let caches = Self.electronCacheFolders
                .map { appSupport.appending(path: folder).appending(path: $0) }
                .filter(LocalFiles.exists)
            guard !caches.isEmpty else { continue }
            candidates.append(Candidate(CleanableItem(
                id: appSupport.appending(path: folder).path + "#caches", categoryID: Category.caches,
                title: "\(name) app caches", subtitle: "Web and GPU caches. Sign-ins and settings are kept",
                symbol: "macwindow", lastUsed: caches.compactMap(LocalFiles.modificationDate).max(),
                safety: .rebuilds, action: .files(caches))))
        }

        candidates += oldT3Runtimes()
        return candidates
    }

    /// T3 Code keeps each runtime version it downloads; everything but the newest can go.
    func oldT3Runtimes() -> [Candidate] {
        let versions = LocalFiles.folders(in: path(".t3/runtime/versions"))
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedAscending }
        return versions.dropLast().map { version in
            Candidate(CleanableItem(
                id: version.path, categoryID: Category.caches,
                title: "T3 Code runtime \(version.lastPathComponent)", subtitle: "An older version, replaced by a newer one",
                symbol: "clock.arrow.circlepath", lastUsed: LocalFiles.modificationDate(version),
                safety: .redownloads, badges: [Badge("Old version", tone: .good)], action: .files([version])))
        }
    }

    // MARK: Local models

    func findModels() -> [Candidate] {
        var candidates: [Candidate] = []

        let ollama = path(".ollama/models")
        if LocalFiles.exists(ollama) {
            candidates.append(Candidate(CleanableItem(
                id: ollama.path, categoryID: Category.models,
                title: "Ollama models", subtitle: "All models pulled with Ollama. Remove single ones with `ollama rm`",
                symbol: "cube", lastUsed: LocalFiles.newestModification(in: ollama),
                safety: .redownloads, action: .files([ollama]))))
        }

        // LM Studio: ~/.lmstudio/models/<publisher>/<model>
        for publisher in LocalFiles.folders(in: path(".lmstudio/models")) {
            for model in LocalFiles.folders(in: publisher) {
                candidates.append(Candidate(CleanableItem(
                    id: model.path, categoryID: Category.models,
                    title: model.lastPathComponent, subtitle: "LM Studio · \(publisher.lastPathComponent)",
                    symbol: "cube", lastUsed: LocalFiles.newestModification(in: model),
                    safety: .redownloads, action: .files([model]))))
            }
        }

        // Hugging Face: ~/.cache/huggingface/hub/models--org--name
        for repo in LocalFiles.folders(in: path(".cache/huggingface/hub")) {
            let parts = repo.lastPathComponent.components(separatedBy: "--")
            guard parts.count >= 3 else { continue }
            let kind = parts[0] == "datasets" ? "dataset" : "model"
            candidates.append(Candidate(CleanableItem(
                id: repo.path, categoryID: Category.models,
                title: parts.dropFirst().joined(separator: "/"), subtitle: "Hugging Face \(kind)",
                symbol: "cube", lastUsed: LocalFiles.newestModification(in: repo),
                safety: .redownloads, action: .files([repo]))))
        }
        return candidates
    }
}
