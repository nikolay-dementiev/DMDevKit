import XCTest
import Foundation

/// `devkit ci-retry`: which runs start again. Retry and hands-off are both results (status 0); the answer is two lines
/// for `$GITHUB_OUTPUT`.
final class CIRetryDecisionEndToEndTests: XCTestCase {
    private static let retried = "decision=retry\nreason=lost-machine\n"

    private static func handsOff(_ reason: String) -> String { "decision=hands-off\nreason=\(reason)\n" }

    private static func newerRun(
        number: Int, event: String = "pull_request", branch: String = "feat/dmaction-cli", name: String = "CI"
    ) -> String {
        """
        {"total_count":1,"workflow_runs":[{"id":1,"name":"\(name)","event":"\(event)","head_branch":"\(branch)",\
        "run_number":\(number)}]}
        """
    }

    // MARK: - The runs of the real data

    func test_attemptOneOfTheRealRun_threeLostJobs_retries() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.decide(.lostAttempt1)

        XCTAssertEqual(result.status, 0, "a decision is status 0: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, Self.retried, "the two lines of GITHUB_OUTPUT: \(result.standardError)")
    }

    func test_attemptTwoOfTheRealRun_threeOtherLostJobs_retries() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.decide(.lostAttempt2)

        XCTAssertEqual(result.standardOutput, Self.retried, "attempt 2 is under the limit of 3: \(result.standardError)")
    }

    func test_theRealFailureOfALintJob_isHandedOff() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.decide(.realFailure)

        XCTAssertEqual(result.status, 0, "a hands-off is not an error: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, Self.handsOff("real-failure"), "a job with steps failed for real")
    }

    func test_aRunThatPassedOnAttemptThree_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.run = CIRetryRealRuns.dmactionRunAttempt3
        inputs.jobs = CIRetryRealRuns.dmactionJobsAttempt3
        inputs.payloadAttempt = 3

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("not-failure"), "nothing to do for a green run")
    }

    // MARK: - Which jobs count as lost

    func test_aRealFailureTogetherWithLostJobs_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.jobs = try CIRetrySUT.changingJob(157_532_983_768, in: inputs.jobs) {
            $0["conclusion"] = "failure"
            $0["steps"] = [["number": 1], ["number": 2]]
        }

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("real-failure"),
            "one real failure among lost jobs: a rerun would hide it")
    }

    func test_aCancelledJobWithoutTheKnownAnnotation_isHandedOffAsUnknown_andTheSummaryPrintsWhatItFound() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.annotations["157532983768"] =
            #"[{"annotation_level":"failure","message":"The runner was shut down by a person."}]"#
        let summary = sut.summaryFile()

        let result = try sut.decide(inputs, extra: ["--summary", summary.path])

        XCTAssertEqual(result.standardOutput, Self.handsOff("unknown-cancel"), "one slug for a text that is not known")
        let text = try String(contentsOf: summary, encoding: .utf8)
        XCTAssertTrue(text.contains("The runner was shut down by a person."),
            "the summary prints the annotation it found, so a changed wording is seen: \(text)")
    }

    func test_aWordingThatOnlyContainsTheKnownTextAsAPart_isNotTheKnownAnnotation() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.annotations["157532983768"] = #"[{"annotation_level":"failure","message":"The job was not acquired"}]"#

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("unknown-cancel"), "the whole text is compared, not a part")
    }

    func test_aKnownTextOnANoticeLevel_isNotTheFailureAnnotation() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        let text = "The job was not acquired by Runner of type hosted even after multiple attempts"
        inputs.annotations["157532983768"] = #"[{"annotation_level":"notice","message":"\#(text)"}]"#

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("unknown-cancel"), "the level is part of the proof")
    }

    func test_aFailedRunWhoseJobsAreAllGreen_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.jobs = CIRetryRealRuns.dmactionJobsAttempt3
            .replacingOccurrences(of: "\"run_attempt\":3", with: "\"run_attempt\":1")

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("no-lost-job"), "nothing lost, nothing to retry")
    }

    // MARK: - The run

    func test_aCancelledRun_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.run = try CIRetrySUT.replacing("conclusion", with: "cancelled", in: inputs.run)

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("not-failure"), "a person or a newer push cancelled it")
    }

    func test_otherWorkflowsAndEvents_areHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var release = CIRetrySUT.Inputs.lostAttempt1
        release.workflowName = "Release"
        var comment = CIRetrySUT.Inputs.lostAttempt1
        comment.event = "issue_comment"

        let byName = try sut.decide(release)
        let byEvent = try sut.decide(comment)

        XCTAssertEqual(byName.standardOutput, Self.handsOff("workflow-not-ci"),
            "the name of the run must be the configured one")
        XCTAssertEqual(byEvent.standardOutput, Self.handsOff("event-not-listed"), "an event outside the list")
    }

    func test_aRunNamedLikeTheOneConfigured_butConfiguredAsOther_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.run = try CIRetrySUT.replacing("name", with: "Release", in: inputs.run)

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("workflow-not-ci"),
            "the name is read from the run of the API, not taken from the option alone")
    }

    // MARK: - The limit and the staleness

    func test_attemptThree_retries_andAttemptFour_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var three = CIRetrySUT.Inputs.lostAttempt2
        three.run = try CIRetrySUT.replacing("run_attempt", with: 3, in: three.run)
        three.jobs = three.jobs.replacingOccurrences(of: "\"run_attempt\":2", with: "\"run_attempt\":3")
        three.payloadAttempt = 3
        var four = three
        four.run = try CIRetrySUT.replacing("run_attempt", with: 4, in: four.run)
        four.jobs = four.jobs.replacingOccurrences(of: "\"run_attempt\":3", with: "\"run_attempt\":4")
        four.payloadAttempt = 4

        let resultThree = try sut.decide(three)
        let resultFour = try sut.decide(four)

        XCTAssertEqual(resultThree.standardOutput, Self.retried, "3 reruns are allowed: attempts 1, 2 and 3 may rerun")
        XCTAssertEqual(resultFour.standardOutput, Self.handsOff("attempt-limit"), "the fourth attempt is the last")
    }

    func test_theLimitIsTheOption() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt2
        inputs.maxReruns = 1

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("attempt-limit"), "one rerun allowed, attempt 2 is the last")
    }

    func test_aPayloadAttemptThatIsNotTheLiveOne_isHandedOff() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.run = try CIRetrySUT.replacing("run_attempt", with: 2, in: inputs.run)

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.standardOutput, Self.handsOff("attempt-changed"),
            "a newer attempt exists: the payload is out of date")
    }

    func test_aNewerRunOfTheSameBranch_isHandedOff_forPullRequestsAndPushes() throws {
        let sut = try makeCIRetrySUT()
        for event in ["pull_request", "push"] {
            var inputs = CIRetrySUT.Inputs.lostAttempt1
            inputs.event = event
            inputs.run = try CIRetrySUT.replacing("event", with: event, in: inputs.run)
            inputs.newer = Self.newerRun(number: 107, event: event)

            let result = try sut.decide(inputs)

            XCTAssertEqual(result.standardOutput, Self.handsOff("newer-run"), "\(event): a newer run exists")
        }
    }

    func test_runsThatAreNotNewerOrNotTheSame_doNotStopTheRetry() throws {
        let sut = try makeCIRetrySUT()
        let others = [
            Self.newerRun(number: 105), Self.newerRun(number: 106), Self.newerRun(number: 107, branch: "other"),
            Self.newerRun(number: 107, event: "push"), Self.newerRun(number: 107, name: "Release")
        ]
        for newer in others {
            var inputs = CIRetrySUT.Inputs.lostAttempt1
            inputs.newer = newer

            let result = try sut.decide(inputs)

            XCTAssertEqual(result.standardOutput, Self.retried,
                "\(newer) is not a newer run of this run: \(result.standardError)")
        }
    }

    func test_scheduledAndDispatchedRuns_ignoreNewerRuns() throws {
        let sut = try makeCIRetrySUT()
        for event in ["schedule", "workflow_dispatch"] {
            var inputs = CIRetrySUT.Inputs.lostAttempt1
            inputs.event = event
            inputs.run = try CIRetrySUT.replacing("event", with: event, in: inputs.run)
            inputs.newer = Self.newerRun(number: 107, event: event)

            let result = try sut.decide(inputs)

            XCTAssertEqual(result.standardOutput, Self.retried, "\(event): a run of its own, not replaced")
        }
    }
}
