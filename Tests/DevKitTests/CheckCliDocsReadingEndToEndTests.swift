import XCTest
import Foundation

/// What `devkit check-cli-docs` reads as a comment and as a command: only what GitHub hides is left out, and a script
/// path behind a command is its argument.
final class CheckCliDocsReadingEndToEndTests: XCTestCase {
    private static let unknown = "\n```sh\ndevkit nothing\n```\n\n"
    private static let noSuchCommand = "unknown command 'devkit nothing'"
    private static let end = CheckCliDocsEndToEndTests.sectionEnd

    func test_anOpenerThatStartsNoLine_hidesNothing() throws {
        for opener in ["Type <!-- to open a comment.", "    <!-- open", "Type \\<!-- here.", "-<!-- open"] {
            let sut = try makeSUT()
            try sut.replaceInReadme(Self.end, opener + "\n" + Self.unknown + "A --> B\n" + Self.end)

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "'\(opener)': the block is read: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(Self.noSuchCommand), "'\(opener)': \(result.standardError)")
        }
    }

    func test_anOpenerBeforeTheSection_leavesTheMarkers() throws {
        let begin = "<!-- cli:begin -->\n"
        for line in ["Comments start with <!-- in HTML.", "    <!-- open", "\\<!-- escaped", "<!-- a ` b --> see `x`"] {
            let sut = try makeSUT()
            try sut.replaceInReadme(begin, line + "\n\n" + begin)

            let result = try sut.run()

            XCTAssertEqual(result.status, 0, "'\(line)': the section is found: \(result.standardError)")
        }
    }

    func test_aCommentBehindTheMarkersOfAListOrAQuote_hidesWhatItEncloses() throws {
        let entry = CheckCliDocsEndToEndTests.lintEntry
        for marker in ["- ", "* ", "+ ", "1. ", "1) ", "> ", "> - ", "    - "] {
            let sut = try makeSUT()
            let closer = marker.hasPrefix(">") ? "> -->\n" : "  -->\n"
            try sut.replaceInReadme(entry, marker + "<!--\n" + entry + closer)

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "'\(marker)': the entry is hidden: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("no entry for 'devkit lint'"),
                "'\(marker)': \(result.standardError)")
        }
    }

    func test_aBacktickInAClosedComment_doesNotHideWhatFollows() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme(Self.end, "<!-- a ` b --> see `x`\n" + Self.unknown + "<!-- end -->\n" + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the first comment ends on its line: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains(Self.noSuchCommand), "the block is read: \(result.standardError)")
    }

    func test_aCommentThatOnlyNamesTheMark_hidesWhatItEncloses() throws {
        let sut = try makeSUT()
        let entry = CheckCliDocsEndToEndTests.lintEntry
        try sut.replaceInReadme(entry, "<!-- a `<!-- cli:run` b\n" + entry + "-->\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "the entry is hidden: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("no entry for 'devkit lint'"),
            "the hidden entry counts for nothing: \(result.standardError)")
    }

    func test_aLinkInACommentWithinAParagraph_isNoLink() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        let old = "Text <!-- old\n[old](\(CheckCliDocsEndToEndTests.reference)) --> goes on.\n"
        try sut.replaceInReadme(Self.end, old + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a hidden link is no link: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the section does not link"),
            "the finding names the link: \(result.standardError)")
    }

    func test_aLinkBehindAnEscapedOpener_isALink() throws {
        let sut = try makeSUT()
        try sut.replaceInReadme("/blob/main/", "/blob/0.7.0/")
        let shown = "A \\<!-- [reference](\(CheckCliDocsEndToEndTests.reference)) -->\n"
        try sut.replaceInReadme(Self.end, shown + Self.end)

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "GitHub shows the link: \(result.standardError)")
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
