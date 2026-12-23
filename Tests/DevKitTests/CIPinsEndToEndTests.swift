import XCTest
import Foundation

/// `devkit ci-changes --check-pins`: every call of a reusable workflow of DMDevKit in a workflow file names one of the two
/// workflows and is pinned to a commit of 40 lowercase hexadecimal characters, so that what runs is what was reviewed.
final class CIPinsEndToEndTests: XCTestCase {
    private static let sha = String(repeating: "ab12", count: 10)
    private static let base = "nikolay-dementiev/DMDevKit/.github/workflows"

    func test_aRetryCallAndATagCall_bothPinned_hold() throws {
        let sut = try makeSUT(workflow: Self.release(pin: Self.sha))

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 0, "both calls are pinned: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("2 calls"), "the answer counts the calls, got \(result.standardOutput)")
    }

    func test_aCommentAfterThePin_isAllowed() throws {
        let sut = try makeSUT(workflow: Self.release(pin: Self.sha + " # 1.3.0"))

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 0, "a comment is not part of the pin: \(result.standardError)")
    }

    func test_otherActionsAndCommentedCalls_areNotLookedAt() throws {
        let workflow = Self.release(pin: Self.sha) + "      - uses: actions/checkout@v7\n" +
            "    # uses: \(Self.base)/ci-retry.yml@main\n"
        let sut = try makeSUT(workflow: workflow)

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 0, "only calls of DMDevKit that are not comments count: \(result.standardError)")
    }

    func test_aPinThatIsNotFortyLowercaseHexCharacters_isAFaultThatNamesTheLine() throws {
        for pin in ["main", "1.3.0", String(Self.sha.dropLast()), Self.sha + "a", Self.sha.uppercased(), ""] {
            let sut = try makeSUT(workflow: Self.release(pin: pin))

            let result = try sut.run(["--check-pins", "release.yml"])

            XCTAssertEqual(result.status, 1, "'\(pin)' is no pin: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("tag-on-main.yml@\(pin)"),
                "the line is named, got \(result.standardError)")
        }
    }

    func test_aWorkflowOfDMDevKitThatIsNotACallee_isAFault() throws {
        let sut = try makeSUT(workflow: "jobs:\n  x:\n    uses: \(Self.base)/ci.yml@\(Self.sha)\n")

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 1, "only ci-retry.yml and tag-on-main.yml are callable: \(result.standardError)")
    }

    func test_aFileWithNoCallAtAll_isAFault() throws {
        let sut = try makeSUT(workflow: "jobs:\n  x:\n    uses: actions/checkout@v7\n")

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 1, "a file that calls no workflow is wrong: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("no call"), "the fault says so, got \(result.standardError)")
    }

    func test_oneBadCallAmongGoodOnes_isNamedAndTheGoodOnesAreNot() throws {
        let workflow = "jobs:\n  a:\n    uses: \(Self.base)/ci-retry.yml@\(Self.sha)\n" +
            "  b:\n    uses: \(Self.base)/tag-on-main.yml@main\n"
        let sut = try makeSUT(workflow: workflow)

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 1, "one bad call fails the file: \(result.standardError)")
        let faultLines = result.standardError.components(separatedBy: "\n").filter { $0.contains("ci-changes: release.yml:") }
        XCTAssertEqual(faultLines.count,
            1, "one fault for one bad call, got \(result.standardError)")
    }

    func test_aFileThatCannotBeRead_isStatusTwo() throws {
        let sut = try makeSUT(workflow: nil)

        let result = try sut.run(["--check-pins", "release.yml"])

        XCTAssertEqual(result.status, 2, "no file is not a pass: \(result.standardError)")
    }

    func test_noFile_isAUsageError() throws {
        let sut = try makeSUT(workflow: nil)

        let result = try sut.run(["--check-pins"])

        XCTAssertEqual(result.status, 2, "the file is needed: \(result.standardError)")
    }

    func test_aQuotedCall_orOneWithAnotherLetterCaseOfTheRepository_isStillJudged() throws {
        let unpinned = ["\"\(Self.base)/ci-retry.yml@main\"", "'\(Self.base)/ci-retry.yml@main'",
            "Nikolay-Dementiev/DMDevKit/.github/workflows/ci-retry.yml@main"]
        for call in unpinned {
            let sut = try makeSUT(workflow: Self.release(pin: Self.sha) + "  extra:\n    uses: \(call)\n")

            let result = try sut.run(["--check-pins", "release.yml"])

            XCTAssertEqual(result.status, 1, "'\(call)' is an unpinned call and is named: \(result.standardError)")
        }
    }

    // MARK: - Helpers

    /// The shape of a release workflow of a library: the check job needs the tag job, and another call.
    private static func release(pin: String) -> String {
        """
        name: Release
        jobs:
          tag-on-main:
            permissions:
              contents: read
            uses: \(base)/tag-on-main.yml@\(pin)
          retry:
            uses: \(base)/ci-retry.yml@\(sha)
          check:
            needs: tag-on-main
            runs-on: macos-26

        """
    }

    private func makeSUT(workflow: String?) throws -> CIChangesEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = CIChangesEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        try sut.write("devkit.conf", "DEVKIT_CONF_VERSION=1\n")
        if let workflow { try sut.write("release.yml", workflow) }
        return sut
    }
}
