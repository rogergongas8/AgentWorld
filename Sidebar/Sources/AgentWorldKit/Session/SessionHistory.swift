import Foundation

/// A conversation one of the CLIs keeps on disk, that it can pick up again.
public struct PastSession: Sendable, Equatable, Identifiable {
    public enum Source: String, Sendable { case claude, codex }

    /// The id the CLI's own resume takes (`claude --resume`, `codex resume`).
    public let id: String
    public let source: Source
    /// How it began: your first prompt, on one line.
    public let title: String
    public let lastUsed: Date

    public init(id: String, source: Source, title: String, lastUsed: Date) {
        self.id = id
        self.source = source
        self.title = title
        self.lastUsed = lastUsed
    }
}

/// Past conversations in a project, read from what each CLI already writes:
/// Claude Code's transcripts and Codex's rollout files.
public enum SessionHistory {
    /// The newest `limit` conversations held in `cwd`, newest first.
    public static func sessions(cwd: String, limit: Int = 40, claudeRoot: URL? = nil, codexRoot: URL? = nil) -> [PastSession] {
        let all = claude(cwd: cwd, root: claudeRoot ?? ProjectSlug.defaultProjectsRoot, limit: limit)
            + codex(cwd: cwd, root: codexRoot ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/sessions", isDirectory: true), limit: limit)
        return Array(all.sorted { $0.lastUsed > $1.lastUsed }.prefix(limit))
    }

    static func claude(cwd: String, root: URL, limit: Int) -> [PastSession] {
        guard let directory = ProjectSlug.sessionDirectory(forCwd: cwd, projectsRoot: root) else { return [] }
        return newest(jsonlFiles(in: directory, deep: false), limit).compactMap { file, date in
            guard let title = firstPrompt(in: file, text: claudePrompt) else { return nil }
            return PastSession(id: file.deletingPathExtension().lastPathComponent, source: .claude, title: title, lastUsed: date)
        }
    }

    static func codex(cwd: String, root: URL, limit: Int) -> [PastSession] {
        // Rollouts aren't grouped by project: the newest few hundred, kept when they opened in `cwd`.
        var found: [PastSession] = []
        for (file, date) in newest(jsonlFiles(in: root, deep: true), 300) {
            var id: String?
            var matches = false
            let title = firstPrompt(in: file) { object in
                let payload = object["payload"] as? [String: Any] ?? [:]
                if object["type"] as? String == "session_meta" {
                    matches = payload["cwd"] as? String == cwd
                    id = payload["id"] as? String
                    return nil
                }
                guard matches, payload["role"] as? String == "user" else { return nil }
                return (payload["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.first(where: isPrompt)
            }
            // The file name ends in the session's UUID, when the header didn't give it.
            let name = file.deletingPathExtension().lastPathComponent
            if matches, let title, let id = id ?? (name.count >= 36 ? String(name.suffix(36)) : nil) {
                found.append(PastSession(id: id, source: .codex, title: title, lastUsed: date))
                if found.count == limit { break }
            }
        }
        return found
    }

    /// Claude Code: `{"type":"user","message":{"content": "…" | [{"type":"text","text":"…"}]}}`.
    private static func claudePrompt(_ object: [String: Any]) -> String? {
        guard object["type"] as? String == "user", object["isMeta"] as? Bool != true, object["isSidechain"] as? Bool != true,
              let message = object["message"] as? [String: Any] else { return nil }
        if let text = message["content"] as? String { return isPrompt(text) ? text : nil }
        return (message["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.first(where: isPrompt)
    }

    /// Something you typed, not a tool result or a block the CLI injected (`<system-reminder>…`).
    private static func isPrompt(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix("<") && !trimmed.hasPrefix("Caveat:")
    }

    /// The first line of the file's opening stretch that `text` reads a prompt from, flattened to one line.
    private static func firstPrompt(in file: URL, text: ([String: Any]) -> String?) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        // The opening is enough, and transcripts run to many megabytes.
        let data = (try? handle.read(upToCount: 400_000)) ?? Data()
        for line in data.split(separator: 10).prefix(200) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let prompt = text(object) else { continue }
            let flat = prompt.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return flat.count > 140 ? String(flat.prefix(140)) + "…" : flat
        }
        return nil
    }

    private static func jsonlFiles(in directory: URL, deep: Bool) -> [(URL, Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let urls: [URL]
        if deep {
            urls = (FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys)?.compactMap { $0 as? URL }) ?? []
        } else {
            urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        }
        return urls.filter { $0.pathExtension == "jsonl" }.map { url in
            (url, (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
        }
    }

    private static func newest(_ files: [(URL, Date)], _ count: Int) -> [(URL, Date)] {
        Array(files.sorted { $0.1 > $1.1 }.prefix(count))
    }
}
