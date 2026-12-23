import XCTest
import Foundation

/// `devkit ci-retry` on answers that are incomplete or unreadable: status 2, no decision line, never a retry on doubt.
final class CIRetryReadingEndToEndTests: XCTestCase {
    func test_anIncompleteAnswer_isAnError_notARetry() throws {
        let sut = try makeCIRetrySUT()
        var fewerJobs = CIRetrySUT.Inputs.lostAttempt1
        fewerJobs.jobs = try CIRetrySUT.replacing("total_count", with: 12, in: fewerJobs.jobs)
        var noAnnotations = CIRetrySUT.Inputs.lostAttempt1
        noAnnotations.annotations = [:]
        var otherAttempt = CIRetrySUT.Inputs.lostAttempt1
        otherAttempt.jobs = CIRetryRealRuns.dmactionJobsAttempt2
        otherAttempt.annotations = CIRetryRealRuns.lostAnnotationsAttempt2
        let cases: [(String, CIRetrySUT.Inputs)] = [
            ("fewer jobs than total_count", fewerJobs),
            ("no annotation file for a lost job", noAnnotations),
            ("jobs of another attempt than the payload", otherAttempt)
        ]

        for (name, inputs) in cases {
            let result = try sut.decide(inputs)

            XCTAssertEqual(result.status, 2, "\(name): \(result.standardOutput)")
            XCTAssertFalse(result.standardOutput.contains("decision="), "\(name): no decision line: \(result.standardOutput)")
            XCTAssertTrue(result.standardError.hasPrefix("ci-retry: "), "\(name): the message is named: \(result.standardError)")
        }
    }

    func test_aFileThatIsNotJSON_orIsEmpty_isAnError() throws {
        let sut = try makeCIRetrySUT()
        for text in ["", "not json", "[1,2]", #"{"id":1}"#] {
            var inputs = CIRetrySUT.Inputs.lostAttempt1
            inputs.run = text
            var jobs = CIRetrySUT.Inputs.lostAttempt1
            jobs.jobs = text

            let byRun = try sut.decide(inputs)
            let byJobs = try sut.decide(jobs)

            XCTAssertEqual(byRun.status, 2, "run file '\(text)': \(byRun.standardOutput)")
            XCTAssertEqual(byJobs.status, 2, "jobs file '\(text)': \(byJobs.standardOutput)")
            XCTAssertFalse(byRun.standardOutput.contains("decision=retry") || byJobs.standardOutput.contains("decision=retry"),
                "never a retry on doubt")
        }
    }

    func test_aMissingFile_isAnError() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.run(["ci-retry", "--event", "pull_request", "--workflow-name", "CI", "--payload-attempt", "1",
            "--max-reruns", "3", "--run", "/nonexistent/run.json", "--jobs", "/nonexistent/jobs.json",
            "--annotations", "/nonexistent"])

        XCTAssertEqual(result.status, 2, "nothing to read: \(result.standardOutput)")
        XCTAssertEqual(result.standardOutput, "", "no decision line")
    }

    func test_aPullRequestWithoutTheListOfNewerRuns_isAnError() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.newer = nil

        let result = try sut.decide(inputs)

        XCTAssertEqual(result.status, 2, "the staleness cannot be checked: \(result.standardOutput)")
        XCTAssertFalse(result.standardOutput.contains("decision="), "no decision line")
    }

    func test_wrongUsage_isStatusTwo() throws {
        let sut = try makeCIRetrySUT()
        let cases: [(String, [String])] = [
            ("no arguments", ["ci-retry"]),
            ("an unknown option", ["ci-retry", "--nonsense"]),
            ("a limit that is not a number", ["ci-retry", "--max-reruns", "many"]),
            ("a payload attempt of zero", ["ci-retry", "--payload-attempt", "0"])
        ]

        for (name, arguments) in cases {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 2, "\(name): \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(name): nothing on standard output")
        }
    }

    func test_outsideDevkit_isStatusTwo() throws {
        let sut = try makeCIRetrySUT()
        let script = EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/ci-retry.py")

        let result = try sut.fixture.capture("/usr/bin/env", ["python3", script.path], in: sut.repository,
            environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 2, "run it as 'devkit ci-retry': \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("devkit ci-retry"), "the message says how: \(result.standardError)")
    }
}
