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
    /// The CLI's transcript of it, for searching what was said.
    public let file: URL?

    public init(id: String, source: Source, title: String, lastUsed: Date, file: URL? = nil) {
        self.id = id
        self.source = source
        self.title = title
        self.lastUsed = lastUsed
        self.file = file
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
            return PastSession(id: file.deletingPathExtension().lastPathComponent, source: .claude, title: title, lastUsed: date, file: file)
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
                found.append(PastSession(id: id, source: .codex, title: title, lastUsed: date, file: file))
                if found.count == limit { break }
            }
        }
        return found
    }

    /// What was said in `sessions` that has every word of `query` in one message, as a short
    /// snippet around the first word, by session id. It reads the transcripts
    /// whole, so it belongs off the main thread.
    public static func search(_ query: String, in sessions: [PastSession], limit: Int = 12) -> [String: String] {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        guard !words.isEmpty else { return [:] }
        var found: [String: String] = [:]
        for session in sessions {
            // Mapped, not read in: long sessions run to tens of megabytes.
            guard let file = session.file, let data = try? Data(contentsOf: file, options: .alwaysMapped), data.count < 80_000_000 else { continue }
            for line in data.split(separator: 10) {
                // A line with an image in it is huge and has no words worth finding.
                guard line.count < 300_000, String(decoding: line, as: UTF8.self).lowercased().containsAll(words) else { continue }
                guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
                if let snippet = messageTexts(object).lazy.compactMap({ snippet(of: words, in: $0) }).first {
                    found[session.id] = snippet
                    break
                }
            }
            if found.count >= limit { break }
        }
        return found
    }

    /// The text of one transcript line, whichever CLI wrote it.
    private static func messageTexts(_ object: [String: Any]) -> [String] {
        func texts(_ content: Any?) -> [String] {
            if let text = content as? String { return [text] }
            return (content as? [[String: Any]])?.compactMap { $0["text"] as? String } ?? []
        }
        // Only what you and the agent said: not the instructions the CLI injects around it.
        let spoken: ([String]) -> [String] = { $0.filter(isPrompt) }
        if let message = object["message"] as? [String: Any], object["isMeta"] as? Bool != true { return spoken(texts(message["content"])) }   // Claude Code
        if let payload = object["payload"] as? [String: Any], payload["type"] as? String == "message",
           ["user", "assistant"].contains(payload["role"] as? String ?? "") { return spoken(texts(payload["content"])) }   // Codex
        return []
    }

    private static func snippet(of words: [String], in text: String) -> String? {
        let lower = text.lowercased()
        guard words.allSatisfy({ lower.contains($0) }), let range = lower.range(of: words[0]) else { return nil }
        let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 50, limitedBy: text.endIndex) ?? text.endIndex
        return text[start..<end].split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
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

private extension String {
    func containsAll(_ words: [String]) -> Bool { words.allSatisfy { contains($0) } }
}
