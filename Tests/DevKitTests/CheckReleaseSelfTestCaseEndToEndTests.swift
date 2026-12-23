import XCTest
import Foundation

/// `check-release --self-test <case>` runs the one case of that name. The name must be exact and unique: a name that no case
/// has, or that two cases have, is status 2, so a renamed case can never let a mutant test pass or fail for the wrong reason.
final class CheckReleaseSelfTestCaseEndToEndTests: XCTestCase {
    private static let caseName = "an additive release passes with the reminder"

    func test_selfTest_withTheNameOfACase_runsThatCaseAlone() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest([Self.caseName])

        let ok = result.standardOutput.split(separator: "\n").filter { $0.hasPrefix("check-release: self-test ok ") }
        XCTAssertEqual(result.status, 0, "the case holds: \(result.standardError.prefix(300))")
        XCTAssertEqual(ok, ["check-release: self-test ok   \(Self.caseName)"], "only the named case ran")
        XCTAssertTrue(result.standardOutput.contains("self-test: 1 cases of the decisions of this script, all ok."),
            "the summary counts the one case: \(result.standardOutput.suffix(200))")
    }

    func test_selfTest_withANameThatNoCaseHas_isStatusTwoAndSaysSo() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest(["a case that does not exist"])

        XCTAssertEqual(result.status, 2, "a name without a case is a mistake of the caller: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-release: self-test: no case named 'a case that does not exist'"),
            "the message names it: \(result.standardError.prefix(300))")
        XCTAssertFalse(result.standardOutput.contains("self-test ok"), "no case ran")
    }

    func test_selfTest_withAnEmptyName_isStatusTwoAndNeverTheFullRun() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest([""])

        XCTAssertEqual(result.status, 2, "an empty name is no case: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-release: self-test: no case named ''"),
            "the message names it: \(result.standardError.prefix(300))")
        XCTAssertFalse(result.standardOutput.contains("self-test ok"), "no case ran")
    }

    func test_selfTest_withTheNameInAnotherLetterCase_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest([Self.caseName.uppercased()])

        XCTAssertEqual(result.status, 2, "the name is exact: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-release: self-test: no case named"),
            "the message says no case has the name: \(result.standardError.prefix(300))")
    }

    func test_selfTest_withTheStartOfAName_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest(["an additive release"])

        XCTAssertEqual(result.status, 2, "a prefix of a name is no name: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-release: self-test: no case named 'an additive release'"),
            "the message names it: \(result.standardError.prefix(300))")
        XCTAssertFalse(result.standardOutput.contains("self-test ok"), "no case ran")
    }

    func test_selfTest_withTwoNames_isStatusTwoWithTheUsage() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest([Self.caseName, "another"])

        XCTAssertEqual(result.status, 2, "one case at a time: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("usage: devkit check-release --self-test [<case name>]"),
            "the message names the form: \(result.standardError.prefix(300))")
    }

    func test_selfTest_whenTwoCasesHaveOneName_isStatusTwoAndNamesTheDouble() throws {
        let sut = try makeSUT()
        let line = "    run_case \"\(Self.caseName)\" 0 \"lines were added to the interface\" new=added\n"
        let original = try String(contentsOf: sut.script, encoding: .utf8)
        guard original.components(separatedBy: line).count - 1 == 1 else {
            XCTFail("the case line is in the script exactly once")
            return
        }
        try sut.rewrite(original.replacingOccurrences(of: line, with: line + line))

        for arguments in [[Self.caseName], ["the reminder is no annotation outside GitHub Actions"]] {
            let result = try sut.runSelfTest(arguments)

            XCTAssertEqual(result.status, 2,
                "\(arguments): a double name never runs one of them: \(result.standardError.prefix(300))")
            XCTAssertTrue(result.standardError.contains("check-release: self-test: two cases are named '\(Self.caseName)'"),
                "\(arguments): the double is named: \(result.standardError.prefix(300))")
        }
    }

    // MARK: - Helpers

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let moved: URL
        var script: URL { moved.appendingPathComponent("Scripts/check-release.sh") }

        /// An atomic write may drop the execute bit, and the self-test copies the script for its scenarios.
        func rewrite(_ text: String) throws {
            try text.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        }

        func runSelfTest(_ names: [String]) throws -> Captured {
            var environment = fixture.shimmedEnvironment()
            let root = EndToEndFixture.realPath(repository)
            environment["DEVKIT_REPO_ROOT"] = root
            environment["DEVKIT_RESOURCES"] = moved.path
            environment["DEVKIT_CONF"] = root + "/devkit.conf"
            environment["DEVKIT_WORK"] = root + "/.build/devkit"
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
