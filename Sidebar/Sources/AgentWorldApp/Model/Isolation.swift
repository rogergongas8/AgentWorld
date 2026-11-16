import AgentWorldKit
import AppKit
import Foundation

/// One of a workspace's agent worktrees and how far it is from the project.
struct WorktreeState: Equatable, Identifiable {
    let worktree: GitWorktree
    var summary: WorktreeSummary
    /// When its folder was made.
    var created = Date.distantPast
    var id: String { worktree.path }
}

/// Agents that work apart: each in its own git worktree and branch, so two of
/// them never edit the same file on disk. Their work comes back to the
/// project as ordinary uncommitted changes, to look over and commit.
extension AppModel {
    static let isolateKey = "launchIsolated"

    /// Whether new agents open in a worktree of their own (the launcher's switch).
    var isolatesAgents: Bool { UserDefaults.standard.bool(forKey: Self.isolateKey) }

    /// A fresh worktree (prepared as the workspace asks) for an agent about to open in `folder`,
    /// when isolating is on and the folder is a repository; nil to open it in the folder itself.
    func isolationForLaunch(_ profile: LaunchProfile, in folder: String) -> (worktree: GitWorktree, setup: String?)? {
        guard isolatesAgents, profile.provider.isAgent, GitInfo.read(folder) != nil else { return nil }
        switch GitWorktrees.add(root: folder, prefix: profile.provider.id) {
        case .success(let worktree):
            refreshWorktrees(folder)
            let info = workspaceInfo[folder]
            let problems = GitWorktrees.prepare(worktree, root: folder, entries: info?.worktreeCopy ?? [])
            if !problems.isEmpty { tell("Part of \(worktree.name)'s setup was skipped", problems.joined(separator: "\n")) }
            let setup = info?.worktreeSetup?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (worktree, setup?.isEmpty == false ? setup : nil)
        case .failure(let failure):
            tell("\(profile.provider.name) opened in the project itself", failure.message)
            return nil
        }
    }

    func sessions(in worktree: GitWorktree) -> [TerminalSession] {
        allSessions.filter { $0.worktree?.path == worktree.path }
    }

    /// Rereads `folder`'s worktrees off the main thread; one read at a time.
    func refreshWorktrees(_ folder: String) {
        guard !worktreesInFlight.contains(folder) else { return }
        worktreesInFlight.insert(folder)
        Task.detached(priority: .utility) {
            let states = GitWorktrees.list(root: folder).map { worktree in
                WorktreeState(worktree: worktree, summary: GitWorktrees.summary(worktree, root: folder),
                              created: (try? FileManager.default.attributesOfItem(atPath: worktree.path)[.creationDate] as? Date) ?? .distantPast)
            }
            await MainActor.run {
                self.worktreesInFlight.remove(folder)
                // A copy with nothing in it isn't work: once nobody is in it, it goes (not one made a
                // moment ago, which may be about to get its agent, unless its agent just closed).
                let gone = states.filter { state in
                    state.summary.isEmpty && self.sessions(in: state.worktree).isEmpty
                        && (self.releasedWorktrees.contains(state.worktree.path) || Date().timeIntervalSince(state.created) > 120)
                }
                let kept = states.filter { state in !gone.contains { $0.id == state.id } }
                if (self.worktrees[folder] ?? []) != kept { self.worktrees[folder] = kept.isEmpty ? nil : kept }
                guard !gone.isEmpty else { return }
                Task.detached(priority: .utility) {
                    for state in gone { _ = GitWorktrees.remove(state.worktree, root: folder) }
                    await MainActor.run {
                        for state in gone { self.releasedWorktrees.remove(state.worktree.path) }
                        self.refreshWorktrees(folder)
                    }
                }
            }
        }
    }

    /// Its agents are closed: if that left the worktree empty, it is cleaned up right away.
    func release(worktreesOf sessions: [TerminalSession], folder: String) {
        let paths = sessions.compactMap { $0.worktree?.path }
        guard !paths.isEmpty else { return }
        releasedWorktrees.formUnion(paths)
        refreshWorktrees(folder)
    }

    /// Brings a worktree's work into the project as uncommitted changes.
    func applyWorktree(_ state: WorktreeState, in folder: String) {
        let worktree = state.worktree
        Task.detached(priority: .userInitiated) {
            let failure = GitWorktrees.apply(worktree, root: folder)
            await MainActor.run {
                self.refreshChanges(folder)
                self.refreshWorktrees(folder)
                if let failure {
                    self.tell("\(worktree.name) couldn't be brought in", failure + "\n\nThe project was left as it was. Commit or set aside what conflicts, or ask the agent to rebase onto the project, and try again.")
                }
            }
        }
    }

    /// Brings what the project has committed since into a worktree, so the agent builds on it.
    func updateWorktree(_ state: WorktreeState, in folder: String) {
        let worktree = state.worktree
        let working = sessions(in: worktree).contains { $0.status.tone == .busy }
        if working || state.summary.uncommitted > 0 {
            let alert = NSAlert()
            alert.messageText = "Update \(worktree.name) now?"
            alert.informativeText = (working ? "Its agent is still working. " : "")
                + "Its uncommitted work is saved as a commit first, then your project's \(state.summary.behind) new commit"
                + "\(state.summary.behind == 1 ? "" : "s") are merged in. If they clash, nothing changes."
            alert.addButton(withTitle: "Update")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Task.detached(priority: .userInitiated) {
            let failure = GitWorktrees.update(worktree, root: folder)
            await MainActor.run {
                self.refreshWorktrees(folder)
                if let failure {
                    self.tell("\(worktree.name) couldn't be updated",
                              failure + "\n\nYour project and that worktree both changed the same lines. Nothing was changed: ask its agent to merge the project's branch, or finish and bring its work in first.")
                }
            }
        }
    }

    /// Deletes a worktree and its branch, closing the agents in it. Asks first
    /// when there is work in it that the project doesn't have.
    func removeWorktree(_ state: WorktreeState, in folder: String) {
        let worktree = state.worktree
        // Its work already lives in the project: nothing is lost by removing it.
        if !state.summary.isEmpty, !state.summary.inProject {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Delete \(worktree.name) and its work?"
            alert.informativeText = "\(state.summary.files) changed file\(state.summary.files == 1 ? "" : "s") there "
                + "that you haven't brought into the project will be lost, along with the branch \(worktree.branch)."
            alert.addButton(withTitle: "Delete")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        for session in sessions(in: worktree) { close(session) }
        Task.detached(priority: .userInitiated) {
            let failure = GitWorktrees.remove(worktree, root: folder)
            await MainActor.run {
                self.refreshWorktrees(folder)
                if let failure { self.tell("\(worktree.name) couldn't be removed", failure) }
            }
        }
    }

    /// Undoes uncommitted changes after asking: edits go back to the last
    /// commit, new files to the Trash.
    func discardChanges(_ files: [FileChange], in folder: String) {
        guard !files.isEmpty, let root = changes[folder]?.root else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = files.count == 1 ? "Discard the changes to \(files[0].name)?" : "Discard the changes to \(files.count) files?"
        alert.informativeText = "Edits go back to the last commit and can't be recovered. New files are moved to the Trash."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if let open = openChange, files.contains(where: { $0.path == open.change.path }) { openChange = nil }
        Task.detached(priority: .userInitiated) {
            let failure = GitChanges.discard(files, root: root)
            await MainActor.run {
                self.refreshChanges(folder)
                if let failure { self.tell("Not everything could be discarded", failure) }
                self.offerUndo(root: root)
            }
        }
    }

    /// Asks before undoing a block of a diff; "don't ask again" is remembered.
    func confirmsDiscardingBlock() -> Bool {
        let key = "skipDiscardBlockPrompt"
        guard !UserDefaults.standard.bool(forKey: key) else { return true }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Discard this block?"
        alert.informativeText = "Its lines go back to the last commit and can't be recovered."
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't ask again"
        let confirmed = alert.runModal() == .alertFirstButtonReturn
        if confirmed, alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: key) }
        return confirmed
    }

    /// The files in `folder` that `session` is known to have changed.
    func changedFiles(by session: TerminalSession, in folder: String) -> [FileChange] {
        guard let workspace = changes[folder] else { return [] }
        return workspace.files.filter { workspace.sureBy[$0.path]?.contains(session.id) == true }
    }

    func tell(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }
}
