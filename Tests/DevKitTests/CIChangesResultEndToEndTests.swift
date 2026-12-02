import XCTest
import Foundation

/// `ci-changes` under `devkit --json`: the script prints its text as always and describes the decision in the result
/// file.
final class CIChangesResultEndToEndTests: XCTestCase {
    private static let conf = "DEVKIT_CONF_VERSION=1\nCI_LIGHT_JOBS=(lint docs)\nCI_HEAVY_JOBS=(test)\n"
    private static let text = "light=run\nheavy=skip\n"

    func test_withoutTheResultVariable_theJSONFormOfTheScriptPrintsTheObjectAsBefore() throws {
        let sut = try makeSUT()

        let viaRunScript = try sut.runScript(["--json", "pull_request", sut.base, "refs/pull/1/merge"])

        XCTAssertEqual(viaRunScript.standardOutput, sut.legacyObject,
            "the object on one line and nothing else: \(viaRunScript.standardError)")
    }

    func test_withTheResultVariable_theTextGoesToStandardOutput_andTheObjectToTheFile() throws {
        let sut = try makeSUT()

        let result = try sut.script(["pull_request", sut.base, "refs/pull/1/merge"])

        XCTAssertEqual(result.status, 0, "a decision is status 0: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, Self.text, "the two lines of GITHUB_OUTPUT")
        let written = try String(contentsOf: sut.resultFile, encoding: .utf8)
        XCTAssertEqual(written, sut.legacyObject, "the object of --json, byte for byte")
    }

    func test_underJSON_theEnvelopeCarriesTheObjectAsResult_andTheTextAsText() throws {
        let sut = try makeSUT()

        let result = try sut.devkit(["--json", "ci-changes", "pull_request", sut.base, "refs/pull/1/merge"])

        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(document as? [String: Any], "one JSON document: \(result.standardOutput)")
        let legacy = try JSONSerialization.jsonObject(with: Data(sut.legacyObject.utf8))
        let expected = try XCTUnwrap(legacy as? NSDictionary, "the legacy object")
        XCTAssertEqual(envelope["status"] as? String, "ok", "a decision is ok")
        XCTAssertEqual(envelope["text"] as? String, Self.text, "the text of standard output")
        XCTAssertEqual(envelope["result"] as? NSDictionary, expected, "the decision, as --json printed it")
    }

    func test_underJSON_aSecondJSONOptionForTheScriptChangesNothing() throws {
        let sut = try makeSUT()

        let result = try sut.devkit(["--json", "ci-changes", "--json", "pull_request", sut.base, "refs/pull/1/merge"])

        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(document as? [String: Any], "one JSON document: \(result.standardOutput)")
        XCTAssertEqual(envelope["text"] as? String, Self.text, "the text is the human text, the object is the result")
        XCTAssertNotNil(envelope["result"] as? [String: Any], "and the result is the object")
    }

    func test_aResultVariableThatTheCallerLeftBehind_isNotUsedByRunShOrByDevkit() throws {
        let sut = try makeSUT()
        let stray = sut.fixture.directory.appendingPathComponent("stray.json")
        XCTAssertTrue(FileManager.default.createFile(atPath: stray.path, contents: nil), "the stray file exists")

        let strayEnvironment = ["DEVKIT_RESULT": stray.path]
        let viaRunScript = try sut.runScript(["pull_request", sut.base, "refs/pull/1/merge"], adding: strayEnvironment)
        let viaDevkit = try sut.devkit(["ci-changes", "pull_request", sut.base, "refs/pull/1/merge"], adding: strayEnvironment)

        XCTAssertEqual(viaRunScript.standardOutput, Self.text, "run.sh: the plain answer: \(viaRunScript.standardError)")
        XCTAssertEqual(viaDevkit.standardOutput, Self.text, "devkit without --json: the plain answer: \(viaDevkit.standardError)")
        XCTAssertEqual(try Data(contentsOf: stray).count, 0, "nothing was written to a file the caller named")
    }

    // MARK: - Helpers

    private struct SUT {
        let inner: CIChangesEndToEndTests.SUT
        let base: String
        let resultFile: URL
        let legacyObject: String

        var fixture: EndToEndFixture { inner.fixture }

        func devkit(_ arguments: [String], adding extra: [String: String] = [:]) throws -> Captured {
            try fixture.capture(
                inner.devkit.path, arguments, in: inner.repository, environment: fixture.shimmedEnvironment(adding: extra))
        }

        func runScript(_ arguments: [String], adding extra: [String: String] = [:]) throws -> Captured {
            let runSh = EndToEndFixture.resourceFolder(for: CIChangesResultEndToEndTests.self).appendingPathComponent("run.sh")
            return try fixture.capture(runSh.path, ["ci-changes"] + arguments, in: inner.repository,
                environment: fixture.shimmedEnvironment(adding: extra))
        }

        /// The script itself, as devkit starts it in `--json` mode.
        func script(_ arguments: [String]) throws -> Captured {
            let resources = EndToEndFixture.resourceFolder(for: CIChangesResultEndToEndTests.self)
            let root = EndToEndFixture.realPath(inner.repository)
            return try fixture.capture("/bin/bash", [resources.appendingPathComponent("Scripts/ci-changes.sh").path] + arguments,
                in: inner.repository, environment: fixture.shimmedEnvironment(adding: [
                    "DEVKIT_REPO_ROOT": root, "DEVKIT_RESOURCES": resources.path, "DEVKIT_CONF": root + "/devkit.conf",
                    "DEVKIT_WORK": root + "/.build/devkit", "DEVKIT_RESULT": resultFile.path
                ]))
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let inner = CIChangesEndToEndTests.SUT(fixture: fixture, repository: try fixture.makeRepository(),
            devkit: EndToEndFixture.devkitURL(for: Self.self))
        try inner.write("devkit.conf", Self.conf)
        let base = try inner.commitBase()
        try inner.change(from: base, ["README.md": "changed\n"])
        let resultFile = directory.appendingPathComponent("result.json")
        XCTAssertTrue(
            FileManager.default.createFile(atPath: resultFile.path, contents: nil), "the result file exists, as devkit makes it")
        let legacy = #"{"schema":1,"command":"ci-changes","event":"pull_request","ref":"refs/pull/1/merge","reason":null,"#
            + #""paths":[{"path":"README.md","class":"document"}],"groups":{"light":"run","heavy":"skip"},"#
            + #""jobs":[{"name":"lint","group":"light","decision":"run"},{"name":"docs","group":"light","decision":"run"},"#
            + #"{"name":"test","group":"heavy","decision":"skip"}]}"# + "\n"
        return SUT(inner: inner, base: base, resultFile: resultFile, legacyObject: legacy)
    }
}
