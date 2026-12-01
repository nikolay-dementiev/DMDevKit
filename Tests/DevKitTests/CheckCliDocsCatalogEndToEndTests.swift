import XCTest
import Foundation

/// `devkit check-cli-docs` in a library with a command line tool of its own: `CLI_CATALOG` names its commands, and an
/// entry marked `cli:run` is run to compare its JSON. The tool here is a shell script that records each call.
final class CheckCliDocsCatalogEndToEndTests: XCTestCase {
    func test_theCommandsOfTheCatalog_areDocumented_andAMarkedExampleIsRun() throws {
        let sut = try makeSUT()

        let result = try sut.base.run()

        XCTAssertEqual(result.status, 0, "only the version of the tool differs: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "check-cli-docs: all 3 commands are documented.\n", "both lists")
        XCTAssertEqual(sut.calls(), ["[--help][--json]", "[--json][run][a b; echo no]"],
            "the catalog, then the second line, split into words without a shell")
    }

    func test_anEntryWithoutTheMark_isNotRun() throws {
        let sut = try makeSUT()
        try sut.base.replaceInReadme("<!-- cli:run -->\n", "")

        let result = try sut.base.run()

        XCTAssertEqual(result.status, 0, "nothing to compare: \(result.standardError)")
        XCTAssertEqual(sut.calls(), ["[--help][--json]"], "only the catalog is asked")
    }

    func test_anotherJSONValue_isAFinding() throws {
        for (old, new) in [(#""count": 1"#, #""count": 2"#), (#""flag": true"#, #""flag": 1"#),
            (#""name": "mytool", "#, ""), (#", "flag": true"#, "")] {
            let sut = try makeSUT()
            try sut.base.replaceInReadme(old, new)

            try assertFindings(sut, ["'mytool run': its second line prints another JSON value than its json block"])
        }
    }

    func test_aMarkBehindAnOpenerInTheText_isStillRead() throws {
        let sut = try makeSUT()
        try sut.base.replaceInReadme("<!-- cli:run -->\n", "Shows how a <!-- is printed.\n<!-- cli:run -->\n")
        try sut.base.write("Tools/out.json", "{}")

        try assertFindings(sut, ["'mytool run': its second line prints another JSON value than its json block"])
        XCTAssertEqual(sut.calls().count, 2, "the marked line is run")
    }

    func test_aScriptPathAmongTheArgumentsOfALocalCommand_isNoCommand() throws {
        let sut = try makeSUT()
        for words in ["mytool run", "mytool --json run"] {
            try sut.base.replaceInReadme("sh Tools/tool.sh \(words) 'a b; echo no'",
                "sh Tools/tool.sh \(words) Scripts/build.sh")
        }

        let result = try sut.base.run()

        XCTAssertEqual(result.status, 0, "build is no command of devkit here: \(result.standardError)")
    }

    func test_aLineThatPrintsNoJSON_isAFinding_withItsStatus() throws {
        let sut = try makeSUT()
        try sut.base.write("Tools/out.json", "broken")

        try assertFindings(sut, ["'mytool run': its second line printed no JSON value (status 0)"])
    }

    func test_aCommandOfTheCatalog_needsAnEntryAndAHeading() throws {
        let sut = try makeSUT()
        try sut.base.write("Tools/catalog.json", Self.catalog(["run", "extra"]))

        try assertFindings(sut, ["README.md: no entry for 'mytool extra'",
            "Documentation/CLI.md: no heading '### mytool extra'"])
    }

    func test_anExampleThatNamesAnUnknownCommandOfTheLocalCLI_isRefused() throws {
        let sut = try makeSUT()
        try sut.base.write("Documentation/CLI.md", "### mytool run\n\n```sh\nsh Tools/tool.sh mytool walk\n```\n")

        try assertFindings(sut, ["the example names an unknown command 'mytool walk'"])
    }

    func test_theSection_linksTheLocalReferenceToo() throws {
        let sut = try makeSUT()
        try sut.base.replaceInReadme("(Documentation/CLI.md)", "(Other.md)")

        try assertFindings(sut, ["README.md: the section does not link Documentation/CLI.md"])
    }

    func test_aMarkedLineThatDoesNotStartWithTheWordsOfTheCatalog_runsNothing() throws {
        let sut = try makeSUT()
        try sut.base.replaceInReadme("sh Tools/tool.sh mytool run", "sh Tools/other.sh mytool run")
        try sut.base.replaceInReadme("sh Tools/tool.sh mytool --json run", "sh Tools/other.sh mytool --json run")
        // A second marked entry that would pass on its own.
        try sut.base.replaceInReadme(CheckCliDocsEndToEndTests.sectionEnd,
            Self.entry("other") + CheckCliDocsEndToEndTests.sectionEnd)
        try sut.base.write("Tools/catalog.json", Self.catalog(["run", "other"]))
        try sut.base.write("Documentation/CLI.md", "### mytool run\n\n### mytool other\n")

        try assertFindings(sut, ["'mytool run' is marked cli:run, so its second line must start with: "
            + "sh Tools/tool.sh mytool"])
        XCTAssertEqual(sut.calls(), ["[--help][--json]"], "no line of the README is run")
    }

    func test_theMark_belongsToATwoLineEntryOfTheLocalCLI() throws {
        let twoLines = "is marked cli:run, which is for an entry of two lines for a command of the local CLI"
        let cases = [
            ("<summary><code>devkit lint</code>: lints the repository</summary>\n",
                "<summary>lint</summary>\n<!-- cli:run -->\n", "'devkit lint' " + twoLines),
            ("sh Tools/tool.sh mytool --json run 'a b; echo no'\n```\n\n```json\n" + Self.output("0.0.9") + "\n```\n",
                "```\n", "'mytool run' " + twoLines),
            (CheckCliDocsEndToEndTests.sectionEnd, "<!-- cli:run -->\n" + CheckCliDocsEndToEndTests.sectionEnd,
                "<!-- cli:run --> stands outside an entry")
        ]

        for (old, new, message) in cases {
            let sut = try makeSUT()
            try sut.base.replaceInReadme(old, new)

            try assertFindings(sut, [message])
            XCTAssertEqual(sut.calls(), ["[--help][--json]"], "\(message): no line of the README is run")
        }
    }

    func test_aMarkThatIsMisspeltOrMisplaced_isAFinding_andNothingRuns() throws {
        let begin = "<!-- cli:begin -->\n"
        let cases = [
            ("<!-- cli:run -->\n", "<!--cli:run-->\n"),
            ("<!-- cli:run -->\n", "<!-- cli:run --> checked\n"),
            ("<!-- cli:run -->\n", "<!-- CLI: run -->\n"),
            ("<!-- cli:run -->\n", "<!-- cli:run\n"),
            ("<summary><code>mytool run</code></summary>\n", "<summary>mytool run</summary> <!-- cli:run -->\n"),
            (begin, "<!-- cli:run -->\n" + begin),
            (CheckCliDocsEndToEndTests.sectionEnd, CheckCliDocsEndToEndTests.sectionEnd + "<!-- cli:run -->\n")
        ]

        for (old, new) in cases {
            let sut = try makeSUT()
            try sut.base.replaceInReadme(old, new)

            try assertFindings(sut, ["a cli:run mark"])
            XCTAssertEqual(sut.calls(), ["[--help][--json]"], "\(new): no line of the README is run")
        }
    }

    func test_aMarkedEntryInACommentThatIsLeftOpen_runsNothing() throws {
        let sut = try makeSUT()
        let entry = Self.entry("run")
        try sut.base.replaceInReadme(entry, "<!--\n" + entry + "-->\n")

        try assertFindings(sut, ["a comment must end on its line"])
        XCTAssertEqual(sut.calls(), ["[--help][--json]"], "no line of the README is run")
    }

    func test_theMarkNamedInInlineCode_isText() throws {
        let sut = try makeSUT()
        try sut.base.replaceInReadme(CheckCliDocsEndToEndTests.sectionEnd,
            "Mark an entry with `<!-- cli:run -->`.\n" + CheckCliDocsEndToEndTests.sectionEnd)

        let result = try sut.base.run()

        XCTAssertEqual(result.status, 0, "a mention is no mark: \(result.standardError)")
    }

    func test_aMarkedLineThatASignalEnds_isAFinding_whateverItPrinted() throws {
        let sut = try makeSUT()
        try sut.base.write("Tools/tool.sh",
            Self.tool.replacingOccurrences(of: "cat Tools/out.json", with: "cat Tools/out.json; kill -KILL $$"))

        try assertFindings(sut, ["'mytool run': its second line ended by signal 9"])
    }

    func test_aMarkedLineThatCannotBeStarted_isAFindingOfItsEntry() throws {
        let sut = try makeSUT()
        let tool = "#!/bin/sh\n" + Self.tool.replacingOccurrences(of: "shift\n", with: "shift\nchmod -x \"$0\"\n")
        try sut.base.write("Tools/tool.sh", tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
            ofItemAtPath: sut.base.repository.appendingPathComponent("Tools/tool.sh").path)
        try sut.base.write("devkit.conf", CheckCliDocsEndToEndTests.conf(wrappers: "lint.sh count-tests.sh")
            + "CLI_CATALOG=(Tools/tool.sh mytool --help --json)\n")
        for line in ["Tools/tool.sh mytool run", "Tools/tool.sh mytool --json run"] {
            try sut.base.replaceInReadme("sh " + line, line)
        }

        try assertFindings(sut, ["'mytool run': its second line cannot be started"])
    }

    func test_aCatalogThatDoesNotEnd_isStatus2_andSaysSo() throws {
        let sut = try makeSUT()
        try sut.base.write("Tools/tool.sh", "exec sleep 30\n")

        let result = try sut.runWithTwoSeconds(for: "TIMEOUT")

        XCTAssertEqual(result.status, 2, "no catalog, no check: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("CLI_CATALOG did not finish in 2 seconds"),
            "why: \(result.standardError)")
    }

    func test_withExpect_theCatalogIsNotAsked_andNothingRuns() throws {
        let sut = try makeSUT()

        let result = try sut.base.run(["--expect", "lint", "count-tests"])

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("names no command"), "the local entry: \(result.standardError)")
        XCTAssertEqual(sut.calls(), [], "nothing of the local CLI runs")
    }

    func test_aCatalogThatFailsOrPrintsNoCatalog_isStatus2() throws {
        let cases = [
            ("Tools/catalog.json", "not json", "printed no catalog"),
            ("Tools/catalog.json", #"{"commands": [{"name": "run"}]}"#, "printed no catalog"),
            ("Tools/catalog.json", #"{"tool": {"name": "mytool"}, "commands": ["run"]}"#, "printed no catalog"),
            ("Tools/catalog.json", #"{"tool": {"name": "mytool"}}"#, "printed no catalog"),
            ("Tools/catalog.json", #"{"tool": {"name": "mytool"}, "commands": []}"#, "printed no catalog"),
            ("Tools/catalog.json", #"{"tool": {"name": "mytool"}, "commands": {}}"#, "printed no catalog"),
            ("Tools/tool.sh", "echo '##[error]x' >&2\nexit 3\n", "## [error]x"),
            ("Tools/catalog.json", #"{"tool": {"name": "mytool"}, "commands": [{"name": 1}]}"#, "printed no catalog"),
            ("Tools/tool.sh", "echo broken-tool >&2\nexit 3\n", "broken-tool"),
            ("devkit.conf", CheckCliDocsEndToEndTests.conf(wrappers: "lint.sh") + "CLI_CATALOG=(no-such-tool)\n",
                "CLI_CATALOG")
        ]

        for (file, content, named) in cases {
            let sut = try makeSUT()
            try sut.base.write(file, content)

            let result = try sut.base.run()

            XCTAssertEqual(result.status, 2, "\(content): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(named), "the message says '\(named)': \(result.standardError)")
        }
    }

    func test_aMarkedLineThatDoesNotEnd_isStopped() throws {
        let sut = try makeSUT()
        try sut.base.write("Tools/tool.sh", Self.tool.replacingOccurrences(of: "cat Tools/out.json", with: "exec sleep 30"))
        let result = try sut.runWithTwoSeconds(for: "RUN_TIMEOUT")

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("did not finish in 2 seconds"), "why: \(result.standardError)")
    }

    // MARK: - Fixtures

    private static let tool = """
        shift
        { printf '[%s]' "$@"; echo; } >> Tools/calls.log
        if [ "$1" = --help ]; then cat Tools/catalog.json; else cat Tools/out.json; fi

        """

    private static func catalog(_ names: [String]) -> String {
        let commands = names.map { #"{"name": "\#($0)", "summary": "s"}"# }.joined(separator: ", ")
        return #"{"schema": 1, "tool": {"name": "mytool", "version": "0.1.0"}, "commands": [\#(commands)]}"#
    }

    private static func output(_ version: String) -> String {
        #"{"schema": 1, "tool": {"name": "mytool", "version": "\#(version)"}, "command": "run", "#
            + #""result": {"count": 1, "flag": true}}"#
    }

    private static func entry(_ name: String) -> String {
        let json = output("0.0.9").replacingOccurrences(of: #""command": "run""#, with: #""command": "\#(name)""#)
        return """
            <details>
            <summary><code>mytool \(name)</code></summary>

            <!-- cli:run -->
            ```sh
            sh Tools/tool.sh mytool \(name) 'a b; echo no'
            sh Tools/tool.sh mytool --json \(name) 'a b; echo no'
            ```

            ```json
            \(json)
            ```

            </details>

            """
    }

    // MARK: - Helpers

    private struct SUT {
        let base: CheckCliDocsEndToEndTests.SUT

        /// A run of a copy of the resources in which the limits whose names end in `limit` are two seconds.
        func runWithTwoSeconds(for limit: String) throws -> Captured {
            let resources = base.fixture.directory.appendingPathComponent("resources", isDirectory: true)
            try FileManager.default.copyItem(
                at: EndToEndFixture.resourceFolder(for: CheckCliDocsCatalogEndToEndTests.self).resolvingSymlinksInPath(),
                to: resources)
            let reader = resources.appendingPathComponent("Scripts/lib/check-cli-docs.py")
            let source = try String(contentsOf: reader, encoding: .utf8)
            XCTAssertTrue(source.contains("\(limit) = 600\n"), "the limit is ten minutes")
            try source.replacingOccurrences(of: "\(limit) = 600\n", with: "\(limit) = 2\n")
                .write(to: reader, atomically: false, encoding: .utf8)
            return try base.fixture.capture(resources.appendingPathComponent("run.sh").path, ["check-cli-docs"],
                in: base.repository, environment: base.fixture.shimmedEnvironment(), timeout: 60)
        }

        func calls() -> [String] {
            let log = base.repository.appendingPathComponent("Tools/calls.log")
            // No file is no call.
            guard FileManager.default.fileExists(atPath: log.path) else { return [] }
            do {
                return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
            } catch {
                XCTFail("the log of the calls cannot be read: \(error)")
                return []
            }
        }
    }

    private func assertFindings(
        _ sut: SUT, _ findings: [String], file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let result = try sut.base.run()

        XCTAssertEqual(result.status, 1, "a finding is status 1: \(result.standardError)", file: file, line: line)
        for finding in findings {
            XCTAssertTrue(result.standardError.contains(finding), "'\(finding)' is named: \(result.standardError)",
                file: file, line: line)
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let base = CheckCliDocsEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        try base.write("devkit.conf", CheckCliDocsEndToEndTests.conf(wrappers: "lint.sh count-tests.sh")
            + "CLI_CATALOG=(sh Tools/tool.sh mytool --help --json)\n")
        let readme = CheckCliDocsEndToEndTests.readme.replacingOccurrences(of: "#lint).",
            with: "#lint) and in the [local one](Documentation/CLI.md).")
        try base.write("README.md", readme.replacingOccurrences(of: CheckCliDocsEndToEndTests.sectionEnd,
            with: Self.entry("run") + CheckCliDocsEndToEndTests.sectionEnd))
        try base.write("Documentation/CLI.md", "### mytool run\n\n```sh\nsh Tools/tool.sh mytool run a\n```\n")
        try base.write("Tools/tool.sh", Self.tool)
        try base.write("Tools/catalog.json", Self.catalog(["run"]))
        try base.write("Tools/out.json", Self.output("0.1.0") + "\n")
        return SUT(base: base)
    }
}
