import XCTest
import Foundation

/// What `devkit check-cli-docs` reads as a comment and as a command: a comment must end on its line, and a script path
/// behind a command is its argument.
final class CheckCliDocsReadingEndToEndTests: XCTestCase {
    private static let unknown = "\n```sh\ndevkit nothing\n```\n\n"
    private static let noSuchCommand = "unknown command 'devkit nothing'"
    private static let end = CheckCliDocsEndToEndTests.sectionEnd
    private static let leftOpen = "a comment must end on its line"

    /// Where GitHub ends such a comment depends on Markdown, so the line is named and nothing behind it is left out.
    func test_aCommentLeftOpenOnItsLine_isAFinding_andHidesNothing() throws {
        let snippets = [("<!--\n", 0), ("<!-- cli:run\n", 0), ("Type <!-- to open a comment.\n", 0),
            ("Type \\<!-- here.\n", 0), ("-<!-- open\n", 0), ("<!-- a --> <!-- b\n", 0), ("<!--\na --> <!-- b\n", 1),
            ("<p><!--\n", 0), ("<div>\nold: <!--\n", 1), ("<!--\n--> ```text\n```sh\ndevkit nothing\n```\n", 0),
            ("> ```html\n> <!--\n> ```\n", 1), ("Text.\n\n    - <!--\n", 2), ("Text.\n\n    > <!--\n", 2),
            ("Text.\n\n\t- <!--\n", 2), ("Text.\n\n    <!--\n", 2), ("-     <!--\n", 0), (">     <!--\n", 0),
            ("Steps\n2. <!--\n", 1), ("Type ` before <!-- and ``x`` too.\n", 0), ("Type ` <!-- ``\n", 0),
            ("a ``` b <!-- c `` d\n", 0), ("<!-- a --`x`>\n", 0)]
        for (snippet, offset) in snippets {
            let sut = try makeSUT()
            try sut.replaceInReadme(Self.end, snippet + Self.unknown + "A --> B\n" + Self.end)
            let finding = "README.md line \(try lineNumber(of: Self.end) + offset): \(Self.leftOpen)"

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "'\(snippet)': \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(finding), "'\(snippet)': \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(Self.noSuchCommand), "'\(snippet)': \(result.standardError)")
        }
    }

    func test_aCommentAroundAnEntry_isAFindingThatNamesItsLine() throws {
        let entry = CheckCliDocsEndToEndTests.lintEntry
        let finding = "README.md line \(try lineNumber(of: entry)): \(Self.leftOpen)"
        for marker in ["", "- ", "* ", "+ ", "1. ", "1) ", "> ", ">", "> - "] {
            let sut = try makeSUT()
            try sut.replaceInReadme(entry, marker + "<!--\n" + entry + "  -->\n")

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "'\(marker)': \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(finding), "'\(marker)': \(result.standardError)")
        }
    }

    func test_aCommentOnAnIndentedLineOfAListItem_isAFinding() throws {
        let sut = try makeSUT()
        let entry = CheckCliDocsEndToEndTests.lintEntry
        let indented = entry.split(separator: "\n", omittingEmptySubsequences: false).dropLast()
            .map { "    \($0)\n" }.joined()
        try sut.replaceInReadme(entry, "- item\n\n    <!--\n" + indented + "    -->\n")
        let finding = "README.md line \(try lineNumber(of: entry) + 2): \(Self.leftOpen)"

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the entry may be hidden: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(finding), "the line is named: \(result.standardError)")
    }

    func test_aCommentLeftOpenBeforeTheSection_isAFinding() throws {
        let begin = "<!-- cli:begin -->\n"
        let finding = "README.md line \(try lineNumber(of: begin)): \(Self.leftOpen)"
        for text in ["Comments start with <!-- in HTML.", "    <!-- open", "- <!-- open", " <!--\n```x\n-->\n```"] {
            let sut = try makeSUT()
            try sut.replaceInReadme(begin, text + "\n\n" + begin)

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "'\(text)': \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(finding), "'\(text)': \(result.standardError)")
        }
    }

    func test_aCommentLeftOpenBehindTheSection_isAFinding() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.end, Self.end + "<!-- open\n")
        let finding = "README.md line \(try lineNumber(of: Self.end) + 1): \(Self.leftOpen)"

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the whole README is read: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(finding), "the line is named: \(result.standardError)")
    }

    func test_aCommentThatEndsOnItsLine_orStandsInCode_isNoFinding() throws {
        let texts = ["- <!-- a -->", "    <!-- a -->", "> <!-- a --> text", "  1. <!-- a --> <!-- b -->",
            "<!-- a ` b --> see `x`", "Use `<!--` to open.", "<!-->", "```text\n<!--\n```", "`x```y <!-- z`",
            "`` ` <!-- ``", "<`x`!-- a", "<!--> ` --> <!-- `"]
        for text in texts {
            let sut = try makeSUT()
            try sut.replaceInReadme(Self.end, text + "\n" + Self.end)

            let result = try sut.run()

            XCTAssertEqual(result.status, 0, "'\(text)': \(result.standardError)")
        }
    }

    func test_aCommentLeftOpenInTheReference_isAFinding() throws {
        for (text, line) in [("  <!--", 5), ("<!--", 5), ("<!-- cli:run", 5), ("<div>\nold: <!--", 6)] {
            let sut = try makeSUT()
            try sut.replaceInReadme(CheckCliDocsEndToEndTests.reference, "Documentation/CLI.md")
            try sut.write("Documentation/CLI.md", "### lint\n\n### count-tests\n\n" + text + "\n")

            let result = try sut.run(["--expect", "lint", "count-tests"])

            XCTAssertEqual(result.status, 1, "'\(text)': \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("Documentation/CLI.md line \(line): \(Self.leftOpen)"),
                "'\(text)': \(result.standardError)")
        }
    }

    func test_aBacktickInAClosedComment_doesNotHideWhatFollows() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.end, "<!-- a ` b --> see `x`\n" + Self.unknown + "<!-- end -->\n" + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the first comment ends on its line: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(Self.noSuchCommand), "the block is read: \(result.standardError)")
    }

    func test_aLinkBetweenTheLinesOfAComment_isNotHidden() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        let old = "Text <!-- old\n[old](\(CheckCliDocsEndToEndTests.reference)) --> goes on.\n"
        try sut.replaceInReadme(Self.end, old + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the comment is a finding: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("the section does not link"),
            "nothing is hidden across lines: \(result.standardError)")
    }

    func test_aLinkBehindAnEscapedOpener_isALink() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        let shown = "A \\<!-- [reference](\(CheckCliDocsEndToEndTests.reference)) -->\n"
        try sut.replaceInReadme(Self.end, shown + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "GitHub shows the link: \(result.standardError)")
    }

    /// Backticks pair only with a run of the same length, and `<!-->` is a whole comment.
    func test_aLinkBesideBackticksOrAnEmptyComment_isALink() throws {
        let link = "[reference](\(CheckCliDocsEndToEndTests.reference))"
        for text in ["Type ` here\n\(link) and ``x`` there.", "<!--> \(link) <!-- x -->"] {
            let sut = try makeSUT()
            try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
            try sut.replaceInReadme(Self.end, "\n" + text + "\n\n" + Self.end)

            let result = try sut.run()

            XCTAssertEqual(result.status, 0, "'\(text)': \(result.standardError)")
        }
    }

    func test_inlineCodeBetweenTheBracketAndTheTarget_makesNoLink() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        let parted = "[reference]`x`(\(CheckCliDocsEndToEndTests.reference))\n"
        try sut.replaceInReadme(Self.end, parted + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "GitHub shows no link: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the section does not link"),
            "the link is missing: \(result.standardError)")
    }

    func test_aScriptPathBehindACommand_isItsArgument() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("Scripts/lint.sh\n", "Scripts/lint.sh --config Scripts/my-config.sh\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "my-config is no command: \(result.standardError)")
    }

    func test_aScriptBehindAMarkOfTheShell_isACommand() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("Scripts/lint.sh\n", "Scripts/lint.sh && Scripts/nothing.sh\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a second command of the line: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(Self.noSuchCommand),
            "the second command is read: \(result.standardError)")
    }

    /// Only the first block of an entry is its command line; a later block is an example like any other.
    func test_aScriptPathBehindACommand_inALaterBlockOfAnEntry_isACommand() throws {
        let sut = try makeSUT()
        let first = "Scripts/lint.sh\n```\n"
        try sut.replaceInReadme(first, first + "\n```sh\nScripts/lint.sh Scripts/nothing.sh\n```\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the second block is read in full: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(Self.noSuchCommand),
            "the script path is a command there: \(result.standardError)")
    }

    func test_anUnknownCommandOnBothLinesOfAnEntry_isNamedOnce() throws {
        let sut = try makeSUT()
        for words in ["count-tests --label", "count-tests --json --label"] {
            let line = "devkit \(words) unit out.xcresult 'Tests/*.swift'"
            try sut.replaceInReadme(line + "\n", line + " && devkit nothing\n")
        }

        let result = try sut.run()

        let named = result.standardError.split(separator: "\n").filter { $0.contains(Self.noSuchCommand) }
        XCTAssertEqual(named.count, 1, "one finding for one command: \(result.standardError)")
    }

    // MARK: - Helpers

    /// The number of the line of the fixture README on which the text first stands.
    private func lineNumber(of text: String) throws -> Int {
        let readme = CheckCliDocsEndToEndTests.readme
        let range = try XCTUnwrap(readme.range(of: text))
        return readme[..<range.lowerBound].filter { $0 == "\n" }.count + 1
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
        try sut.write("devkit.conf", CheckCliDocsEndToEndTests.conf(wrappers: "lint.sh count-tests.sh"))
        try sut.write("README.md", CheckCliDocsEndToEndTests.readme)
        return sut
    }
}
