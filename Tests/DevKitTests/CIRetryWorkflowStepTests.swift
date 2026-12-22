import XCTest
import Foundation

/// The last step of `.github/workflows/ci-retry.yml`, run with a `gh` that answers as the test says: a refusal of the token
/// (for example after a Dependabot run, whose token may be read-only) must stay visible, and a dry run must call nothing.
final class CIRetryWorkflowStepTests: XCTestCase {
    private static let refusal = "gh: Resource not accessible by integration (HTTP 403)"

    func test_aTokenThatMayNotWrite_endsRed_andTheSummaryShowsTheStatusText() throws {
        let sut = try makeSUT(gh: "echo '\(Self.refusal)' >&2\nexit 1\n")

        let result = try sut.run(dryRun: "false")

        XCTAssertEqual(result.status, 1, "a refused rerun makes the step, and so the run, red: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("The rerun was refused: \(Self.refusal)"),
            "the summary shows the status text of the refusal, got \(sut.summary())")
        XCTAssertTrue(result.standardError.contains(Self.refusal), "the log shows it too, got \(result.standardError)")
    }

    func test_aLiveRerunThatIsAccepted_callsTheEndpointOnce_andSaysSo() throws {
        let sut = try makeSUT(gh: "echo \"$@\" >> \"$GH_LOG\"\n")

        let result = try sut.run(dryRun: "false")

        XCTAssertEqual(result.status, 0, "an accepted rerun ends green: \(result.standardError)")
        XCTAssertEqual(sut.calls(), "api -X POST repos/owner/repo/actions/runs/4711/rerun-failed-jobs\n",
            "exactly one call, to the endpoint of the run")
        XCTAssertTrue(sut.summary().contains("The failed jobs of run 4711 were started again as attempt 3."),
            "the summary says what was started, got \(sut.summary())")
        XCTAssertTrue(sut.summary().contains("If attempt 3 loses jobs again, no further automatic rerun is certain"),
            "and the advice for the case that the new attempt loses jobs again, got \(sut.summary())")
    }

    func test_aDryRun_callsNothing_andSaysNothingWasStarted() throws {
        let sut = try makeSUT(gh: "echo \"$@\" >> \"$GH_LOG\"\nexit 1\n")

        let result = try sut.run(dryRun: "true")

        XCTAssertEqual(result.status, 0, "a dry run ends green: \(result.standardError)")
        XCTAssertEqual(sut.calls(), "", "gh is not called in a dry run")
        XCTAssertTrue(sut.summary().contains("Dry run: nothing was started."),
            "the summary says so, got \(sut.summary())")
        XCTAssertFalse(sut.summary().contains("were started again"), "and says nothing that did not happen")
    }

    func test_aDecisionThatEndsWithStatusTwo_endsRed_andTheSummarySaysWhy() throws {
        let python = "echo 'ci-retry: the jobs are shorter than total_count' >&2\nexit 2\n"
        let sut = try makeSUT(gh: "", step: "Decide", python: python)

        let result = try sut.run(dryRun: "true")

        XCTAssertEqual(result.status, 1, "an answer that cannot be read makes the step red: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("The decision could not be made: ci-retry: the jobs are shorter than total_count"),
            "the summary says why, got \(sut.summary())")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let script: URL
        let summaryFile: URL
        let log: URL

        func run(dryRun: String) throws -> Captured {
            let environment = fixture.shimmedEnvironment(adding: [
                "DRY_RUN": dryRun, "GH_REPO": "owner/repo", "RUN_ID": "4711", "ATTEMPT": "2", "GH_LOG": log.path,
                "EVENT": "pull_request", "WORKFLOW_NAME": "CI", "MAX_RERUNS": "3",
                "GITHUB_STEP_SUMMARY": summaryFile.path
            ])
            return try fixture.capture("/bin/bash", [script.path], in: fixture.directory, environment: environment)
        }

        func summary() -> String { (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? "" }
        func calls() -> String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }
    }

    /// The `run:` of the step with the given name, as the runner would write it to a file.
    private func stepScript(named name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent(".github/workflows/ci-retry.yml"), encoding: .utf8)
        let lines = text.components(separatedBy: "\n")
        let start = try XCTUnwrap(lines.firstIndex { $0.contains("- name: \(name)") }, "the step exists")
        let runLine = try XCTUnwrap(lines[start...].firstIndex { $0 == "        run: |" }, "the step has a block run")
        var body: [String] = []
        for line in lines[(runLine + 1)...] {
            if !line.isEmpty && !line.hasPrefix("          ") { break }
            body.append(line.isEmpty ? "" : String(line.dropFirst(10)))
        }
        return body.joined(separator: "\n") + "\n"
    }

    private func makeSUT(gh: String, step: String = "Start the failed jobs again", python: String? = nil) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        try fixture.writeShim(named: "gh", body: gh)
        if let python { try fixture.writeShim(named: "python3", body: python) }
        let script = directory.appendingPathComponent("step.sh")
        try stepScript(named: step).write(to: script, atomically: true, encoding: .utf8)
        return SUT(fixture: fixture, script: script, summaryFile: directory.appendingPathComponent("summary.md"),
            log: directory.appendingPathComponent("gh.log"))
    }
}
