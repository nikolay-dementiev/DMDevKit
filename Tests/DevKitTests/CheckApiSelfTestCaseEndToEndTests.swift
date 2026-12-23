import XCTest
import Foundation

/// `check-api --self-test <case>` runs the one case of that name, whether it is a file of the normalizer folder or a case
/// that the script itself holds. The name must be exact and unique: a name that no case has, or that two cases have, is
/// status 2, so a renamed case can never let a mutant test pass or fail for the wrong reason.
final class CheckApiSelfTestCaseEndToEndTests: XCTestCase {
    private static let cases = [
        "attribute-moved-to-another-declaration.different", "unreadable-input", "invalid-utf8", "output-encoding",
        "delta-type-added", "since-added-names-an-enum-case", "since-ref-without-a-baseline"
    ]

    func test_selfTest_withTheNameOfACase_runsThatCaseAlone() throws {
        let sut = try makeSUT()

        for name in Self.cases {
            let result = try sut.runSelfTest([name])

            XCTAssertEqual(result.status, 0, "'\(name)' holds alone: \(result.standardError.prefix(300))")
            XCTAssertEqual(result.standardOutput.split(separator: "\n").map(String.init), ["check-api: ok   \(name)"],
                "'\(name)' is the only case that ran: \(result.standardOutput.prefix(300))")
        }
    }

    func test_selfTest_withANameThatNoCaseHasOrOnlyTheStartOfOne_isStatusTwoAndSaysSo() throws {
        let sut = try makeSUT()

        for name in ["a case that does not exist", "DELTA-TYPE-ADDED", "delta-type", "attribute-moved-to-another-declaration"] {
            let result = try sut.runSelfTest([name])

            XCTAssertEqual(result.status, 2, "'\(name)' is no case: \(result.standardError.prefix(300))")
            XCTAssertTrue(result.standardError.contains("check-api: self-test: no case named '\(name)'"),
                "'\(name)' is named: \(result.standardError.prefix(300))")
            XCTAssertFalse(result.standardOutput.contains("check-api: ok"), "'\(name)': no case ran")
        }
    }

    func test_selfTest_withTwoNames_isStatusTwoWithTheUsage() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest(["delta-type-added", "another"])

        XCTAssertEqual(result.status, 2, "one case at a time: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("usage: devkit check-api --self-test [<case name>]"),
            "the message names the form: \(result.standardError.prefix(300))")
    }

    func test_selfTest_whenTwoCasesHaveOneName_isStatusTwoAndNamesTheDouble() throws {
        let sut = try makeSUT()
        let line = "    expect_delta delta-type-added 3 added \"$FIRST\" \"$FIRST$SECOND\"\n"
        let original = try String(contentsOf: sut.script, encoding: .utf8)
        guard original.components(separatedBy: line).count - 1 == 1 else {
            XCTFail("the case line is in the script exactly once")
            return
        }
        try sut.rewrite(original.replacingOccurrences(of: line, with: line + line))

        for name in ["delta-type-added", "unreadable-input"] {
            let result = try sut.runSelfTest([name])

            XCTAssertEqual(result.status, 2,
                "'\(name)': a double name never runs one of them: \(result.standardError.prefix(300))")
            XCTAssertTrue(result.standardError.contains("check-api: self-test: two cases are named 'delta-type-added'"),
                "'\(name)': the double is named: \(result.standardError.prefix(300))")
        }
    }

    func test_selfTest_whenAFileOfTheNormalizerFolderHasTheNameOfAnotherCase_isStatusTwoAndNamesTheDouble() throws {
        let sut = try makeSUT()
        let folder = sut.moved.appendingPathComponent("Fixtures/API/normalizer")
        try FileManager.default.copyItem(
            at: folder.appendingPathComponent("attribute-moved-to-another-declaration.different.txt"),
            to: folder.appendingPathComponent("unreadable-input.txt"))

        let result = try sut.runSelfTest(["delta-type-added"])

        XCTAssertEqual(result.status, 2, "a file and a case with one name: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-api: self-test: two cases are named 'unreadable-input'"),
            "the double is named: \(result.standardError.prefix(300))")
    }

    // MARK: - Helpers

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let moved: URL
        var script: URL { moved.appendingPathComponent("Scripts/check-api.sh") }

        /// An atomic write may drop the execute bit, and the self-test runs the script itself for its scenarios of --since.
        func rewrite(_ text: String) throws {
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        }

        func runSelfTest(_ names: [String]) throws -> Captured {
            var environment = fixture.shimmedEnvironment()
            environment["DEVKIT_REPO_ROOT"] = EndToEndFixture.realPath(repository)
            environment["DEVKIT_RESOURCES"] = moved.path
            environment["DEVKIT_WORK"] = EndToEndFixture.realPath(repository) + "/.build/devkit"
            return try fixture.capture("/bin/bash", [script.path, "--self-test"] + names, in: repository,
                environment: environment)
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let moved = fixture.directory.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self), to: moved)
        return SUT(fixture: fixture, repository: try fixture.makeRepository(), moved: moved)
    }
}
