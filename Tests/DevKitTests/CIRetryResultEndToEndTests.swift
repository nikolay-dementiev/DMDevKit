import XCTest
import Foundation

/// The summary file and the result object of `devkit ci-retry`.
final class CIRetryResultEndToEndTests: XCTestCase {
    func test_theSummaryOfARetry_hasTheJobTable_andTheSentenceAboutTheNextAttempt() throws {
        let sut = try makeCIRetrySUT()
        let summary = sut.summaryFile()

        let result = try sut.decide(.lostAttempt1, extra: ["--summary", summary.path])

        XCTAssertEqual(result.status, 0, "\(result.standardError)")
        let text = try String(contentsOf: summary, encoding: .utf8)
        XCTAssertTrue(text.contains("| consumer | cancelled | 0 |"), "a row for a lost job with its steps: \(text)")
        XCTAssertTrue(text.contains("| watchos (watchOS 26.5) | success | 11 |"), "a row for a green job: \(text)")
        XCTAssertTrue(text.contains("The failed jobs can be started again as attempt 2."),
            "the summary says what was decided, not what happened: \(text)")
        XCTAssertFalse(text.contains("started for attempt") || text.contains("were started"),
            "a decision is not a start: \(text)")
    }

    func test_theSummaryOfAHandsOff_hasTheReason_andNoSentenceAboutARerun() throws {
        let sut = try makeCIRetrySUT()
        let summary = sut.summaryFile()

        _ = try sut.decide(.realFailure, extra: ["--summary", summary.path])

        let text = try String(contentsOf: summary, encoding: .utf8)
        XCTAssertTrue(text.contains("real-failure"), "the reason is in the summary: \(text)")
        XCTAssertFalse(text.contains("can be started again"), "nothing can be rerun: \(text)")
    }

    func test_underDevkitJSON_theResultObjectDescribesTheDecision() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.decide(.lostAttempt1, json: true)

        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(document as? [String: Any], "one JSON document: \(result.standardOutput)")
        let object = try XCTUnwrap(envelope["result"] as? [String: Any], "the result: \(result.standardOutput)")
        XCTAssertEqual(envelope["status"] as? String, "ok", "a decision is ok")
        XCTAssertEqual(object["decision"] as? String, "retry", "the decision")
        XCTAssertEqual(object["reason"] as? String, "lost-machine", "the reason")
        XCTAssertEqual(object["attempt"] as? Int, 1, "the attempt that was judged")
        let jobs = try XCTUnwrap(object["jobs"] as? [[String: Any]], "the jobs")
        XCTAssertEqual(jobs.count, 11, "every job of the attempt")
        let lost = jobs.filter { ($0["verdict"] as? String) == "lost" }.compactMap { $0["name"] as? String }
        XCTAssertEqual(Set(lost), ["consumer", "test (iOS 26.5)", "lint"], "the three lost jobs are marked")
    }

    func test_anIncompleteAnswerUnderJSON_isAnErrorEnvelope() throws {
        let sut = try makeCIRetrySUT()
        var inputs = CIRetrySUT.Inputs.lostAttempt1
        inputs.annotations = [:]

        let result = try sut.decide(inputs, json: true)

        XCTAssertEqual(result.status, 2, "\(result.standardOutput)")
        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(document as? [String: Any], "one JSON document: \(result.standardOutput)")
        XCTAssertEqual(envelope["status"] as? String, "usage", "exit 2 is the status usage, not a decision")
        let error = try XCTUnwrap(envelope["error"] as? [String: Any], "the error of the command: \(result.standardOutput)")
        XCTAssertEqual(error["kind"] as? String, "environment", "the answer of the API is the environment, not the call")
        XCTAssertTrue(envelope["result"] is NSNull, "no decision object for an answer that cannot be read")
    }

    func test_theSelfTest_passes() throws {
        let sut = try makeCIRetrySUT()

        let result = try sut.run(["ci-retry", "--self-test"])

        XCTAssertEqual(result.status, 0, "\(result.standardError)")
        XCTAssertTrue(result.standardOutput.hasPrefix("ci-retry: self-test passed"), "got \(result.standardOutput)")
    }
}
