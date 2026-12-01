import XCTest
import Foundation

/// `devkit check-cli-docs`: the "command line" section of a README lists every command a repository runs, each with an
/// example. Each test changes one thing in a repository that passes.
final class CheckCliDocsEndToEndTests: XCTestCase {
    func test_aSectionThatListsEveryWrapper_passes() throws {
        let sut = try makeSUT()

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "the section matches WRAPPERS: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "check-cli-docs: all 2 commands are documented.\n", "what was checked")
    }

    func test_aWrapperWithNoEntry_isListedAsMissing() throws {
        let sut = try makeSUT()
        try sut.write("devkit.conf", Self.conf(wrappers: "lint.sh count-tests.sh check-api.sh"))

        try assertFindings(sut, ["README.md: no entry for 'devkit check-api'"])
    }

    func test_anEntryRenamedToACommandThatIsNotListed_isStale_andTheRealOneIsMissing() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("Scripts/lint.sh\n", "Scripts/linted.sh\n")

        try assertFindings(sut, ["'devkit linted' is not an expected command", "no entry for 'devkit lint'"])
    }

    func test_twoEntriesForOneCommand_areRefused() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.sectionEnd, Self.lintEntry + Self.sectionEnd)

        try assertFindings(sut, ["a second entry for 'devkit lint'"])
    }

    func test_aJSONBlockThatDoesNotParse_orNamesAnotherCommand_isRefused() throws {
        let cases = [
            (#""command": "count-tests","#, #""command": "count-tests""#, "its json block is not one JSON value"),
            (#""command": "count-tests""#, #""command": "lint""#, "the command of its json block is not 'count-tests'"),
            (#"{"schema": 1, "command": "count-tests", "result": null}"#, "[1]",
                "the command of its json block is not 'count-tests'")
        ]

        for (old, new, message) in cases {
            let sut = try makeSUT()
            try sut.replaceInReadme(old, new)

            try assertFindings(sut, [message])
        }
    }

    func test_aSecondLineThatIsNotTheFirstWithJSONAddedOnce_isRefused() throws {
        let line = "devkit count-tests --json --label unit"
        for changed in ["devkit count-tests --json --label other", "devkit count-tests --label unit",
            "devkit count-tests --json --json --label unit", "devkit count-tests --json --label unit --extra"] {
            let sut = try makeSUT()
            try sut.replaceInReadme(line, changed)

            try assertFindings(sut, ["its second line is not the first with --json added once"])
        }
    }

    func test_anEntryThatBreaksTheShapeOfItsBlocks_isRefused() throws {
        let json = "```json\n" + #"{"schema": 1, "command": "count-tests", "result": null}"# + "\n```\n"
        let twoLines = "has two sh lines and no json block after them"
        let cases = [
            (json, "", twoLines),
            (json, json + "\n```text\nmore\n```\n", twoLines),
            ("Scripts/lint.sh\n```\n", "Scripts/lint.sh\n```\n\n```json\n{\"command\": \"lint\"}\n```\n",
                "has one sh line and another block"),
            ("```sh\nScripts/lint.sh\n```\n", "", "has no sh block first"),
            ("```sh\nScripts/lint.sh\n```\n", "```bash\nScripts/lint.sh\n```\n", "has no sh block first"),
            ("Scripts/lint.sh\n", "Scripts/lint.sh\nScripts/lint.sh --json\nScripts/lint.sh -x\n",
                "its sh block has 3 lines"),
            ("Scripts/lint.sh\n", "make lint\n", "names no command"),
            ("Scripts/lint.sh\n", "Scripts/lint.sh 'open\n", "cannot be read as words")
        ]

        for (old, new, message) in cases {
            let sut = try makeSUT()
            try sut.replaceInReadme(old, new)

            try assertFindings(sut, [message])
        }
    }

    func test_anExampleOutsideAnEntry_thatNamesAnUnknownCommand_isRefused() throws {
        let sut = try makeSUT()
        let example = "```sh\ndevkit --help --json\nswift run --package-path Tools devkit \\\n  nothing --flag\n```\n"
        try sut.replaceInReadme(Self.sectionEnd, example + Self.sectionEnd)

        try assertFindings(sut, ["the example names an unknown command 'devkit nothing'"])
    }

    func test_anUnknownCommandInsideAnEntry_isRefused() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("Scripts/lint.sh\n", "Scripts/lint.sh && devkit nothing\n")

        try assertFindings(sut, ["the example names an unknown command 'devkit nothing'"])
    }

    func test_aCommandBesideTheMarksOfTheShell_isReadWithoutThem() throws {
        let sut = try makeSUT()
        let example = "```sh\ndevkit lint; X=$(devkit nothing)\nScripts/no-such.sh; devkit --help > list.txt\n```\n"
        try sut.replaceInReadme(Self.sectionEnd, example + Self.sectionEnd)

        let result = try sut.run()

        let findings = result.standardError.split(separator: "\n").map(String.init).sorted()
        XCTAssertEqual(result.status, 1, "two findings: \(result.standardError)")
        XCTAssertEqual(findings.count, 2, "lint and --help hold: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("unknown command 'devkit nothing'"), "inside a substitution")
        XCTAssertTrue(result.standardError.contains("unknown command 'devkit no-such'"), "before a semicolon")
    }

    func test_aLineThatStartsWithInlineCode_opensNoCodeBlock() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.sectionEnd, "```devkit lint``` runs it.\n" + Self.sectionEnd)

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "the markers behind the line are read: \(result.standardError)")
    }

    func test_aCommentHidesALinkOfItsLine_andOneOverSeveralLinesIsAFinding() throws {
        let unlinked = try makeSUT()
        try unlinked.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        try unlinked.replaceInReadme(Self.sectionEnd, "<!-- [old](\(Self.reference)) -->\n" + Self.sectionEnd)
        let around = try makeSUT()
        try around.replaceInReadme(Self.lintEntry, "<!--\n" + Self.lintEntry + "-->\n")

        try assertFindings(unlinked, ["the section does not link " + Self.reference])
        try assertFindings(around, ["a comment must end on its line"])
    }

    /// Apart from links, a line is read as it stands, a comment of it included.
    func test_aCommentOnItsLine_staysPartOfThatLine() throws {
        let ended = try makeSUT()
        try ended.replaceInReadme(Self.lintEntry,
            Self.lintEntry.replacingOccurrences(of: "</details>", with: "<!-- </details> -->"))
        let heading = try makeSUT()
        try heading.replaceInReadme(Self.reference, "Documentation/CLI.md")
        try heading.write("Documentation/CLI.md", "### lint\n\n### count-tests <!-- note -->\n")

        let entry = try ended.run()
        let result = try heading.run(["--expect", "lint", "count-tests"])

        XCTAssertEqual(entry.status, 0, "the tag ends the entry: \(entry.standardError)")
        XCTAssertTrue(result.standardError.contains("no heading '### count-tests'"),
            "a heading with a comment behind it: \(result.standardError)")
    }

    func test_aFinding_carriesNoCommandOfTheRunner() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.sectionEnd, "```sh\ndevkit '##[error]x'\n```\n" + Self.sectionEnd)

        let result = try sut.run()

        XCTAssertTrue(result.standardError.contains("unknown command 'devkit ## [error]x'"),
            "the two marks are parted: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("##["), "the runner finds no command: \(result.standardError)")
    }

    func test_withoutAPython3ThatRuns_isStatus2() throws {
        let sut = try makeSUT()
        try sut.fixture.writeShim(named: "python3", body: "exit 1\n")

        for arguments in [[], ["--self-test"]] {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 2, "\(arguments): not a finding: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("python3"), "\(arguments): why: \(result.standardError)")
        }
    }

    func test_aSectionWithoutTheLinkToTheReference_isRefused() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")

        try assertFindings(sut, ["the section does not link " + Self.reference])
    }

    func test_whatIsNotClosed_isRefused() throws {
        let cases = [
            ("</details>\n" + Self.sectionEnd, Self.sectionEnd, "<details> is not closed"),
            ("<details>\n<summary><code>devkit lint", "<details>\n<details>\n<summary><code>devkit lint",
                "<details> inside an entry"),
            (Self.sectionEnd, "</details>\n" + Self.sectionEnd, "</details> without an entry"),
            (Self.sectionEnd, Self.sectionEnd + "```sh\n", "a code block is not closed")
        ]

        for (old, new, message) in cases {
            let sut = try makeSUT()
            try sut.replaceInReadme(old, new)

            try assertFindings(sut, [message])
        }
    }

    func test_markersInACodeBlock_areText() throws {
        let sut = try makeSUT()
        try sut.write("README.md", "````markdown\n<!-- cli:begin -->\n```sh\n```\n````\n\n" + Self.readme)

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "only the real markers count: \(result.standardError)")
    }

    func test_whatCannotBeChecked_isStatus2() throws {
        let cases = [
            Unchecked("README.md", nil, "README.md"),
            Unchecked("README.md", "# Lib\n", "<!-- cli:begin -->"),
            Unchecked("README.md", Self.readme + Self.sectionEnd, "<!-- cli:end -->"),
            Unchecked("README.md", Self.sectionEnd + "<!-- cli:begin -->\n", "<!-- cli:begin -->"),
            Unchecked("devkit.conf", nil, "WRAPPERS"),
            Unchecked("devkit.conf", "DEVKIT_CONF_VERSION=1\n", "WRAPPERS"),
            Unchecked("devkit.conf", Self.conf(wrappers: "lint"), "WRAPPERS entry 'lint'"),
            Unchecked("devkit.conf", Self.conf(wrappers: "other.sh"), "no command 'other'"),
            Unchecked("devkit.conf", "DEVKIT_CONF_VERSION=1\nBOGUS=1\n", "BOGUS")
        ]

        for item in cases {
            let sut = try makeSUT()
            if let content = item.content {
                try sut.write(item.file, content)
            } else {
                try FileManager.default.removeItem(at: sut.repository.appendingPathComponent(item.file))
            }

            let result = try sut.run()

            XCTAssertEqual(result.status, 2, "\(item.file) \(item.named): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(item.named),
                "the message names '\(item.named)': \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(item.named): no verdict")
        }
    }

    func test_aWrongUsage_isStatus2() throws {
        let sut = try makeSUT()

        for arguments in [["--bogus"], ["lint"], ["--expect"], ["--expect", "lint", "--bogus"], ["--expect", ""]] {
            let result = try sut.run(arguments)

            XCTAssertEqual(result.status, 2, "\(arguments): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("usage: devkit check-cli-docs"),
                "\(arguments) is refused as usage: \(result.standardError)")
        }
    }

    // MARK: - Fixtures

    static let reference = "https://github.com/nikolay-dementiev/DMDevKit/blob/main/Documentation/CLI.md"
    static let sectionEnd = "<!-- cli:end -->\n"
    static let lintEntry = """
        <details>
        <summary><code>devkit lint</code>: lints the repository</summary>

        ```sh
        Scripts/lint.sh
        ```

        </details>

        """
    static let readme = """
        # Lib

        ## Command line

        <!-- cli:begin -->
        > [!TIP]
        > Every option is in the [reference of DMDevKit](\(reference)#lint).

        \(lintEntry)<details>
        <summary><code>devkit count-tests</code></summary>

        ```sh
        swift run --package-path Tools devkit count-tests --label unit out.xcresult 'Tests/*.swift'
        swift run --package-path Tools devkit count-tests --json --label unit out.xcresult 'Tests/*.swift'
        ```

        ```json
        {"schema": 1, "command": "count-tests", "result": null}
        ```

        </details>
        <!-- cli:end -->

        """

    static func conf(wrappers: String) -> String {
        "DEVKIT_CONF_VERSION=1\nWRAPPERS=(\(wrappers))\n"
    }

    func test_aConfWithACommandThatFails_isStatus2_andNotAPass() throws {
        for body in ["false\n", ". \"$DEVKIT_REPO_ROOT/more.conf\"\ntrue\n", "exit 0\n"] {
            let sut = try makeSUT()
            try sut.write("devkit.conf", Self.conf(wrappers: "lint.sh") + body)

            let result = try sut.run()

            XCTAssertEqual(result.status, 2, "\(body): \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(body): no verdict")
            XCTAssertTrue(result.standardError.contains("devkit.conf did not load"),
                "\(body): the message names the file: \(result.standardError)")
        }
    }

    // MARK: - Helpers

    /// A repository that cannot be checked: one file replaced, or removed when there is no content.
    private struct Unchecked {
        let file: String
        let content: String?
        let named: String

        init(_ file: String, _ content: String?, _ named: String) {
            self.file = file
            self.content = content
            self.named = named
        }
    }

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(_ arguments: [String] = []) throws -> Captured {
            try fixture.capture(devkit.path, ["check-cli-docs"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment(), timeout: 60)
        }

        func write(_ path: String, _ content: String) throws {
            let file = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: file, atomically: true, encoding: .utf8)
        }

        func replaceInReadme(_ old: String, _ new: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let readme = repository.appendingPathComponent("README.md")
            let original = try String(contentsOf: readme, encoding: .utf8)
            let range = try XCTUnwrap(original.range(of: old), "'\(old)' is in the README", file: file, line: line)
            try original.replacingCharacters(in: range, with: new).write(to: readme, atomically: true, encoding: .utf8)
        }
    }

    private func assertFindings(
        _ sut: SUT, _ findings: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding is status 1: \(result.standardError)", file: file, line: line)
        for finding in findings {
            XCTAssertTrue(result.standardError.contains(finding), "'\(finding)' is named: \(result.standardError)",
                file: file, line: line)
        }
        XCTAssertEqual(result.standardOutput, "", "no pass is reported", file: file, line: line)
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        try sut.write("devkit.conf", Self.conf(wrappers: "lint.sh count-tests.sh"))
        try sut.write("README.md", Self.readme)
        return sut
    }
}
