import XCTest
import Foundation
import DevKitCore

final class CommandLineRunnerEnvelopeTests: XCTestCase {
    /// Where devkit told the script to put its result: a plan without the variable is a fault the test would show.
    private static func resultFile(of plan: RunPlan) -> URL {
        URL(fileURLWithPath: plan.environment["DEVKIT_RESULT"] ?? "/dev/null/no-result-variable")
    }

    func test_json_printsOneEnvelopeOnStandardOutputAndNothingElse() throws {
        let (sut, doubles) = makeSUT()
        doubles.launcher.play = { plan in
            if let captured = plan.standardOutputFile { doubles.files.write("hello\n", to: captured) }
            doubles.files.write("{\"k\": 1}", to: Self.resultFile(of: plan))
        }

        let status = sut.run(arguments: ["--json", "alpha", "x"])

        let object = try envelope(doubles)
        XCTAssertEqual(status, 0, "the exit of the script")
        XCTAssertEqual(object["command"] as? String, "alpha", "the command")
        XCTAssertEqual(object["arguments"] as? [String], ["x"], "the arguments of the script, without --json")
        XCTAssertEqual(object["status"] as? String, "ok", "status ok")
        XCTAssertEqual(object["text"] as? String, "hello\n", "the captured standard output")
        XCTAssertEqual((object["result"] as? [String: Any])?["k"] as? Int, 1, "the result the script wrote")
        XCTAssertEqual(doubles.output.standardError, "", "devkit adds nothing to standard error")
        XCTAssertTrue(doubles.output.standardOutput.hasSuffix("}\n"), "one document and a newline")
    }

    func test_json_runsTheScriptWithoutTheOptionAndWithTheResultVariable() throws {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["alpha", "--json", "x"])

        let plan = try XCTUnwrap(doubles.launcher.plans.first, "the script ran")
        XCTAssertEqual(plan.arguments, ["/resources/Scripts/alpha.sh", "x"], "--json is devkit's and is not passed on")
        XCTAssertNotNil(plan.environment["DEVKIT_RESULT"], "the script is told where to write its result")
        XCTAssertEqual(plan.environment["NO_COLOR"], "1", "no colour in JSON mode")
        XCTAssertNotNil(plan.standardOutputFile, "standard output is captured")
        XCTAssertNotEqual(plan.standardOutputFile?.path, plan.environment["DEVKIT_RESULT"], "the two files are different")
    }

    func test_humanMode_sharesTheStreamAndSetsNoResultVariable() throws {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["alpha", "x"])

        let plan = try XCTUnwrap(doubles.launcher.plans.first, "the script ran")
        XCTAssertNil(plan.environment["DEVKIT_RESULT"], "no result file without --json")
        XCTAssertNil(plan.environment["NO_COLOR"], "colour is the script's business in human mode")
        XCTAssertNil(plan.standardOutputFile, "the stream is shared")
        XCTAssertEqual(doubles.files.made, [], "no file is made in human mode")
        XCTAssertEqual(doubles.output.standardOutput, "", "devkit writes nothing of its own")
    }

    func test_aLaterJson_afterTheEndMarker_goesToTheScriptInHumanMode() throws {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["alpha", "--", "--json"])

        let plan = try XCTUnwrap(doubles.launcher.plans.first, "the script ran")
        XCTAssertEqual(plan.arguments, ["/resources/Scripts/alpha.sh", "--json"], "the script gets --json and the marker is gone")
        XCTAssertNil(plan.standardOutputFile, "and this is human mode")
    }

    func test_json_statusMatchesTheExit() throws {
        let table: [(exit: Int32, status: String)] = [
            (0, "ok"), (1, "failure"), (2, "usage"), (129, "failure"), (143, "failure"), (159, "failure")
        ]

        for row in table {
            let (sut, doubles) = makeSUT()
            doubles.launcher.outcome = .exited(row.exit)

            let status = sut.run(arguments: ["--json", "alpha"])

            XCTAssertEqual(status, row.exit, "exit \(row.exit): devkit ends as the script did")
            XCTAssertEqual(try envelope(doubles)["status"] as? String, row.status, "exit \(row.exit) is \(row.status)")
            XCTAssertEqual(try envelope(doubles)["exit"] as? Int, Int(row.exit), "exit \(row.exit): the document says the same")
        }
    }

    func test_json_aChildEndedBySignal_isFailureWithKindSignal() throws {
        let (sut, doubles) = makeSUT()
        doubles.launcher.outcome = .signaled(9)

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 137, "128 + 9")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "signal", "kind signal")
    }

    func test_json_aResultThatDoesNotParse_isInternalAndExitTwo() throws {
        let (sut, doubles) = makeSUT()
        doubles.launcher.play = { plan in
            doubles.files.write("{oops", to: Self.resultFile(of: plan))
        }

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 2, "devkit ends with 2 for a result it cannot trust")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "internal", "kind internal")
    }

    func test_json_aDevkitErrorOfTheScript_isLiftedAtExitTwoOnly() throws {
        let line = "{\"devkit_error\": {\"kind\": \"environment\", \"message\": \"compiled nothing\"}}"
        for (exit, kind) in [(Int32(2), "environment"), (Int32(1), "internal")] {
            let (sut, doubles) = makeSUT()
            doubles.launcher.outcome = .exited(exit)
            doubles.launcher.play = { plan in doubles.files.write(line, to: Self.resultFile(of: plan)) }

            _ = sut.run(arguments: ["--json", "alpha"])

            XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, kind,
                "exit \(exit): kind \(kind)")
        }
    }

    func test_json_removesBothFilesAfterTheRun() {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(doubles.files.made.count, 2, "one file for the output and one for the result")
        XCTAssertEqual(Set(doubles.files.removed), Set(doubles.files.made), "both are removed")
    }

    func test_json_removesBothFilesWhenTheChildCannotStart() throws {
        let (sut, doubles) = makeSUT()
        doubles.launcher.error = DevKitError.cannotStart(executable: "/bin/bash", reason: "denied")

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 2, "devkit's own failure")
        XCTAssertEqual(Set(doubles.files.removed), Set(doubles.files.made), "nothing is left behind")
        let error = try XCTUnwrap(try envelope(doubles)["error"] as? [String: Any], "an error in the envelope")
        XCTAssertEqual(error["kind"] as? String, "environment", "kind environment")
        XCTAssertEqual(try envelope(doubles)["status"] as? String, "usage", "2 is usage")
    }

    func test_json_aStatusOutsideTheContract_isExitTwoWithTheKindInternal() throws {
        for code: Int32 in [3, 4, 64, 70, 128, 160, 255] {
            let (sut, doubles) = makeSUT()
            doubles.launcher.outcome = .exited(code)

            let status = sut.run(arguments: ["--json", "alpha"])

            XCTAssertEqual(status, 2, "status \(code): the script broke the contract and devkit ends with 2")
            let error = try XCTUnwrap(try envelope(doubles)["error"] as? [String: Any], "status \(code): an error")
            XCTAssertEqual(error["kind"] as? String, "internal", "status \(code): kind internal")
            XCTAssertEqual(error["message"] as? String, "the script ended with status \(code)", "status \(code): named")
            XCTAssertEqual(try envelope(doubles)["exit"] as? Int, 2, "status \(code): the document says 2")
        }
    }

    func test_aStatusOutsideTheContract_withoutJson_isExitTwoAndOneLineOnStandardError() {
        let (sut, doubles) = makeSUT()
        doubles.launcher.outcome = .exited(70)

        let status = sut.run(arguments: ["alpha"])

        XCTAssertEqual(status, 2, "devkit ends with 2")
        XCTAssertEqual(
            doubles.output.standardError,
            "devkit: the script ended with status 70, which the contract of 0, 1 and 2 does not have\n",
            "one line that names the status")
    }

    func test_json_aSignalledChild_keepsItsStatus() throws {
        let (sut, doubles) = makeSUT()
        doubles.launcher.outcome = .signaled(15)

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 143, "128 + the signal is not a break of the contract")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "signal", "kind signal")
    }

    func test_json_outsideARepository_isAUsageEnvelope() throws {
        let (sut, doubles) = makeSUT()
        doubles.locator.result = .failure(DevKitError.notInRepository(directory: "/x", gitMessage: nil))

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 2, "a mistake of the caller is 2")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "usage", "kind usage")
        XCTAssertEqual(doubles.output.standardError, "", "in JSON mode the error is in the document, not on standard error")
    }

    func test_json_aScratchFileThatCannotBeMade_isEnvironmentAndNothingRuns() throws {
        let (sut, doubles) = makeSUT()
        doubles.files.makeError = DevKitError.scratchFile(reason: "disk full")

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 2, "devkit's own failure")
        XCTAssertEqual(doubles.launcher.plans.count, 0, "the script did not run")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "environment", "kind environment")
    }

    func test_json_aResultFileThatCannotBeRead_isEnvironmentNotAnEmptyResult() throws {
        let (sut, doubles) = makeSUT()
        doubles.files.readError = DevKitError.scratchFile(reason: "gone")

        let status = sut.run(arguments: ["--json", "alpha"])

        XCTAssertEqual(status, 2, "devkit's own failure")
        XCTAssertEqual((try envelope(doubles)["error"] as? [String: Any])?["kind"] as? String, "environment", "kind environment")
    }

    func test_json_anUnknownCommand_isAUsageEnvelope() throws {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--json", "nope"])

        XCTAssertEqual(status, 2, "an unknown command is a mistake of the caller")
        XCTAssertEqual(try envelope(doubles)["command"] as? String, "nope", "the word that was given")
        XCTAssertEqual(try envelope(doubles)["status"] as? String, "usage", "status usage")
        XCTAssertEqual(doubles.output.standardError, "", "nothing on standard error in JSON mode")
    }

    func test_json_noCommand_isAUsageEnvelopeWithNullCommand() throws {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--json"])

        XCTAssertEqual(status, 2, "a missing command")
        XCTAssertTrue(try envelope(doubles)["command"] is NSNull, "no command is null")
    }

    func test_version_withJson_isNotTheVersionOption() throws {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--json", "--version"])

        XCTAssertEqual(status, 2, "--version is read only as the first argument")
        XCTAssertEqual(try envelope(doubles)["command"] as? String, "--version", "it is an unknown command word")
    }

    func test_version_thenJson_isAnEnvelopeWithTheVersionAsTheResult() throws {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--version", "--json"])

        XCTAssertEqual(status, 0, "the version is not an error")
        let object = try envelope(doubles)
        XCTAssertTrue(object["command"] is NSNull, "no command ran")
        XCTAssertEqual(object["arguments"] as? [String], [], "no arguments")
        XCTAssertEqual(object["status"] as? String, "ok", "status ok")
        XCTAssertEqual(object["exit"] as? Int, 0, "exit 0")
        XCTAssertEqual((object["result"] as? [String: Any])?["version"] as? String, "0.1.2-test", "the version is the result")
        XCTAssertEqual(object["text"] as? String, "0.1.2-test\n", "the text is what --version prints")
        XCTAssertTrue(object["error"] is NSNull, "no error")
        XCTAssertEqual((object["tool"] as? [String: Any])?["version"] as? String, "0.1.2-test",
            "the tool is named in it as always")
        XCTAssertEqual(doubles.launcher.plans.count, 0, "no script ran")
    }

    // MARK: - Helpers

    struct Doubles {
        let output = SpyOutput()
        let launcher = ScriptPlayingLauncher()
        let locator = StubRepositoryLocator()
        let files = StubScratchFiles()
        let scripts = StubScriptTextSource()
    }

    private func envelope(_ doubles: Doubles) throws -> [String: Any] {
        let text = doubles.output.standardOutput
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
            "standard output is one JSON object: \(text)")
    }

    private func makeSUT() -> (sut: CommandLineRunner, doubles: Doubles) {
        let doubles = Doubles()
        let sut = CommandLineRunner(
            table: CommandTable(commands: [Command(name: "alpha", scriptPath: "Scripts/alpha.sh", summary: "Do the alpha work")]),
            version: "0.1.2-test",
            resourceFolder: URL(fileURLWithPath: "/resources", isDirectory: true),
            workingDirectory: URL(fileURLWithPath: "/repo/sub", isDirectory: true),
            launcher: doubles.launcher,
            repositoryLocator: doubles.locator,
            directoryInspector: StubDirectoryInspector(),
            output: doubles.output,
            scriptText: doubles.scripts,
            scratchFiles: doubles.files
        )
        return (sut, doubles)
    }
}
