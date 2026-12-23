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

    func test_aLiveCallThatNamesARun_stopsBeforeAnythingIsRead() throws {
        let sut = try makeSUT(gh: "echo \"$@\" >> \"$GH_LOG\"\n", step: "Check the inputs")

        let result = try sut.run(dryRun: "false", extra: Self.inputsEnvironment(runID: "5"))

        XCTAssertEqual(result.status, 1, "a live call with a run-id stops: \(result.standardError)")
        XCTAssertTrue(sut.summary().contains("a live call takes no run-id"), "the summary says why, got \(sut.summary())")
    }

    func test_aDryRunThatNamesARun_isAccepted() throws {
        let sut = try makeSUT(gh: "", step: "Check the inputs")

        let result = try sut.run(dryRun: "true", extra: Self.inputsEnvironment(runID: "5"))

        XCTAssertEqual(result.status, 0, "a dry run may name a run: \(result.standardError)")
    }

    func test_withARunIdGiven_theAttemptAndTheEventComeFromThatRun_notFromThePayload() throws {
        let gh = """
            case "$*" in
              *"/attempts/3/jobs"*) echo '{"total_count":0,"jobs":[]}' ;;
              *"/actions/runs/5") echo '{"run_attempt":3,"event":"schedule"}' ;;
              *) echo "unexpected: $*" >&2; exit 1 ;;
            esac

            """
        let sut = try makeSUT(gh: gh, step: "Fetch the answers of the API")

        let result = try sut.run(dryRun: "true", extra: [
            "RUN_ID": "5", "INPUT_RUN_ID": "5", "PAYLOAD_ATTEMPT": "1", "PAYLOAD_EVENT": "pull_request"
        ])

        XCTAssertEqual(result.status, 0, "the reading goes by the attempt of the run: \(result.standardError)")
        XCTAssertTrue(sut.environmentFile().contains("ATTEMPT=3\n"), "the attempt of the run, got \(sut.environmentFile())")
        XCTAssertTrue(sut.environmentFile().contains("EVENT=schedule\n"), "the event of the run, got \(sut.environmentFile())")
    }

    // MARK: - Helpers

    private static func inputsEnvironment(runID: String) -> [String: String] {
        [
            "INPUT_RUN_ID": runID, "INPUT_DEVKIT_SHA": String(repeating: "ab12", count: 10), "JOB_WORKFLOW_SHA": "",
            "CALLER_WORKFLOW_SHA": "", "CALLER_WORKFLOW_REF": "", "JOB_CONTEXT": "{}", "PAYLOAD_RUN_ID": "", "PAYLOAD_ATTEMPT": ""
        ]
    }

    private struct SUT {
        let fixture: EndToEndFixture
        let script: URL
        let summaryFile: URL
        let log: URL

        func run(dryRun: String, extra: [String: String] = [:]) throws -> Captured {
            let environment = fixture.shimmedEnvironment(adding: extra.merging([
                "DRY_RUN": dryRun, "GH_REPO": "owner/repo", "RUN_ID": "4711", "ATTEMPT": "2", "GH_LOG": log.path,
                "EVENT": "pull_request", "WORKFLOW_NAME": "CI", "MAX_RERUNS": "3",
                "GITHUB_STEP_SUMMARY": summaryFile.path, "GITHUB_OUTPUT": summaryFile.path + ".out",
                "GITHUB_ENV": summaryFile.path + ".env"
            ]) { given, _ in given })
            return try fixture.capture("/bin/bash", [script.path], in: fixture.directory, environment: environment)
        }

        func summary() -> String { (try? String(contentsOf: summaryFile, encoding: .utf8)) ?? "" }
        func calls() -> String { (try? String(contentsOf: log, encoding: .utf8)) ?? "" }
        func environmentFile() -> String {
            (try? String(contentsOf: URL(fileURLWithPath: summaryFile.path + ".env"), encoding: .utf8)) ?? ""
        }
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
