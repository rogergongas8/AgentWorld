import AgentWorldKit
import AppKit
import Foundation

/// The pull request of the branch a workspace is on, and its checks, read with `gh`.
extension AppModel {
    /// Whether this workspace's branch is one a pull request would come from.
    func canOpenPullRequest(in folder: String) -> Bool {
        guard Preferences.shared.checksPullRequests, onGitHub[folder] == true, let branch = git[folder]?.branch else { return false }
        return Self.comesFromABranch(branch)
    }

    /// The project's own branch is where pull requests go, not where they come from.
    static func comesFromABranch(_ branch: String) -> Bool {
        !["main", "master", "trunk", "develop"].contains(branch) && !branch.hasPrefix("agentworld/")
    }

    /// Rereads it off the main thread, at most every minute (or at once when `force`).
    func refreshPullRequest(_ folder: String, force: Bool = false) {
        guard Preferences.shared.checksPullRequests, let branch = git[folder]?.branch else { return }
        guard Self.comesFromABranch(branch) else {
            if pullRequests[folder] != nil { pullRequests[folder] = nil }
            return
        }
        // Whether the remote is GitHub is local and quick; GitHub itself is asked at most once a minute.
        let due = force || Date().timeIntervalSince(pullRequestsReadAt[folder] ?? .distantPast) > 60
        if due { pullRequestsReadAt[folder] = Date() }
        Task.detached(priority: .utility) {
            let onGitHub = GitHub.isGitHubRepo(folder)
            let found = onGitHub && due ? GitHub.pullRequest(in: folder) : nil
            await MainActor.run {
                if self.onGitHub[folder] != onGitHub { self.onGitHub[folder] = onGitHub }
                if due, self.pullRequests[folder] != found { self.pullRequests[folder] = found }
            }
        }
    }

    /// Pushes the branch and opens GitHub's new-pull-request page, after asking: a push is
    /// something that leaves your machine.
    func openPullRequest(in folder: String) {
        guard let branch = git[folder]?.branch else { return }
        let alert = NSAlert()
        alert.messageText = "Push \(branch) and open a pull request?"
        alert.informativeText = "The branch is pushed to its remote, then GitHub's page for the new pull request opens in your browser, "
            + "filled in from your commits. Nothing is created until you confirm there."
        alert.addButton(withTitle: "Push and open")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task.detached(priority: .userInitiated) {
            let failure = GitHub.openPullRequest(in: folder)
            await MainActor.run {
                if let failure { self.tell("The pull request wasn't opened", failure) }
                self.refreshPullRequest(folder, force: true)
            }
        }
    }
}
