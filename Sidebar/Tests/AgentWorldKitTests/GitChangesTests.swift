import Foundation
import Testing
@testable import AgentWorldKit

@Suite struct GitChangesTests {
    /// Where these tests keep their undo backups: never the real folder.
    private let undoHome = FileManager.default.temporaryDirectory.appendingPathComponent("aw-undo-\(UUID().uuidString)", isDirectory: true)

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

    @Test func aWorktreeCatchesUpWithTheProject() throws {
        let repo = try repository()
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aw-up-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: repo)
            try? FileManager.default.removeItem(at: home)
        }
        try "a\n".write(to: repo.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "x\n".write(to: repo.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)
        let worktree = try GitWorktrees.add(root: repo.path, prefix: "claude", base: home).get()
        let other = try GitWorktrees.add(root: repo.path, prefix: "kiro", base: home).get()
        #expect(GitWorktrees.summary(worktree, root: repo.path).behind == 0)

        // The project moves on while the agent works on another file, uncommitted.
        try "b\n".write(to: repo.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "more"], in: repo.path)
        try "mine\n".write(to: URL(fileURLWithPath: worktree.path).appendingPathComponent("mine.txt"), atomically: true, encoding: .utf8)
        #expect(GitWorktrees.summary(worktree, root: repo.path).behind == 1)

        #expect(GitWorktrees.update(worktree, root: repo.path) == nil)
        #expect(GitWorktrees.summary(worktree, root: repo.path).behind == 0)
        let wt = URL(fileURLWithPath: worktree.path)
        #expect(FileManager.default.fileExists(atPath: wt.appendingPathComponent("b.txt").path))
        #expect(try String(contentsOf: wt.appendingPathComponent("mine.txt"), encoding: .utf8) == "mine\n")
        #expect(GitChanges.read(worktree.path)?.changes.isEmpty == true)   // its own work was committed, nothing left hanging

        // A real clash: the other worktree changed x.txt too, and the project then did.
        try "theirs\n".write(to: URL(fileURLWithPath: other.path).appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        try "project\n".write(to: repo.appendingPathComponent("x.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["commit", "-q", "-am", "project edits x"], in: repo.path)
        #expect(GitWorktrees.update(other, root: repo.path) != nil)
        #expect(GitChanges.read(other.path)?.changes.isEmpty == true)   // the merge was backed out
        #expect(try String(contentsOf: URL(fileURLWithPath: other.path).appendingPathComponent("x.txt"), encoding: .utf8) == "theirs\n")
    }

    @Test func preparesAWorktreeWithIgnoredFiles() throws {
        let repo = try repository()
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aw-prep-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: repo)
            try? FileManager.default.removeItem(at: home)
        }
        try ".env\nnode_modules/\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "SECRET=1\n".write(to: repo.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("node_modules/dep"), withIntermediateDirectories: true)
        try "x".write(to: repo.appendingPathComponent("node_modules/dep/index.js"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)
        let worktree = try GitWorktrees.add(root: repo.path, prefix: "claude", base: home).get()

        let problems = GitWorktrees.prepare(worktree, root: repo.path, entries: [".env", "node_modules/", "missing.txt", "../outside", "/etc/passwd"])
        #expect(problems.count == 2)   // the two paths that leave the project
        let wt = URL(fileURLWithPath: worktree.path)
        #expect(try String(contentsOf: wt.appendingPathComponent(".env"), encoding: .utf8) == "SECRET=1\n")
        // A link, not a copy: the folder is the project's own.
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: wt.appendingPathComponent("node_modules").path)) == repo.appendingPathComponent("node_modules").path)
        #expect(FileManager.default.fileExists(atPath: wt.appendingPathComponent("node_modules/dep/index.js").path))
        // Ignored files don't count as changes of the worktree.
        #expect(GitChanges.read(worktree.path)?.changes.isEmpty == true)
        #expect(GitWorktrees.remove(worktree, root: repo.path) == nil)
    }

    @Test func undoPutsDiscardedWorkBackUnlessItChanged() throws {
        let repo = try repository()
        defer {
            try? FileManager.default.removeItem(at: repo)
            try? FileManager.default.removeItem(at: undoHome)
        }
        try "one\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try "bye\n".write(to: repo.appendingPathComponent("gone.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)
        try "changed\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: repo.appendingPathComponent("gone.txt"))
        try "brand new\n".write(to: repo.appendingPathComponent("fresh.txt"), atomically: true, encoding: .utf8)

        let all = try #require(GitChanges.read(repo.path)).changes
        #expect(GitChanges.discard(all, root: repo.path, toTrash: false, undoBase: undoHome) == nil)
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
        let backup = try #require(DiscardUndo.latest(root: repo.path, base: undoHome))
        #expect(backup.summary == "3 files")

        // Nothing touched since: all three come back, the deleted one deleted again.
        let result = DiscardUndo.undo(backup, base: undoHome)
        #expect(Set(result.restored) == ["kept.txt", "gone.txt", "fresh.txt"] && result.skipped.isEmpty)
        #expect(try String(contentsOf: repo.appendingPathComponent("kept.txt"), encoding: .utf8) == "changed\n")
        #expect(try String(contentsOf: repo.appendingPathComponent("fresh.txt"), encoding: .utf8) == "brand new\n")
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("gone.txt").path))
        #expect(DiscardUndo.latest(root: repo.path, base: undoHome) == nil)   // used up

        // Discard again, then edit one of the files before undoing: that one is left alone.
        let again = try #require(GitChanges.read(repo.path)).changes
        #expect(GitChanges.discard(again, root: repo.path, toTrash: false, undoBase: undoHome) == nil)
        try "typed after the discard\n".write(to: repo.appendingPathComponent("kept.txt"), atomically: true, encoding: .utf8)
        let second = DiscardUndo.undo(try #require(DiscardUndo.latest(root: repo.path, base: undoHome)), base: undoHome)
        #expect(second.skipped == ["kept.txt"])
        #expect(Set(second.restored) == ["gone.txt", "fresh.txt"])
        #expect(try String(contentsOf: repo.appendingPathComponent("kept.txt"), encoding: .utf8) == "typed after the discard\n")
    }

    @Test func discardsOneBlockOfAFile() throws {
        let repo = try repository()
        defer { try? FileManager.default.removeItem(at: repo) }
        let original = (1...40).map { "line \($0)" }.joined(separator: "\n") + "\n"
        try original.write(to: repo.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)
        GitChanges.run(["add", "."], in: repo.path)
        GitChanges.run(["commit", "-q", "-m", "start"], in: repo.path)
        // Two edits far apart: two blocks.
        let edited = original.replacingOccurrences(of: "line 3\n", with: "three\n").replacingOccurrences(of: "line 37\n", with: "thirty-seven\n")
        try edited.write(to: repo.appendingPathComponent("long.txt"), atomically: true, encoding: .utf8)

        let change = try #require(GitChanges.read(repo.path)).changes[0]
        let parts = GitChanges.splitDiff(GitChanges.diff(change, root: repo.path))
        #expect(parts.hunks.count == 2)
        #expect(parts.hunks[0].contains("+three"))

        // The first block goes back; the second stays.
        #expect(GitChanges.discardHunk(0, of: change, root: repo.path, undoBase: undoHome) == nil)
        let now = try String(contentsOf: repo.appendingPathComponent("long.txt"), encoding: .utf8)
        #expect(now.contains("line 3\n") && !now.contains("three"))
        #expect(now.contains("thirty-seven"))
        let left = GitChanges.splitDiff(GitChanges.diff(try #require(GitChanges.read(repo.path)).changes[0], root: repo.path))
        #expect(left.hunks.count == 1)

        // A block that no longer exists is refused, not guessed at.
        #expect(GitChanges.discardHunk(5, of: change, root: repo.path, undoBase: undoHome) != nil)
        #expect(GitChanges.discardHunk(0, of: try #require(GitChanges.read(repo.path)).changes[0], root: repo.path, undoBase: undoHome) == nil)
        #expect(GitChanges.read(repo.path)?.changes.isEmpty == true)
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
        #expect(GitChanges.discard(chosen, root: repo.path, toTrash: false, undoBase: undoHome) == nil)
        #expect(try String(contentsOf: repo.appendingPathComponent("kept.txt"), encoding: .utf8) == "one\n")
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("staged.txt").path))
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("fresh.txt").path))
        #expect(Set(try #require(GitChanges.read(repo.path)).changes.map(\.path)) == ["gone.txt", "fresh.txt"])

        #expect(GitChanges.discard(try #require(GitChanges.read(repo.path)).changes, root: repo.path, toTrash: false, undoBase: undoHome) == nil)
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
