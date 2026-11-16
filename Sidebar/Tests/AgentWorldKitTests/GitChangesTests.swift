import Foundation
import Testing
@testable import AgentWorldKit

@Suite struct GitChangesTests {
    private func repository() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aw-git-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        GitChanges.run(["init", "-q"], in: url.path)
        GitChanges.run(["config", "user.email", "t@example.com"], in: url.path)
        GitChanges.run(["config", "user.name", "Test"], in: url.path)
        return url
    }

    @Test func parsesPorcelainStatus() {
        let output = " M a.swift\0?? new file.txt\0R  b.swift\0old b.swift\0 D gone.md\0A  added.md\0UU both.txt\0"
        let parsed = GitChanges.parseStatus(output)
        #expect(parsed.map(\.0) == ["a.swift", "new file.txt", "b.swift", "gone.md", "added.md", "both.txt"])
        #expect(parsed.map(\.1) == [.modified, .untracked, .renamed, .deleted, .added, .conflicted])
    }

    @Test func readsChangesWithLineCountsAndDiffs() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "one\ntwo\nthree\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try "bye\n".write(to: repo.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)

        try "one\n2\nthree\nfour\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("gone.txt"))
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "a\nb\n".write(to: repo.appendingPathComponent("src/new.swift"), atomically: true, encoding: .utf8)

        let result = try #require(GitChanges.read(repo.appendingPathComponent("src").path))
        let byPath = Dictionary(uniqueKeysWithValues: result.changes.map { ($0.path, $0) })
        #expect(byPath["kept.txt"]?.kind == .modified)
        #expect(byPath["kept.txt"]?.added == 2)
        #expect(byPath["kept.txt"]?.removed == 1)
        #expect(byPath["gone.txt"]?.kind == .deleted)
        #expect(byPath["src/new.swift"]?.kind == .untracked)
        #expect(byPath["src/new.swift"]?.added == 2)
        #expect(byPath["src/new.swift"]?.folder == "src")

        let diff = GitChanges.diff(try #require(byPath["kept.txt"]), root: result.root)
        #expect(diff.contains("-two"))
        #expect(diff.contains("+four"))
        #expect(GitChanges.diff(try #require(byPath["src/new.swift"]), root: result.root).contains("+b"))
    }

    @Test func commitsEverything() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        #expect(GitChanges.commit(root: repo.path, message: "  ", push: false) != nil)
        #expect(GitChanges.commit(root: repo.path, message: "Add a", push: false) == nil)
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
        #expect(GitChanges.run(["log", "-1", "--format=%s"], in: repo.path)?.trimmingCharacters(in: .newlines) == "Add a")
        // Nothing left to commit: git says so.
        #expect(GitChanges.commit(root: repo.path, message: "Again", push: false) != nil)
    }

    @Test func notARepository() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aw-plain-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(GitChanges.read(folder.path) == nil)
    }

    @Test func discardPutsFilesBackAsInHead() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        try "one\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try "bye\n".write(to: repo.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)

        try "changed\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("gone.txt"))
        try "new\n".write(to: repo.appendingPathComponent("fresh.txt"), atomically: true, encoding: .utf8)
        try "staged\n".write(to: repo.appendingPathComponent("staged.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "staged.txt"], in: repo.path)

        let changes = try #require(GitChanges.read(repo.path)).changes
        // Only two of the four: the rest must be left alone.
        let chosen = changes.filter { ["kept.txt", "staged.txt"].contains($0.path) }
        #expect(GitChanges.discard(chosen, root: repo.path, toTrash: false) == nil)
        #expect(try String(contentsOf: repo.appendingPathComponent("kept.txt"), encoding: .utf8) == "one\n")
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("staged.txt").path))
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("fresh.txt").path))
        #expect(Set(try #require(GitChanges.read(repo.path)).changes.map(\.path)) == ["gone.txt", "fresh.txt"])

        #expect(GitChanges.discard(try #require(GitChanges.read(repo.path)).changes, root: repo.path, toTrash: false) == nil)
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("gone.txt").path))
    }

    @Test func worktreesIsolateAndComeBackAsChanges() throws {
        let repo = try repository()
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aw-wt-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: repo)
            try? FileManager.default.removeItem(at: home)
        }
        // No commit yet: nothing to branch from.
        #expect((try? GitWorktrees.add(root: repo.path, prefix: "claude", base: home).get()) == nil)
        try "one\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)

        let first = try GitWorktrees.add(root: repo.path, prefix: "Claude Code", base: home).get()
        let second = try GitWorktrees.add(root: repo.path, prefix: "Claude Code", base: home).get()
        #expect(first.name == "claude-code-1")
        #expect(second.branch == "agentworld/claude-code-2")
        #expect(GitWorktrees.list(root: repo.path).map(\.name) == ["claude-code-1", "claude-code-2"])
        #expect(GitWorktrees.summary(first, root: repo.path).isEmpty)

        // Work in the first: one committed edit, one new file left uncommitted.
        try "one\ntwo\n".write(to: URL(fileURLWithPath: first.path).appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["commit", "-q", "-am", "edit"], in: first.path)
        try "b\n".write(to: URL(fileURLWithPath: first.path).appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        // The project itself is untouched.
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
        let summary = GitWorktrees.summary(first, root: repo.path)
        #expect(summary.commits == 1)
        #expect(summary.files == 2)
        #expect(summary.uncommitted == 1)
        #expect(summary.added == 1)

        // Applied: the same work, uncommitted in the project.
        #expect(!summary.inProject)
        #expect(GitWorktrees.apply(first, root: repo.path) == nil)
        #expect(GitWorktrees.summary(first, root: repo.path).inProject)
        #expect(Set(try #require(GitChanges.read(repo.path)).changes.map(\.path)) == ["a.txt", "b.txt"])
        #expect(GitChanges.run(["rev-list", "--count", "HEAD"], in: repo.path)?.trimmingCharacters(in: .newlines) == "1")
        #expect(GitChanges.commit(root: repo.path, message: "From claude", push: false) == nil)

        // The second edits the same line differently: a conflict, and the project stays as it was.
        try "uno\n".write(to: URL(fileURLWithPath: second.path).appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        #expect(GitWorktrees.apply(second, root: repo.path) != nil)
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
        #expect(try String(contentsOf: repo.appendingPathComponent("a.txt"), encoding: .utf8) == "one\ntwo\n")

        #expect(GitWorktrees.remove(second, root: repo.path) == nil)
        #expect(!FileManager.default.fileExists(atPath: second.path))
        #expect(GitWorktrees.list(root: repo.path).map(\.name) == ["claude-code-1"])
        #expect(GitWorktrees.remove(first, root: repo.path) == nil)
        #expect(GitWorktrees.list(root: repo.path).isEmpty)
    }
}

@Suite struct ProjectFilesTests {
    @Test func walksWithoutBuildFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aw-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["src/a.swift", "src/b/c.ts", "node_modules/x/index.js", ".build/debug/y", "README.md"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        #expect(ProjectFiles.list(root.path) == ["README.md", "src/a.swift", "src/b/c.ts"])
    }
}
