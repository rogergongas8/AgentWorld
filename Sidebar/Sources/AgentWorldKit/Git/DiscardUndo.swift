import CryptoKit
import Foundation

/// What a discard threw away, kept for a day so it can be put back: the files as they were
/// just before, and a fingerprint of how they ended up, so an undo never overwrites work
/// done after the discard.
public struct DiscardBackup: Codable, Sendable, Identifiable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        /// Relative to the repository root.
        public let path: String
        /// The file existed before the discard (a deleted one didn't).
        public let hadFile: Bool
        /// Its fingerprint once the discard was done; nil when the file was gone.
        public var after: String?
    }

    public let id: String
    public let date: Date
    public let root: String
    /// "3 files", "a block of cart.ts": for the "Undo" message.
    public let summary: String
    public var entries: [Entry]
}

public enum DiscardUndo {
    /// `~/AgentWorld/Undo`, or `base` (tests).
    static func folder(_ base: URL?) -> URL {
        base ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("AgentWorld/Undo", isDirectory: true)
    }

    /// Files past this aren't kept: a backup should never fill the disk.
    static let maxBytes = 20_000_000

    /// Saves `paths` (relative to `root`) as they are now. Call it right before discarding them.
    public static func begin(paths: [String], root: String, summary: String, base: URL? = nil) -> DiscardBackup? {
        let id = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(6)
        let dir = folder(base).appendingPathComponent(id, isDirectory: true)
        let fm = FileManager.default
        var entries: [DiscardBackup.Entry] = []
        for path in paths {
            let source = URL(fileURLWithPath: root).appendingPathComponent(path)
            if let data = try? Data(contentsOf: source), data.count <= maxBytes {
                let target = dir.appendingPathComponent("files").appendingPathComponent(path)
                do {
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: target)
                    entries.append(.init(path: path, hadFile: true, after: nil))
                } catch { continue }
            } else if !fm.fileExists(atPath: source.path) {
                entries.append(.init(path: path, hadFile: false, after: nil))
            }
        }
        guard !entries.isEmpty else { return nil }
        let backup = DiscardBackup(id: id, date: Date(), root: root, summary: summary, entries: entries)
        write(backup, in: dir)
        return backup
    }

    /// Records how each file ended up. Call it right after discarding.
    @discardableResult
    public static func finish(_ backup: DiscardBackup, base: URL? = nil) -> DiscardBackup {
        var done = backup
        for index in done.entries.indices {
            done.entries[index].after = fingerprint(URL(fileURLWithPath: done.root).appendingPathComponent(done.entries[index].path))
        }
        write(done, in: folder(base).appendingPathComponent(done.id, isDirectory: true))
        prune(base: base)
        return done
    }

    /// The newest backup of `root` (any when nil) younger than `age`.
    public static func latest(root: String? = nil, within age: TimeInterval = 86_400, base: URL? = nil) -> DiscardBackup? {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: folder(base), includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return dirs.compactMap { dir -> DiscardBackup? in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
            return try? decoder.decode(DiscardBackup.self, from: data)
        }
        .filter { (root == nil || $0.root == root) && Date().timeIntervalSince($0.date) < age }
        .max { $0.date < $1.date }
    }

    /// Puts the files back, except those changed since the discard, which are left as they are.
    public static func undo(_ backup: DiscardBackup, base: URL? = nil) -> (restored: [String], skipped: [String]) {
        let fm = FileManager.default
        let dir = folder(base).appendingPathComponent(backup.id, isDirectory: true)
        var restored: [String] = [], skipped: [String] = []
        for entry in backup.entries {
            let target = URL(fileURLWithPath: backup.root).appendingPathComponent(entry.path)
            guard fingerprint(target) == entry.after else { skipped.append(entry.path); continue }
            do {
                if entry.hadFile {
                    let data = try Data(contentsOf: dir.appendingPathComponent("files").appendingPathComponent(entry.path))
                    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: target)
                } else if fm.fileExists(atPath: target.path) {
                    try fm.removeItem(at: target)
                }
                restored.append(entry.path)
            } catch {
                skipped.append(entry.path)
            }
        }
        // Done: it can't be undone twice.
        if skipped.isEmpty { try? fm.removeItem(at: dir) }
        return (restored, skipped)
    }

    private static func fingerprint(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func write(_ backup: DiscardBackup, in dir: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? encoder.encode(backup).write(to: dir.appendingPathComponent("manifest.json"))
    }

    /// Backups older than a day, and all but the newest twenty, go.
    private static func prune(base: URL?) {
        let fm = FileManager.default
        let dirs = ((try? fm.contentsOfDirectory(at: folder(base), includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (index, entry) in dirs.enumerated() where index >= 20 || Date().timeIntervalSince(entry.1) > 86_400 {
            try? fm.removeItem(at: entry.0)
        }
    }
}
