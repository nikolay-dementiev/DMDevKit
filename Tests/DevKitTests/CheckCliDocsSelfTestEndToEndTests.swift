import XCTest
import Foundation

/// `check-cli-docs --self-test` proves the findings on repositories that it makes. Each mutant turns one finding off in a
/// copy of the command and expects the self-test of that copy to fail in the case that names it. A control with a
/// comment-only change shows that the copy runs like the original.
final class CheckCliDocsSelfTestEndToEndTests: XCTestCase {
    /// The full run of the set is the one of the control at the end.
    func test_aCaseRunsUnderDevkit_whateverDevkitConfHolds() throws {
        let sut = try makeSUT()
        // A devkit.conf of the repository that would be refused: the self-test brings its own repositories.
        try "BOGUS=1\n".write(to: sut.repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)

        let result = try sut.fixture.capture(sut.devkit.path, ["check-cli-docs", "--self-test", Self.caseName],
            in: sut.repository, environment: sut.fixture.shimmedEnvironment())

        XCTAssertEqual(result.status, 0, "the case passes: \(result.standardError.prefix(900))")
        XCTAssertEqual(result.standardOutput, "ok: \(Self.caseName)\ncheck-cli-docs: all 1 cases passed.\n", "the one case")
    }

    func test_selfTest_givenAnArgument_isRefused() throws {
        let sut = try makeSUT()

        for arguments in [["--self-test", "a case", "more"], ["--expect", "lint", "--self-test"]] {
            let result = try sut.fixture.capture(sut.runScript.path, ["check-cli-docs"] + arguments, in: sut.repository,
                environment: sut.fixture.shimmedEnvironment())

            XCTAssertEqual(result.status, 2, "\(arguments) is wrong usage: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("usage: devkit check-cli-docs"),
                "\(arguments) shows the usage: \(result.standardError)")
        }
    }

    func test_aSelfTestThatCannotPrepareARepository_isStatus2() throws {
        let sut = try makeSUT()
        try sut.fixture.writeShim(named: "git", body: """
            for argument in "$@"; do [ "$argument" != init ] || exit 1; done
            exec /usr/bin/git "$@"
            """)

        let result = try sut.runSelfTest()

        XCTAssertEqual(result.status, 2, "not a failed case: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("could not run to its end"), "the message: \(result.standardError)")
    }

    // MARK: - One case

    func test_selfTest_withTheNameOfACase_runsThatCaseAlone() throws {
        let sut = try makeSUT()

        let result = try sut.runSelfTest(caseName: Self.caseName)

        XCTAssertEqual(result.status, 0, "the case holds: \(result.standardError.prefix(300))")
        XCTAssertEqual(result.standardOutput.split(separator: "\n").map(String.init),
            ["ok: \(Self.caseName)", "check-cli-docs: all 1 cases passed."], "only the named case ran")
    }

    func test_selfTest_withANameNoCaseHasOrOnlyTheStartOfOne_isStatusTwoAndSaysSo() throws {
        let sut = try makeSUT()

        for name in ["a case that does not exist", Self.caseName.uppercased(), "a wrapper with no entry"] {
            let result = try sut.runSelfTest(caseName: name)

            XCTAssertEqual(result.status, 2, "'\(name)' is no case: \(result.standardError.prefix(300))")
            XCTAssertTrue(result.standardError.contains("check-cli-docs: no case named '\(name)'"),
                "'\(name)' is named: \(result.standardError.prefix(300))")
            XCTAssertFalse(result.standardOutput.contains("ok: "), "'\(name)': no case ran")
        }
    }

    func test_selfTest_whenTwoCasesHaveOneName_isStatusTwoAndNamesTheDouble() throws {
        let sut = try makeSUT()
        try sut.rewrite("    cases.append((short_timeout(",
            "    cases.append(cases[0][:1] + (\"\(Self.caseName)\",) + cases[0][2:])\n    cases.append((short_timeout(",
            in: "check-cli-docs-self-test.py")

        let result = try sut.runSelfTest(caseName: Self.caseName)

        XCTAssertEqual(result.status, 2, "a double name never runs one of them: \(result.standardError.prefix(300))")
        XCTAssertTrue(result.standardError.contains("check-cli-docs: two cases are named '\(Self.caseName)'"),
            "the double is named: \(result.standardError.prefix(300))")
    }

    // MARK: - Mutants

    func test_notAskingForEveryCommand_failsTheSelfTest() throws {
        try assertSelfTestFails("for command in expected if command not in seen]", "for command in [] if command]",
            failingCase: "a wrapper with no entry is named")
    }

    func test_acceptingAnyCommand_failsTheSelfTest() throws {
        try assertSelfTestFails("if command not in expected:", "if False:",
            failingCase: "an entry for another command is named")
    }

    func test_acceptingASecondEntry_failsTheSelfTest() throws {
        try assertSelfTestFails("elif command in seen:", "elif False:", failingCase: "a second entry is named")
    }

    func test_dismissingWhatIsWrongWithAnEntry_failsTheSelfTest() throws {
        try assertSelfTestFails("findings += check_entry(entry, tools)", "check_entry(entry, tools)",
            failingCase: "an sh block of three lines is named")
    }

    func test_acceptingAnySecondLine_failsTheSelfTest() throws {
        try assertSelfTestFails("or without != words[0]:", "or False:",
            failingCase: "a second line that differs by more than --json is named")
    }

    func test_acceptingTheJSONOfAnotherCommand_failsTheSelfTest() throws {
        try assertSelfTestFails("or value.get(\"command\") != command[1]:", "or False:",
            failingCase: "a json block of another command is named")
    }

    func test_acceptingAnUnknownExample_failsTheSelfTest() throws {
        try assertSelfTestFails("if (tool, name) not in known:", "if False:",
            failingCase: "an example of an unknown command is named")
    }

    func test_dismissingAnOpenCodeBlock_failsTheSelfTest() throws {
        try assertSelfTestFails("if open_block is not None:\n        findings.append(f\"README.md",
            "if False:\n        findings.append(f\"README.md", failingCase: "a code block that is not closed is named")
    }

    func test_dismissingAnOpenEntry_failsTheSelfTest() throws {
        try assertSelfTestFails("if entry is not None:\n        findings.append(", "if False:\n        findings.append(",
            failingCase: "an entry that is not closed is named")
    }

    func test_notAskingForTheLinks_failsTheSelfTest() throws {
        try assertSelfTestFails("for target in targets if not links(prose, target)]", "for target in [] if target]",
            failingCase: "a section without the link to the reference of DMDevKit is named")
    }

    func test_notAskingForTheHeadings_failsTheSelfTest() throws {
        try assertSelfTestFails("for name in headings if f\"### {name}\" not in present]", "for name in [] if name]",
            failingCase: "a name with no heading is named")
    }

    func test_checkingWhatHasNoMarkers_failsTheSelfTest() throws {
        try assertSelfTestFails("if [text for _, text in marks] != [BEGIN, END]:", "if not marks:",
            failingCase: "a second end marker is status 2")
    }

    func test_runningAMarkedLineWithOtherFirstWords_failsTheSelfTest() throws {
        try assertSelfTestFails("elif entry.words[:len(prefix)] != prefix:", "elif False:",
            failingCase: "a marked line with other first words is named, and nothing runs")
    }

    func test_dismissingAMarkOutsideAnEntry_failsTheSelfTest() throws {
        try assertSelfTestFails("local, catalog, root, bool(marks or left_open))", "local, catalog, root, False)",
            failingCase: "a mark outside an entry is named, and nothing runs")
    }

    func test_comparingNothing_failsTheSelfTest() throws {
        try assertSelfTestFails("if comparable(value) != comparable(entry.value):", "if False:",
            failingCase: "another JSON value is named")
    }

    func test_acceptingAFailingCatalog_failsTheSelfTest() throws {
        try assertSelfTestFails("if status != 0:", "if False:", failingCase: "a catalog command that fails is status 2")
    }

    func test_askingTheCatalogWithExpect_failsTheSelfTest() throws {
        try assertSelfTestFails("catalog = [] if options.expect else options.catalog_word",
            "catalog = options.catalog_word", failingCase: "--expect reads no catalog and runs nothing")
    }

    /// The control, and the one full run of this script in the test set.
    func test_aCopyChangedOnlyByAComment_stillPassesTheSelfTest() throws {
        let sut = try makeSUT()
        try sut.rewrite("import argparse\n", "# a comment that changes nothing\nimport argparse\n")

        let result = try sut.runSelfTest()

        XCTAssertEqual(result.status, 0, "the copy passes the self-test: \(result.standardError.prefix(900))")
        let lines = result.standardOutput.split(separator: "\n")
        let passed = lines.filter { $0.hasPrefix("ok: ") }.count
        XCTAssertEqual(lines.last.map(String.init), "check-cli-docs: all \(passed) cases passed.", "the last line")
        XCTAssertEqual(passed, Self.cases, "no case is lost")
    }

    // MARK: - Helpers

    private static let cases = 56
    private static let caseName = "a wrapper with no entry is named"

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        /// A copy of the resource folder, which a test can change.
        let resources: URL
        var runScript: URL { resources.appendingPathComponent("run.sh") }

        func runSelfTest(caseName: String? = nil) throws -> Captured {
            try fixture.capture(runScript.path, ["check-cli-docs", "--self-test"] + (caseName.map { [$0] } ?? []),
                in: repository, environment: fixture.shimmedEnvironment(),
                timeout: caseName == nil ? EndToEndFixture.fullSelfTestTimeout : 180)
        }

        func rewrite(
            _ old: String,
            _ new: String,
            in name: String = "check-cli-docs.py",
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let script = resources.appendingPathComponent("Scripts/lib/\(name)")
            let original = try String(contentsOf: script, encoding: .utf8)
            XCTAssertEqual(original.components(separatedBy: old).count, 2, "'\(old)' is in the script once",
                file: file, line: line)
            try original.replacingOccurrences(of: old, with: new).write(to: script, atomically: false, encoding: .utf8)
        }
    }

    private func assertSelfTestFails(
        _ old: String, _ new: String, failingCase: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let sut = try makeSUT()
        try sut.rewrite(old, new, file: file, line: line)

        let result = try sut.runSelfTest(caseName: failingCase)

        XCTAssertEqual(result.status, 1, "the self-test fails: \(result.standardError.prefix(300))", file: file, line: line)
        XCTAssertTrue(result.standardError.contains("FAIL: \(failingCase)\n"),
            "the case that names the finding fails: \(result.standardError.prefix(900))", file: file, line: line)
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let resources = directory.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self).resolvingSymlinksInPath(),
            to: resources)
        return SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            resources: resources
        )
    }
}
