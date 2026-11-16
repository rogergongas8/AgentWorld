import Foundation
import Testing
@testable import AgentWorldKit

@Suite struct SessionHistoryTests {
    @Test func readsClaudeAndCodexConversationsOfAFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aw-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cwd = "/work/shop"
        let claude = root.appendingPathComponent("claude/" + ProjectSlug.slug(forCwd: cwd), isDirectory: true)
        let codex = root.appendingPathComponent("codex/2026/11/11", isDirectory: true)
        try FileManager.default.createDirectory(at: claude, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)

        // Claude: injected blocks and tool results come before what you typed.
        try [
            #"{"type":"user","isMeta":true,"message":{"content":"Caveat: ignore"}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"x"}]}}"#,
            #"{"type":"user","message":{"content":"<system-reminder>no</system-reminder>"}}"#,
            #"{"type":"user","message":{"content":[{"type":"text","text":"Fix the cart\ntotal, please"}]}}"#,
            #"{"type":"assistant","message":{"content":"ok"}}"#,
        ].joined(separator: "\n").write(to: claude.appendingPathComponent("aaaa-1111.jsonl"), atomically: true, encoding: .utf8)
        // Nothing typed yet: not worth listing.
        try #"{"type":"summary","summary":"x"}"#.write(to: claude.appendingPathComponent("empty.jsonl"), atomically: true, encoding: .utf8)

        let id = "0199aaaa-bbbb-7ccc-8ddd-eeeeffff0000"
        try [
            #"{"type":"session_meta","payload":{"cwd":"/work/shop","id":"\#(id)"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"developer","content":[{"type":"input_text","text":"rules"}]}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<environment_context>x</environment_context>"},{"type":"input_text","text":"Add taxes"}]}}"#,
        ].joined(separator: "\n").write(to: codex.appendingPathComponent("rollout-2026-11-11T10-00-00-\(id).jsonl"), atomically: true, encoding: .utf8)
        // Another project's rollout.
        try #"{"type":"session_meta","payload":{"cwd":"/work/other","id":"zzz"}}"#
            .write(to: codex.appendingPathComponent("rollout-other.jsonl"), atomically: true, encoding: .utf8)

        let sessions = SessionHistory.sessions(cwd: cwd, claudeRoot: root.appendingPathComponent("claude"), codexRoot: root.appendingPathComponent("codex"))
        #expect(Set(sessions.map(\.title)) == ["Fix the cart total, please", "Add taxes"])
        #expect(sessions.first { $0.source == .claude }?.id == "aaaa-1111")
        #expect(sessions.first { $0.source == .codex }?.id == id)
        // What was said, not only how it began.
        let hits = SessionHistory.search("cart total", in: sessions)
        #expect(hits.keys.contains("aaaa-1111"))
        #expect(hits["aaaa-1111"]?.lowercased().contains("cart") == true)
        #expect(SessionHistory.search("taxes", in: sessions).keys.contains(id))
        #expect(SessionHistory.search("nothing like this", in: sessions).isEmpty)
        #expect(SessionHistory.search("rules", in: sessions).isEmpty)   // developer text of a rollout isn't a message to search
        #expect(SessionHistory.sessions(cwd: "/nowhere", claudeRoot: root.appendingPathComponent("claude"), codexRoot: root.appendingPathComponent("codex")).isEmpty)
    }
}
