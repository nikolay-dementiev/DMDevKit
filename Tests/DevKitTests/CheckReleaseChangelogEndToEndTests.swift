import XCTest
import Foundation

/// `devkit check-release --latest` and `--releases`: the release headings of a changelog, read with one strict rule. A heading
/// with nothing after its bracket (`## [Unreleased]`) is passed over; any other must read `## [x.y.z] - YYYY-MM-DD`, or it is
/// named and ends the command with status 1, and an older release never stands in for it.
final class CheckReleaseChangelogEndToEndTests: XCTestCase {
    private static let changelog = """
        # Changelog

        ## [Unreleased]

        - something not yet released

        ## [1.2.0] - 2026-12-01

        - b

        ## [1.1.0] - 2026-10-03

        - a

        ## [1.0.0] - 2026-09-01

        - first

        """

    // MARK: - --latest

    func test_latest_passesOverUnreleased_andPrintsTheNewestVersionAndDate() throws {
        let sut = try makeSUT(Self.changelog)

        let result = try sut.run(["--latest"])

        XCTAssertEqual(result.status, 0, "the newest release heading is 1.2.0: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "1.2.0 2026-12-01\n", "one line: the version, a blank, the date")
    }

    func test_latest_json_hasTheVersionAndTheDate() throws {
        let sut = try makeSUT(Self.changelog)

        let result = try sut.runJSON(["--latest"])

        XCTAssertEqual(result.status, 0, "nothing is wrong: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("\"result\":{\"version\": \"1.2.0\", \"date\": \"2026-12-01\"}"),
            "the object of the result: \(result.standardOutput)")
    }

    func test_latest_aMalformedNewestHeading_isNamedAndNotPassedOverForAnOlderOne() throws {
        let forms = [
            "## [1.3.0] - 2026-12-10 ", "## [1.3.0] - 2026-12-1", "## [Next] - 2026-12-10", "## [1.3.0] - 2026-12-10 [YANKED]",
            "## [1.3.0] \u{2013} 2026-12-10", "   ## [1.3.0] - 2026-12-10", "## [1.3] - 2026-12-10", "## [1.3.0]- 2026-12-10"
        ]
        for form in forms {
            let sut = try makeSUT("# Changelog\n\n\(form)\n\n- x\n\n## [1.2.0] - 2026-12-01\n\n- b\n")

            let result = try sut.run(["--latest"])

            XCTAssertEqual(result.status, 1, "'\(form)' is named, not skipped: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("is not of the form '## [x.y.z] - YYYY-MM-DD': '\(form)'"),
                "the heading is quoted as it is written, got \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "no older version is printed in its place")
        }
    }

    func test_latest_aLineIndentedByFourBlanks_isNoHeading() throws {
        let sut = try makeSUT("# Changelog\n\n    ## [9.9.9] - not a heading, a code block\n\n## [1.2.0] - 2026-12-01\n\n- b\n")

        let result = try sut.run(["--latest"])

        XCTAssertEqual(result.status, 0, "four blanks make a code block in Markdown: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "1.2.0 2026-12-01\n", "the heading below it is the newest")
    }

    func test_latest_aNewestVersionHeadingWithoutADate_isNamedAndNotPassedOverForAnOlderOne() throws {
        let sut = try makeSUT("# Changelog\n\n## [Unreleased]\n\n## [1.4.0]\n\n- x\n\n## [1.2.0] - 2026-12-01\n\n- b\n")

        let result = try sut.run(["--latest"])

        XCTAssertEqual(result.status, 1, "a date that was forgotten is named: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("'## [1.4.0]'"), "the heading is quoted: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "the older release does not stand in for it")
    }

    func test_latest_aChangelogWithoutAReleaseHeading_isStatusOne() throws {
        let sut = try makeSUT("# Changelog\n\n## [Unreleased]\n\n- x\n")

        let result = try sut.run(["--latest"])

        XCTAssertEqual(result.status, 1, "nothing is released yet: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("has no release heading of the form '## [x.y.z] - YYYY-MM-DD'"),
            "the message says so: \(result.standardError)")
    }

    func test_latestAndReleases_aChangelogThatCannotBeRead_isStatusTwoNeverNoHeading() throws {
        let sut = try makeSUT(Self.changelog)
        let file = sut.repository.appendingPathComponent("CHANGELOG.md")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }

        for option in ["--latest", "--releases"] {
            let result = try sut.run([option])

            XCTAssertEqual(result.status, 2, "\(option): a check that was not made is no finding: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("could not be read"), "\(option) says so: \(result.standardError)")
            XCTAssertFalse(result.standardError.contains("has no release heading"), "\(option) does not blame the file")
        }
    }

    func test_latest_readsTheFileThatIsNamed() throws {
        let sut = try makeSUT(Self.changelog)
        try sut.write("Other.md", "## [3.0.0] - 2027-01-02\n")

        let result = try sut.run(["--latest", "Other.md"])

        XCTAssertEqual(result.status, 0, "the named file is read: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "3.0.0 2027-01-02\n", "its newest heading, not the one of CHANGELOG.md")
    }

    func test_latest_aChangelogThatIsNotThere_isStatusTwo() throws {
        let sut = try makeSUT(nil)

        let result = try sut.run(["--latest"])

        XCTAssertEqual(result.status, 2, "a file that is not there says nothing: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("CHANGELOG.md does not exist"), "the file is named: \(result.standardError)")
    }

    func test_latest_twoFiles_isAUsageError() throws {
        let sut = try makeSUT(Self.changelog)

        let result = try sut.run(["--latest", "CHANGELOG.md", "CHANGELOG.md"])

        XCTAssertEqual(result.status, 2, "one file at most: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("usage: devkit check-release"),
            "the usage is printed: \(result.standardError)")
    }

    func test_latest_andReleases_readNoDevkitConf() throws {
        let sut = try makeSUT(Self.changelog)
        try sut.write("devkit.conf", "DEVKIT_CONF_VERSION=1\ntouch conf-was-run\n")

        for option in ["--latest", "--releases"] {
            let result = try sut.run([option])

            XCTAssertEqual(result.status, 0, "\(option) needs the changelog alone: \(result.standardError)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.repository.appendingPathComponent("conf-was-run").path),
            "devkit.conf is shell code and is never run for a read of the changelog")
    }

    // MARK: - --releases

    func test_releases_listsEveryDatedHeading_newestFirst() throws {
        let sut = try makeSUT(Self.changelog)

        let result = try sut.run(["--releases"])

        XCTAssertEqual(result.status, 0, "every heading is well formed: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "1.2.0 2026-12-01\n1.1.0 2026-10-03\n1.0.0 2026-09-01\n",
            "one line each, in the order of the file, Unreleased left out")
    }

    func test_releases_json_isAListOfObjects() throws {
        let sut = try makeSUT(Self.changelog)

        let result = try sut.runJSON(["--releases"])

        XCTAssertEqual(result.status, 0, "nothing is wrong: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains(
            "\"result\":{\"releases\": [{\"version\": \"1.2.0\", \"date\": \"2026-12-01\"}, {\"version\": \"1.1.0\", " +
            "\"date\": \"2026-10-03\"}, {\"version\": \"1.0.0\", \"date\": \"2026-09-01\"}]}"),
            "the list: \(result.standardOutput)")
    }

    func test_releases_aMalformedHeadingThatIsNotTheNewest_isNamedAndEndsWithOne() throws {
        let broken = Self.changelog.replacingOccurrences(of: "## [1.1.0] - 2026-10-03", with: "## [1.1.0] - 2026-10-03 ")
        let sut = try makeSUT(broken)

        let result = try sut.run(["--releases"])

        XCTAssertEqual(result.status, 1, "no silent skip of a heading in the middle: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("'## [1.1.0] - 2026-10-03 '"),
            "the heading is named, got \(result.standardError)")
    }

    func test_releases_aChangelogWithoutAReleaseHeading_isStatusOne() throws {
        let sut = try makeSUT("# Changelog\n")

        let result = try sut.run(["--releases"])

        XCTAssertEqual(result.status, 1, "an empty list is not a list of releases: \(result.standardError)")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(_ arguments: [String]) throws -> Captured {
            try fixture.capture(devkit.path, ["check-release"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment())
        }

        func runJSON(_ arguments: [String]) throws -> Captured {
            try fixture.capture(devkit.path, ["--json", "check-release"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment())
        }

        func write(_ path: String, _ text: String) throws {
            try text.write(to: repository.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
    }

    private func makeSUT(_ changelog: String?) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = SUT(fixture: fixture, repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self))
        if let changelog { try sut.write("CHANGELOG.md", changelog) }
        return sut
    }
}
