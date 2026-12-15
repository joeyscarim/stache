import Foundation
import Testing
@testable import StacheKit

@Suite struct AIAgentsCleanerTests {
    private func scan(_ cleaner: AIAgentsCleaner) async -> [CleanableItem] {
        var items: [CleanableItem] = []
        for await event in cleaner.scan() {
            if case .item(let item) = event { items.append(item) }
        }
        return items
    }

    private let sessionA = "26d7d07d-4385-46a9-9b53-c3219ae8ee7f"
    private let sessionB = "e8331362-fe43-4e96-a0aa-c7cea2f876a2"

    private func writeSession(_ folder: TestFolder, project: String, id: String, cwd: String, title: String? = nil) throws {
        var lines: [String] = []
        if let title { lines.append(#"{"type":"custom-title","customTitle":"\#(title)","sessionId":"\#(id)"}"#) }
        lines.append(#"{"type":"user","cwd":"\#(cwd)","sessionId":"\#(id)","message":"hi"}"#)
        let file = folder.url.appending(path: ".claude/projects/\(project)/\(id).jsonl")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    @Test func conversationsNeverIncludeMemory() async throws {
        let folder = try TestFolder()
        let projectFolder = try folder.folder("Code/app")
        try writeSession(folder, project: "-Code-app", id: sessionA, cwd: projectFolder.path)
        try folder.file(".claude/projects/-Code-app/\(sessionA)/subagents/a.jsonl", bytes: 100)
        try folder.file(".claude/projects/-Code-app/memory/MEMORY.md", bytes: 100)
        try folder.file(".claude/projects/-Memory-only/memory/MEMORY.md", bytes: 100)

        let cleaner = AIAgentsCleaner(home: folder.url)
        let items = await scan(cleaner).filter { $0.categoryID == AIAgentsCleaner.Category.conversations }
        #expect(items.count == 1, "A project with only memory isn't listed")
        let item = try #require(items.first)
        #expect(item.title == "app")
        guard case .files(let urls) = item.action else { Issue.record("Expected files"); return }
        #expect(Set(urls.map(\.lastPathComponent)) == [sessionA + ".jsonl", sessionA])

        // Cleaning it keeps memory.
        let result = await Remover(allowedRoots: cleaner.allowedRoots, mode: .delete).clean([item])
        #expect(result.failures.isEmpty)
        #expect(LocalFiles.exists(folder.url.appending(path: ".claude/projects/-Code-app/memory/MEMORY.md")))
        #expect(!LocalFiles.exists(folder.url.appending(path: ".claude/projects/-Code-app/\(sessionA).jsonl")))
    }

    @Test func t3ThreadsUseTheSessionTitleAndFlagDeletedFolders() async throws {
        let folder = try TestFolder()
        try writeSession(folder, project: "-t3-thread", id: sessionA,
                         cwd: folder.url.appending(path: ".t3/scratch/2026-12-12-slug-abc").path, title: "Fix the login bug")
        try writeSession(folder, project: "-gone", id: sessionB, cwd: "/nonexistent/old-project")

        let items = await scan(AIAgentsCleaner(home: folder.url))
        let thread = try #require(items.first { $0.title == "Fix the login bug" })
        #expect(thread.badges.map(\.text).contains("T3 thread"))
        let gone = try #require(items.first { $0.title == "old-project" })
        #expect(gone.badges.map(\.text).contains("Folder deleted"))
    }

    @Test func worktreesAreRemovedWithGit() async throws {
        let folder = try TestFolder()
        let gitDir = try folder.folder("repo/.git/worktrees/t3-abc")
        try "ref: refs/heads/t3/fix-thing\n".write(to: gitDir.appending(path: "HEAD"), atomically: true, encoding: .utf8)
        let worktree = try folder.folder(".t3/worktrees/repo/t3-abc")
        try "gitdir: \(gitDir.path)\n".write(to: worktree.appending(path: ".git"), atomically: true, encoding: .utf8)
        try folder.file(".t3/worktrees/repo/t3-abc/README.md", bytes: 100)

        let item = try #require(await scan(AIAgentsCleaner(home: folder.url)).first { $0.categoryID == AIAgentsCleaner.Category.workspaces })
        #expect(item.title == "t3/fix-thing")
        #expect(item.action == .command(executable: "/usr/bin/git",
                                        arguments: ["-C", worktree.path, "worktree", "remove", worktree.path]))
    }

    @Test func electronCachesSkipSignInData() async throws {
        let folder = try TestFolder()
        try folder.file("Library/Application Support/Cursor/Cache/data", bytes: 100)
        try folder.file("Library/Application Support/Cursor/GPUCache/data", bytes: 100)
        try folder.file("Library/Application Support/Cursor/Cookies", bytes: 100)
        try folder.file("Library/Application Support/Cursor/Local Storage/x", bytes: 100)

        let item = try #require(await scan(AIAgentsCleaner(home: folder.url)).first { $0.title == "Cursor app caches" })
        guard case .files(let urls) = item.action else { Issue.record("Expected files"); return }
        #expect(Set(urls.map(\.lastPathComponent)) == ["Cache", "GPUCache"])
    }

    @Test func onlyOldT3RuntimesAreListed() async throws {
        let folder = try TestFolder()
        for version in ["0.1.9", "0.1.15", "0.1.10"] {
            try folder.file(".t3/runtime/versions/\(version)/bin", bytes: 100)
        }
        let titles = await scan(AIAgentsCleaner(home: folder.url)).map(\.title).sorted()
        #expect(titles == ["T3 Code runtime 0.1.10", "T3 Code runtime 0.1.9"])
    }

    @Test func everyFileItemIsInsideAnAllowedRoot() async throws {
        let folder = try TestFolder()
        try writeSession(folder, project: "-p", id: sessionA, cwd: "/x")
        try folder.file(".claude/shell-snapshots/s", bytes: 100)
        try folder.file(".t3/userdata/logs/l", bytes: 100)
        try folder.file(".t3/scratch/2026-x/f", bytes: 100)
        try folder.file("Library/Application Support/Claude/Cache/c", bytes: 100)
        try folder.file("Library/Application Support/Claude/vm_bundles/v", bytes: 100)
        try folder.file(".lmstudio/models/pub/model/w", bytes: 100)
        try folder.file(".cache/huggingface/hub/models--org--name/w", bytes: 100)
        try folder.file(".ollama/models/blobs/b", bytes: 100)

        let cleaner = AIAgentsCleaner(home: folder.url)
        let guardrail = PathGuard(allowedRoots: cleaner.allowedRoots)
        let items = await scan(cleaner)
        #expect(items.count == 9)
        for item in items {
            guard case .files(let urls) = item.action else { continue }
            for url in urls { #expect(guardrail.isAllowed(url), "\(url.path)") }
        }
    }
}
