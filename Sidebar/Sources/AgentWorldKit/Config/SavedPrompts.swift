import Foundation

/// An instruction you send often ("review the uncommitted changes", "explain this error").
public struct SavedPrompt: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var text: String

    public init(id: UUID = UUID(), title: String, text: String) {
        self.id = id
        self.title = title
        self.text = text
    }
}

/// `~/.config/agentworld/prompts.json` (or `$AGENTWORLD_PROMPTS`), a plain list.
public enum SavedPrompts {
    public static var url: URL {
        if let path = ProcessInfo.processInfo.environment["AGENTWORLD_PROMPTS"] { return URL(fileURLWithPath: path) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/agentworld/prompts.json")
    }

    /// What you saved; a few useful ones the first time, so the feature shows what it is for.
    public static func load(from file: URL? = nil) -> [SavedPrompt] {
        let file = file ?? url
        if let data = try? Data(contentsOf: file), let prompts = try? JSONDecoder().decode([SavedPrompt].self, from: data) { return prompts }
        return FileManager.default.fileExists(atPath: file.path) ? [] : starters
    }

    public static func save(_ prompts: [SavedPrompt], to file: URL? = nil) {
        let file = file ?? url
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encoder.encode(prompts).write(to: file, options: .atomic)
    }

    static let starters = [
        SavedPrompt(title: "Review my changes", text: "Review the uncommitted changes in this repository (git diff) and point out bugs or anything to fix before I commit."),
        SavedPrompt(title: "Explain this error", text: "Explain the last error in this terminal: what caused it, and the smallest fix."),
        SavedPrompt(title: "Add tests for what changed", text: "Write tests for the uncommitted changes, following how this project already tests things, and run them."),
        SavedPrompt(title: "Summarize where we are", text: "Summarize what we did in this session, what is left, and what you would do next."),
    ]
}
