import Foundation
import Testing
@testable import AgentWorldKit

@Suite struct SavedPromptsTests {
    @Test func startsWithExamplesAndKeepsWhatYouSave() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("aw-prompts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        // Nothing saved yet: the examples.
        #expect(SavedPrompts.load(from: file).count == SavedPrompts.starters.count)
        // Saved, even emptied: yours, not the examples again.
        SavedPrompts.save([], to: file)
        #expect(SavedPrompts.load(from: file).isEmpty)
        let mine = [SavedPrompt(title: "Lint", text: "Run the linter and fix what it finds.")]
        SavedPrompts.save(mine, to: file)
        #expect(SavedPrompts.load(from: file) == mine)
    }
}
