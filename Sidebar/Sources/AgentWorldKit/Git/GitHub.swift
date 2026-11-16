import Foundation

/// A pull request and how its checks are doing.
public struct PullRequest: Sendable, Equatable {
    public enum Checks: Sendable, Equatable { case none, pending, passing, failing }

    public let number: Int
    public let title: String
    public let url: String
    public let isDraft: Bool
    /// "OPEN", "MERGED" or "CLOSED".
    public let state: String
    public let checks: Checks
    public let passed: Int
    public let total: Int

    public init(number: Int, title: String, url: String, isDraft: Bool, state: String, checks: Checks, passed: Int, total: Int) {
        self.number = number
        self.title = title
        self.url = url
        self.isDraft = isDraft
        self.state = state
        self.checks = checks
        self.passed = passed
        self.total = total
    }
}

/// Pull requests through the `gh` command line, the way you would from a terminal:
/// it uses your own `gh auth login`, and nothing here talks to GitHub directly.
public enum GitHub {
    /// `gh`, where a Dock-launched app (a bare PATH) wouldn't find it.
    public static func executable() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let fromPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map { "\($0)/gh" }
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "\(home)/.local/bin/gh", "/usr/bin/gh"] + fromPath
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The remote pushes go to: `origin`, or the only/first one when it has another name.
    static func remote(in root: String) -> String? {
        let names = (GitChanges.run(["remote"], in: root) ?? "").split(separator: "\n").map(String.init)
        return names.contains("origin") ? "origin" : names.first
    }

    /// Whether the repository's remote is on github.com.
    public static func isGitHubRepo(_ root: String) -> Bool {
        guard let remote = remote(in: root) else { return false }
        return (GitChanges.run(["remote", "get-url", remote], in: root) ?? "").contains("github.com")
    }

    /// The pull request of `root`'s current branch, nil when there is none (or `gh` can't tell).
    public static func pullRequest(in root: String) -> PullRequest? {
        guard let output = run(["pr", "view", "--json", "number,title,url,isDraft,state,statusCheckRollup"], in: root, timeout: 20).output,
              let data = output.data(using: .utf8) else { return nil }
        return parse(data)
    }

    /// `gh pr view --json …` into a pull request.
    static func parse(_ data: Data) -> PullRequest? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let number = object["number"] as? Int, let url = object["url"] as? String else { return nil }
        var passed = 0, pending = 0, failed = 0
        let rollup = object["statusCheckRollup"] as? [[String: Any]] ?? []
        for check in rollup {
            // A check run says status + conclusion, a commit status just its state.
            let conclusion = (check["conclusion"] as? String ?? check["state"] as? String ?? "").uppercased()
            let status = (check["status"] as? String ?? "COMPLETED").uppercased()
            if status != "COMPLETED" || conclusion == "PENDING" || conclusion == "EXPECTED" { pending += 1 }
            else if ["SUCCESS", "NEUTRAL", "SKIPPED"].contains(conclusion) { passed += 1 }
            else { failed += 1 }
        }
        let checks: PullRequest.Checks = rollup.isEmpty ? .none : failed > 0 ? .failing : pending > 0 ? .pending : .passing
        return PullRequest(number: number, title: object["title"] as? String ?? "", url: url, isDraft: object["isDraft"] as? Bool ?? false,
                           state: object["state"] as? String ?? "OPEN", checks: checks, passed: passed, total: rollup.count)
    }

    /// Pushes the current branch and opens GitHub's page for the new pull request, filled in
    /// from the commits. Returns what went wrong, nil when the page was opened.
    public static func openPullRequest(in root: String) -> String? {
        guard let remote = remote(in: root) else { return "This repository has no remote to push to." }
        if let failure = GitChanges.runReporting(["push", "-u", "-q", remote, "HEAD"], in: root) { return "The push failed: " + failure }
        let result = run(["pr", "create", "--fill", "--web"], in: root, timeout: 60)
        return result.status == 0 ? nil : (result.output ?? "gh couldn't open the pull request.")
    }

    private static func run(_ arguments: [String], in folder: String, timeout: TimeInterval) -> (status: Int32, output: String?) {
        guard let gh = executable() else { return (-1, "Install the GitHub CLI (gh) to use pull requests.") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gh)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: folder)
        var environment = ProcessInfo.processInfo.environment
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GH_NO_UPDATE_NOTIFIER"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        // A network call that never answers must not hold the caller for good.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return (process.terminationStatus, process.terminationStatus == 0 || !text.isEmpty ? text : nil)
    }
}
