import XCTest
import Foundation

/// `devkit check-cli-docs --expect`: the names are given, and each has an entry in the README and a heading in the
/// reference `Documentation/CLI.md`.
final class CheckCliDocsReferenceEndToEndTests: XCTestCase {
    func test_entriesAndHeadingsForEveryName_pass_withoutADevkitConf() throws {
        let sut = try makeSUT()

        let result = try sut.run(Self.expect)

        XCTAssertEqual(result.status, 0, "everything is documented: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "check-cli-docs: all 2 commands are documented.\n", "what was checked")
    }

    func test_aNameWithNoEntryAndNoHeading_isNamedForBoth() throws {
        let sut = try makeSUT()

        try assertFindings(sut, Self.expect + ["check-api"],
            ["README.md: no entry for 'devkit check-api'", "Documentation/CLI.md: no heading '### check-api'"])
    }

    func test_onlyALevelThreeHeadingOutsideACodeBlock_counts() throws {
        for changed in ["#### lint", "## lint", "### lint the sources", "```text\n### lint\n```"] {
            let sut = try makeSUT()
            try sut.write("Documentation/CLI.md", Self.page.replacingOccurrences(of: "### lint", with: changed))

            try assertFindings(sut, Self.expect, ["Documentation/CLI.md: no heading '### lint'"])
        }
    }

    func test_aReferenceThatIsNotThere_hasNoHeading() throws {
        let sut = try makeSUT()
        try FileManager.default.removeItem(at: sut.repository.appendingPathComponent("Documentation/CLI.md"))

        try assertFindings(sut, Self.expect,
            ["Documentation/CLI.md: no heading '### lint'", "Documentation/CLI.md: no heading '### count-tests'"])
    }

    func test_theSectionLinksTheReference_inOneOfItsForms() throws {
        for target in ["./Documentation/CLI.md", "Documentation/CLI.md#lint"] {
            let sut = try makeSUT()
            try sut.replaceInReadme("(Documentation/CLI.md)", "(\(target))")

            let result = try sut.run(Self.expect)

            XCTAssertEqual(result.status, 0, "\(target) links the reference: \(result.standardError)")
        }
        let sut = try makeSUT()
        try sut.replaceInReadme("(Documentation/CLI.md)", "(Documentation/Other.md)")

        try assertFindings(sut, Self.expect, ["README.md: the section does not link Documentation/CLI.md"])
    }

    func test_anExampleOfTheReference_thatNamesAnUnknownCommand_isRefused() throws {
        let sut = try makeSUT()
        let example = "\n```sh\ndevkit lint # devkit comment\nScripts/check-nothing.sh --x\n```\n"
        try sut.write("Documentation/CLI.md", Self.page + example)

        let result = try sut.run(Self.expect)

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Documentation/CLI.md line "), "the place: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("unknown command 'devkit check-nothing'"),
            "the command: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("devkit comment"), "a comment is no example: \(result.standardError)")
    }

    func test_aCodeBlockOfTheReferenceThatIsNotClosed_isRefused() throws {
        let sut = try makeSUT()
        try sut.write("Documentation/CLI.md", Self.page + "\n```sh\n")

        try assertFindings(sut, Self.expect, ["Documentation/CLI.md line ", "a code block is not closed"])
    }

    func test_aReferenceThatIsNotText_isStatus2() throws {
        let sut = try makeSUT()
        try Data([0xff, 0xfe, 0x0a]).write(to: sut.repository.appendingPathComponent("Documentation/CLI.md"))

        let result = try sut.run(Self.expect)

        XCTAssertEqual(result.status, 2, "the check cannot be made: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("CLI.md cannot be read"), "the file is named: \(result.standardError)")
    }

    // MARK: - Fixtures

    private static let expect = ["--expect", "lint", "count-tests"]
    private static let readme = CheckCliDocsEndToEndTests.readme.replacingOccurrences(
        of: "[reference of DMDevKit](\(CheckCliDocsEndToEndTests.reference)#lint)",
        with: "[reference](Documentation/CLI.md)")
    private static let page = """
        # Command reference

        ### lint

        ```sh
        devkit lint
        ```

        ### count-tests

        ```sh
        swift run --package-path Tools devkit count-tests out.xcresult 'Tests/*.swift'
        ```

        """

    // MARK: - Helpers

    private func assertFindings(
        _ sut: CheckCliDocsEndToEndTests.SUT, _ arguments: [String], _ findings: [String],
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let result = try sut.run(arguments)

        XCTAssertEqual(result.status, 1, "a finding is status 1: \(result.standardError)", file: file, line: line)
        for finding in findings {
            XCTAssertTrue(result.standardError.contains(finding), "'\(finding)' is named: \(result.standardError)",
                file: file, line: line)
        }
    }

    private func makeSUT() throws -> CheckCliDocsEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = CheckCliDocsEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        try sut.write("README.md", Self.readme)
        try sut.write("Documentation/CLI.md", Self.page)
        return sut
    }
}
