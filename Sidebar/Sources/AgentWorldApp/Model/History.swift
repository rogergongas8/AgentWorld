import AgentWorldKit
import Foundation

/// Conversations from other days: found in what each CLI keeps on disk and
/// reopened with the CLI's own resume.
extension AppModel {
    /// What is known of `folder`'s past conversations, reread in the background
    /// when it is more than a few seconds old.
    func pastSessions(in folder: String) -> [PastSession] {
        if Date().timeIntervalSince(historyReadAt[folder] ?? .distantPast) > 15 {
            historyReadAt[folder] = Date()
            Task.detached(priority: .utility) {
                let sessions = SessionHistory.sessions(cwd: folder)
                await MainActor.run { if self.history[folder] != sessions { self.history[folder] = sessions } }
            }
        }
        // The ones open right now are in Terminals already.
        let open = Set(allSessions.compactMap(\.resumeID))
        return (history[folder] ?? []).filter { !open.contains($0.id) }
    }

    /// Looks inside the project's past conversations for what you typed in ⌘K, a moment after you
    /// stop typing, so sessions that mention it show up even when their first prompt doesn't.
    func searchHistory(_ query: String, in folder: String) {
        historySearch?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else {
            if !historyMatches.isEmpty { historyMatches = [:] }
            historyQuery = ""
            return
        }
        let sessions = history[folder] ?? []
        historySearch = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            let found = await Task.detached(priority: .utility) {
                // The list may not have been read yet when the first letters are typed.
                SessionHistory.search(trimmed, in: sessions.isEmpty ? SessionHistory.sessions(cwd: folder) : sessions)
            }.value
            guard !Task.isCancelled else { return }
            historyQuery = trimmed
            historyMatches = found
        }
    }

    func provider(of past: PastSession) -> Provider {
        past.source == .claude ? .claude : .codex
    }

    /// Reopens a past conversation in a new tab.
    func resume(_ past: PastSession, in folder: String) {
        let provider = provider(of: past)
        guard let profile = profiles.first(where: { $0.provider == provider && !$0.isCustom }) else { return }
        if launch(profile, in: folder, resumeID: past.id) == nil {
            tell("\(provider.name) isn't installed", "The conversation is still on disk; install the CLI to pick it up.")
        }
    }

    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        switch seconds {
        case ..<90: return "just now"
        case ..<3600: return "\(Int(seconds / 60)) min ago"
        case ..<86_400: return "\(Int(seconds / 3600)) h ago"
        case ..<(86_400 * 2): return "yesterday"
        case ..<(86_400 * 30): return "\(Int(seconds / 86_400)) days ago"
        default: return "\(Int(seconds / (86_400 * 30))) mo ago"
        }
    }
}
