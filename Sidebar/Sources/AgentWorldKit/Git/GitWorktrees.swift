import Foundation

/// A working copy of a repository on its own branch, so an agent can change
/// files without stepping on whoever else works in the project.
public struct GitWorktree: Sendable, Equatable, Identifiable {
    public let path: String
    /// The full branch name, "agentworld/claude-1".
    public let branch: String

    public var id: String { path }
    /// The short name shown to people: "claude-1".
    public var name: String {
        branch.hasPrefix(GitWorktrees.branchPrefix) ? String(branch.dropFirst(GitWorktrees.branchPrefix.count)) : branch
    }

    public init(path: String, branch: String) {
        self.path = path
        self.branch = branch
    }
}

/// How far a worktree is from where the project stands.
public struct WorktreeSummary: Sendable, Equatable {
    /// Commits on its branch that the project's branch doesn't have.
    public var commits = 0
    /// Files that differ from the project, committed there or not.
    public var files = 0
    public var added = 0
    public var removed = 0
    /// Files changed there and not committed yet.
    public var uncommitted = 0
    /// All of its work is already in the project's files (brought in, committed or not).
    public var inProject = false
    /// Commits the project has gained that the worktree doesn't have yet.
    public var behind = 0

    public var isEmpty: Bool { commits == 0 && files == 0 && uncommitted == 0 }

    public init(commits: Int = 0, files: Int = 0, added: Int = 0, removed: Int = 0, uncommitted: Int = 0) {
        self.commits = commits
        self.files = files
        self.added = added
        self.removed = removed
        self.uncommitted = uncommitted
    }
}

/// Worktrees the app makes for agents: one folder and one `agentworld/…`
/// branch each, made with `git worktree`, so any git tool understands them.
public enum GitWorktrees {
    public static let branchPrefix = "agentworld/"

    /// Where a repository's worktrees live: outside it, so they never show up
    /// as untracked files, under `~/AgentWorld/Worktrees/<repo>-<id>/`.
    public static func home(for root: String, base: URL? = nil) -> URL {
        let base = base ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("AgentWorld/Worktrees", isDirectory: true)
        // Two repositories with the same folder name must not share a home.
        var hash: UInt32 = 2_166_136_261
        for byte in root.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        let name = (root as NSString).lastPathComponent
        return base.appendingPathComponent("\(name)-\(String(hash, radix: 16))", isDirectory: true)
    }

    /// The app's worktrees of the repository at `root`, in git's order.
    public static func list(root: String) -> [GitWorktree] {
        guard let output = GitChanges.run(["worktree", "list", "--porcelain"], in: root) else { return [] }
        return parseList(output)
    }

    /// `git worktree list --porcelain`: blocks of "worktree <path>" / "branch refs/heads/<name>".
    static func parseList(_ output: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var path: String?
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("worktree ") {
                path = String(line.dropFirst("worktree ".count))
            } else if line.hasPrefix("branch refs/heads/"), let current = path {
                let branch = String(line.dropFirst("branch refs/heads/".count))
                if branch.hasPrefix(branchPrefix) { result.append(GitWorktree(path: current, branch: branch)) }
            } else if line.isEmpty {
                path = nil
            }
        }
        return result
    }

    /// A new worktree from where the project stands now, named `<prefix>-<n>`
    /// with the first number that is free.
    public static func add(root: String, prefix: String, base: URL? = nil) -> Result<GitWorktree, GitFailure> {
        guard let top = GitChanges.run(["rev-parse", "--show-toplevel"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines), !top.isEmpty else {
            return .failure(GitFailure("This folder isn't a git repository."))
        }
        guard GitChanges.run(["rev-parse", "--verify", "-q", "HEAD"], in: top) != nil else {
            return .failure(GitFailure("Make a first commit before isolating an agent: a worktree starts from one."))
        }
        let home = home(for: top, base: base)
        let clean = prefix.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let stem = String(clean).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        var number = 1
        while true {
            let name = "\(stem.isEmpty ? "agent" : stem)-\(number)"
            let folder = home.appendingPathComponent(name, isDirectory: true)
            let taken = FileManager.default.fileExists(atPath: folder.path)
                || GitChanges.run(["rev-parse", "--verify", "-q", "refs/heads/" + branchPrefix + name], in: top) != nil
            if !taken {
                try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                if let failure = GitChanges.runReporting(["worktree", "add", "-q", "-b", branchPrefix + name, folder.path, "HEAD"], in: top) {
                    return .failure(GitFailure(failure))
                }
                return .success(GitWorktree(path: folder.path, branch: branchPrefix + name))
            }
            number += 1
        }
    }

    /// Brings what git doesn't carry into a new worktree: each entry of `entries` is a path
    /// in the project, copied over, or linked when it ends with "/" (`node_modules/`, so a big
    /// folder isn't duplicated). Missing files are skipped. Returns what couldn't be done.
    @discardableResult
    public static func prepare(_ worktree: GitWorktree, root: String, entries: [String]) -> [String] {
        var problems: [String] = []
        let fm = FileManager.default
        for raw in entries {
            let entry = raw.trimmingCharacters(in: .whitespaces)
            let link = entry.hasSuffix("/")
            let path = entry.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            // Inside the project only: never an absolute path or a way out of it.
            guard !path.isEmpty, !entry.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                if !entry.isEmpty { problems.append("\(entry): only paths inside the project") }
                continue
            }
            let source = URL(fileURLWithPath: root).appendingPathComponent(path)
            let target = URL(fileURLWithPath: worktree.path).appendingPathComponent(path)
            guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: target.path) else { continue }
            do {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if link {
                    try fm.createSymbolicLink(at: target, withDestinationURL: source)
                    // "node_modules/" in a .gitignore ignores folders, not a link to one: say so
                    // in git's own exclude file, shared by every worktree, but only for paths the
                    // project already ignores, so nothing becomes ignored that wasn't.
                    if GitChanges.run(["check-ignore", "-q", "--", path], in: root) != nil { exclude("/" + path, root: root) }
                } else {
                    try fm.copyItem(at: source, to: target)
                }
            } catch {
                problems.append("\(path): \(error.localizedDescription)")
            }
        }
        return problems
    }

    /// Adds a line to `info/exclude` of the repository's common git directory, once.
    private static func exclude(_ line: String, root: String) {
        guard let common = GitChanges.run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: root)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !common.isEmpty else { return }
        let file = URL(fileURLWithPath: common).appendingPathComponent("info/exclude")
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        guard !existing.split(separator: "\n").contains(Substring(line)) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let separator = existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n"
        try? (existing + separator + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// What the worktree holds that the project (the checkout at `root`) doesn't.
    public static func summary(_ worktree: GitWorktree, root: String) -> WorktreeSummary {
        var summary = WorktreeSummary()
        guard let head = GitChanges.run(["rev-parse", "HEAD"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let base = GitChanges.run(["merge-base", "HEAD", head], in: worktree.path)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return summary }
        summary.behind = Int(GitChanges.run(["rev-list", "--count", "HEAD.." + head], in: worktree.path)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        summary.commits = Int(GitChanges.run(["rev-list", "--count", base + "..HEAD"], in: worktree.path)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        for line in (GitChanges.run(["diff", "--numstat", base], in: worktree.path) ?? "").split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count >= 3 else { continue }
            summary.files += 1
            summary.added += Int(parts[0]) ?? 0
            summary.removed += Int(parts[1]) ?? 0
        }
        let status = GitChanges.parseStatus(GitChanges.run(["status", "--porcelain=v1", "-z", "--untracked-files=all"], in: worktree.path) ?? "")
        summary.uncommitted = status.count
        summary.files += status.filter { $0.1 == .untracked }.count
        // A squash leaves no trace in history: compare the files themselves.
        if summary.uncommitted == 0, summary.commits > 0 {
            let names = (GitChanges.run(["diff", "--name-only", "-z", base, "HEAD"], in: worktree.path) ?? "")
                .split(separator: "\0").map(String.init)
            summary.inProject = !names.isEmpty && GitChanges.run(["diff", "--quiet", worktree.branch, "--"] + names, in: root) != nil
        }
        return summary
    }

    /// Brings the worktree's work into the project as uncommitted changes, to
    /// look over and commit like any others (a squash merge: nothing is
    /// committed in the project). Work not yet committed in the worktree is
    /// committed there first. Returns git's complaint, nil when it worked; on a
    /// conflict the project is left as it was.
    public static func apply(_ worktree: GitWorktree, root: String) -> String? {
        // Backing out of a conflict resets the index: never with your own staged work in it.
        if GitChanges.run(["diff", "--cached", "--quiet"], in: root) == nil {
            return "You have staged changes in the project. Commit or unstage them first."
        }
        let pending = GitChanges.run(["status", "--porcelain=v1", "--untracked-files=all"], in: worktree.path) ?? ""
        if !pending.isEmpty {
            if let failure = GitChanges.runReporting(["add", "-A"], in: worktree.path) { return failure }
            if let failure = GitChanges.runReporting(["commit", "-q", "-m", "Work in \(worktree.name)"], in: worktree.path) { return failure }
        }
        if let failure = GitChanges.runReporting(["merge", "--squash", "--no-commit", worktree.branch], in: root) {
            GitChanges.run(["reset", "--merge"], in: root, allowFailure: true)
            return failure
        }
        return nil
    }

    /// Brings what the project has gained since the worktree was made into the worktree, so the
    /// agent works on top of it and its work comes back without clashing. The agent's own
    /// uncommitted work is committed first (a merge needs a clean tree). Only what the
    /// project has *committed* comes along. Returns git's complaint, nil when it worked; on a
    /// conflict the worktree is left as it was.
    public static func update(_ worktree: GitWorktree, root: String) -> String? {
        guard let head = GitChanges.run(["rev-parse", "HEAD"], in: root)?.trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty else {
            return "The project has no commits to bring in."
        }
        let pending = GitChanges.run(["status", "--porcelain=v1", "--untracked-files=all"], in: worktree.path) ?? ""
        if !pending.isEmpty {
            if let failure = GitChanges.runReporting(["add", "-A"], in: worktree.path) { return failure }
            if let failure = GitChanges.runReporting(["commit", "-q", "-m", "Work in \(worktree.name)"], in: worktree.path) { return failure }
        }
        if let failure = GitChanges.runReporting(["merge", "--no-edit", "-q", head], in: worktree.path) {
            GitChanges.run(["merge", "--abort"], in: worktree.path, allowFailure: true)
            return failure
        }
        return nil
    }

    /// Deletes the worktree's folder and its branch, with whatever was only there.
    public static func remove(_ worktree: GitWorktree, root: String) -> String? {
        if FileManager.default.fileExists(atPath: worktree.path),
           let failure = GitChanges.runReporting(["worktree", "remove", "--force", worktree.path], in: root) { return failure }
        GitChanges.run(["worktree", "prune"], in: root, allowFailure: true)
        if worktree.branch.hasPrefix(branchPrefix),
           GitChanges.run(["rev-parse", "--verify", "-q", "refs/heads/" + worktree.branch], in: root) != nil,
           let failure = GitChanges.runReporting(["branch", "-D", "-q", worktree.branch], in: root) { return failure }
        return nil
    }
}

/// What git said when it refused.
public struct GitFailure: Error, Sendable, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}
