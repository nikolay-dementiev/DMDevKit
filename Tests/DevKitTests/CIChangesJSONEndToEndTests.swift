import XCTest
import Foundation

/// `devkit ci-changes --json`: the same decision as one object.
final class CIChangesJSONEndToEndTests: XCTestCase {
    private static let conf = """
        DEVKIT_CONF_VERSION=1
        CI_LIGHT_JOBS=(lint docs)
        CI_HEAVY_JOBS=(test)

        """
    private static let jobsDocuments = #""jobs":[{"name":"lint","group":"light","decision":"run"},"#
        + #"{"name":"docs","group":"light","decision":"run"},{"name":"test","group":"heavy","decision":"skip"}]"#

    func test_aFilteredChange_isOneObject_withEachPathItsClassAndEachJobsAnswer() throws {
        let sut = try makeSUT(conf: Self.conf)
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n", ".coderabbit.yaml": "changed\n"])

        let result = try sut.run(["--", "--json", "pull_request", base, "refs/pull/1/merge"])

        let expected = #"{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"#
            + #""paths":[{"path":".coderabbit.yaml","class":"inert"},{"path":"README.md","class":"document"}],"#
            + #""groups":{"light":"run","heavy":"skip"},"# + Self.jobsDocuments + "}\n"
        XCTAssertEqual(result.status, 0, "a decision is status 0: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, expected, "one object and nothing else, no light= line")
        XCTAssertTrue(result.standardError.contains("  | README.md\n"), "the log is unchanged: \(result.standardError)")
    }

    func test_eachFallback_namesItsReason_andListsNoPath() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        let zero = String(repeating: "0", count: 40)
        let cases = [
            ("push", base, "refs/tags/v1.0.0", "event-not-filtered"),
            ("push", zero, "refs/heads/main", "base-unusable"),
            ("push", base, "refs/heads/main", "no-paths")
        ]

        for (event, from, ref, reason) in cases {
            let result = try sut.run(["--", "--json", event, from, ref])

            XCTAssertEqual(result.standardOutput, Self.everything(event: event, ref: ref, reason: reason),
                "\(reason): \(result.standardError)")
        }
    }

    func test_aDiffThatFails_isNamedApartFromAnUnusableBase() throws {
        let sut = try makeSUT()
        let base = try sut.commitBase()
        try sut.change(from: base, ["README.md": "changed\n"])
        try sut.fixture.writeShim(named: "git", body: """
            for argument in "$@"; do [ "$argument" != diff ] || exit 128; done
            exec /usr/bin/git "$@"
            """)

        let result = try sut.run(["--", "--json", "push", base, "refs/heads/main"])

        XCTAssertEqual(result.standardOutput,
            Self.everything(event: "push", ref: "refs/heads/main", reason: "diff-failed"), result.standardError)
        XCTAssertTrue(result.standardError.contains("::warning title=Change filter::"),
            "a failed diff warns in the log as the text form does")
    }

    func test_classify_givesTheObjectToo() throws {
        let sut = try makeSUT(conf: Self.conf)

        let result = try sut.classify("README.md\n", json: true)
        let unfiltered = try sut.classify("README.md\n", event: "schedule", ref: "refs/heads/main", json: true)

        let expected = #"{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"#
            + #""paths":[{"path":"README.md","class":"document"}],"groups":{"light":"run","heavy":"skip"},"#
            + Self.jobsDocuments + "}\n"
        XCTAssertEqual(result.standardOutput, expected, "the paths of standard input: \(result.standardError)")
        XCTAssertTrue(unfiltered.standardOutput.contains(#""reason":"event-not-filtered","paths":[]"#),
            "an event that is not filtered reads no path: \(unfiltered.standardOutput)")
    }

    func test_textThatJSONMustEscape_comesBackAsItWas() throws {
        let sut = try makeSUT()
        let paths = ["say \"hi\".md", "back\\slash.md", "tab\there.md", "bell\u{7}.md", "R\u{e9}sum\u{e9}.md"]
        let ref = "refs/\"quoted\"\\x"

        let result = try sut.classify(paths.joined(separator: "\n") + "\n", ref: ref, json: true)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "valid JSON: \(result.standardOutput)")
        let listed = try XCTUnwrap(object["paths"] as? [[String: String]], "a list of paths")
        XCTAssertEqual(listed.compactMap { $0["path"] }, paths, "each path as it was given")
        XCTAssertEqual(object["ref"] as? String, ref, "the ref as it was given")
    }

    func test_aPathThatIsNotUTF8_isStatus2_withNothingOnStandardOutput() throws {
        let sut = try makeSUT()
        let list = Data([0x61, 0xff, 0x2e, 0x6d, 0x64, 0x0a])

        let result = try sut.classify(list, json: true)
        let plain = try sut.classify(list, json: false)

        XCTAssertEqual(result.status, 2, "JSON cannot carry the bytes: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "no half object")
        XCTAssertTrue(result.standardError.contains("UTF-8"), "the message says why: \(result.standardError)")
        XCTAssertEqual(plain.standardOutput, "light=run\nheavy=skip\n", "the lines of a workflow do not carry paths")
    }

    func test_aCodePointPastTheLastOne_isNotUTF8() throws {
        let sut = try makeSUT()
        let list = Data([0x61, 0xf4, 0x90, 0x80, 0x80, 0x2e, 0x6d, 0x64, 0x0a])

        let result = try sut.classify(list, json: true)

        XCTAssertEqual(result.status, 2, "U+110000 is no character: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "no object that a reader refuses")
    }

    /// macOS iconv drops a byte order mark on a way through UTF-16 that does not name the byte order.
    func test_aByteOrderMarkAndANoncharacter_areUTF8() throws {
        let sut = try makeSUT()
        let paths = ["docs/\u{FEFF}x.md", "docs/\u{FFFE}.md"]

        let result = try sut.classify(paths.joined(separator: "\n") + "\n", json: true)

        XCTAssertEqual(result.status, 0, "both are valid UTF-8: \(result.standardError)")
        for path in paths {
            XCTAssertTrue(result.standardOutput.contains(#""path":""# + path + #"""#),
                "the path as it was given: \(result.standardOutput)")
        }
    }

    func test_theObject_carriesNoCommandOfTheRunner() throws {
        let sut = try makeSUT()
        let path = "docs/##[error]##[x.md"

        let result = try sut.classify("\(path)\n", json: true)

        XCTAssertFalse(result.standardOutput.contains("##["), "the log shows no command: \(result.standardOutput)")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "valid JSON: \(result.standardOutput)")
        let listed = try XCTUnwrap(object["paths"] as? [[String: String]], "a list of paths")
        XCTAssertEqual(listed.compactMap { $0["path"] }, [path], "the value is the path as it was given")
    }

    func test_jsonBelongsToADecision_andComesFirst() throws {
        let sut = try makeSUT(conf: Self.conf)

        for arguments in [["--json"], ["--json", "--check-workflow"], ["--json", "--self-test"], ["--json", "--json", "a", "b"],
            ["push", "--json", "base", "ref"], ["--json", "push", "base"]] {
            let result = try sut.run(["--"] + arguments)

            XCTAssertEqual(result.status, 2, "\(arguments) is wrong usage: \(result.standardError)")
            XCTAssertEqual(result.standardOutput, "", "\(arguments) gives no answer")
            XCTAssertTrue(result.standardError.contains("usage: devkit ci-changes"),
                "\(arguments) is refused as usage, before anything is read: \(result.standardError)")
        }
    }

    // MARK: - Helpers

    /// The object for a change that runs every job and has no job list.
    private static func everything(event: String, ref: String, reason: String) -> String {
        #"{"schema":1,"command":"ci-changes","event":""# + event + #"","ref":""# + ref + #"","reason":""# + reason
            + #"","paths":[],"groups":{"light":"run","heavy":"run"},"jobs":[]}"# + "\n"
    }

    private func makeSUT(conf: String? = nil) throws -> CIChangesEndToEndTests.SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let sut = CIChangesEndToEndTests.SUT(
            fixture: fixture,
            repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self)
        )
        if let conf { try sut.write("devkit.conf", conf) }
        return sut
    }
}
