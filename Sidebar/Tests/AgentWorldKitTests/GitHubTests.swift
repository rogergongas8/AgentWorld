import Foundation
import Testing
@testable import AgentWorldKit

@Suite struct GitHubTests {
    private func pr(_ rollup: String, state: String = "OPEN") -> PullRequest? {
        GitHub.parse(Data(#"{"number":12,"title":"Add taxes","url":"https://github.com/o/r/pull/12","isDraft":false,"state":"\#(state)","statusCheckRollup":\#(rollup)}"#.utf8))
    }

    @Test func summarisesChecks() throws {
        let passing = try #require(pr(#"[{"status":"COMPLETED","conclusion":"SUCCESS"},{"status":"COMPLETED","conclusion":"SKIPPED"},{"state":"SUCCESS"}]"#))
        #expect(passing.checks == .passing && passing.passed == 3 && passing.total == 3)
        #expect(passing.number == 12 && passing.title == "Add taxes")

        #expect(try #require(pr(#"[{"status":"COMPLETED","conclusion":"SUCCESS"},{"status":"IN_PROGRESS","conclusion":""}]"#)).checks == .pending)
        // One failure outweighs what is still running.
        let failing = try #require(pr(#"[{"status":"COMPLETED","conclusion":"FAILURE"},{"status":"QUEUED"}]"#))
        #expect(failing.checks == .failing && failing.passed == 0)
        #expect(try #require(pr("[]")).checks == .none)
        #expect(try #require(pr("[]", state: "MERGED")).state == "MERGED")
    }

    @Test func refusesWhatIsNotAPullRequest() {
        #expect(GitHub.parse(Data("no pull requests found for branch".utf8)) == nil)
        #expect(GitHub.parse(Data(#"{"title":"x"}"#.utf8)) == nil)
    }
}
