import XCTest
import Foundation
import DevKitCore

final class EnvelopeStatusTests: XCTestCase {
    private struct Row {
        let command: String?
        let exit: Int32
        let status: EnvelopeStatus

        init(_ command: String?, _ exit: Int32, _ status: EnvelopeStatus) {
            self.command = command
            self.exit = exit
            self.status = status
        }
    }

    func test_status_isAFunctionOfTheCommandAndTheExit() {
        let table: [Row] = [
            Row("lint", 0, .ok), Row("lint", 1, .failure), Row("lint", 2, .usage),
            Row("check-api", 3, .failure), Row("check-api", 4, .failure), Row("check-api", 1, .failure), Row("check-api", 2, .usage),
            Row("lint", 3, .failure), Row("lint", 4, .failure), Row("ci-changes", 3, .failure),
            Row("lint", 129, .failure), Row("lint", 143, .failure)
        ]

        for row in table {
            XCTAssertEqual(EnvelopeStatus(exit: row.exit, command: row.command), row.status,
                "\(row.command ?? "no command") exit \(row.exit) is \(row.status.rawValue)")
        }
    }
}

final class EnvelopeFactoryTests: XCTestCase {
    func test_aScriptThatEndedWithZero_isOkWithItsTextAndNoError() {
        let envelope = make(exit: 0, output: "all fine\n")

        XCTAssertEqual(envelope.status, .ok, "exit 0 is ok")
        XCTAssertEqual(envelope.exit, 0, "the exit is the script's")
        XCTAssertEqual(envelope.text, "all fine\n", "the captured text is there")
        XCTAssertNil(envelope.error, "nothing went wrong")
        XCTAssertNil(envelope.resultJSON, "a script that wrote no result has none")
        XCTAssertEqual(envelope.command, "lint", "the command is named")
        XCTAssertEqual(envelope.arguments, ["--analyze", "x.log"], "the arguments are the script's, without devkit's options")
    }

    func test_aFindingIsNotAnError() {
        let one = make(exit: 1, output: "found\n")
        let three = make(command: "check-api", exit: 3, output: "")

        XCTAssertEqual(one.status, .failure, "exit 1 is a failure")
        XCTAssertNil(one.error, "a finding is the result of the command, not a fault of the call")
        XCTAssertEqual(three.status, .ok, "check-api 3 is ok until phase 4")
        XCTAssertNil(three.error, "and has no error")
    }

    func test_aResultObject_isEmbeddedAsTheScriptWroteIt() {
        let result = "{\"b\": 1, \"a\": [true, null, 2.50]}\n"

        let envelope = make(exit: 0, result: result)

        XCTAssertEqual(
            envelope.resultJSON, "{\"b\": 1, \"a\": [true, null, 2.50]}", "key order and numbers stay, the final newline goes")
        XCTAssertNil(envelope.error, "a good result is no error")
    }

    func test_anEmptyResultFile_isNoResult() {
        XCTAssertNil(make(exit: 0, result: "").resultJSON, "a script that wrote nothing has no result")
        XCTAssertNil(make(exit: 0, result: " \n").resultJSON, "blank is nothing too")
    }

    func test_aResultThatDoesNotParse_isInternalAndExitTwo() {
        for bad in ["{\"a\": ", "not json", "{\"a\":1} {\"b\":2}", "[1, 2]", "\"text\"", "42"] {
            let envelope = make(exit: 0, result: bad)

            XCTAssertEqual(envelope.exit, 2, "\(bad): the call cannot be trusted, exit 2")
            XCTAssertEqual(envelope.status, .usage, "\(bad): the status follows the exit")
            XCTAssertEqual(envelope.error?.kind, .internal, "\(bad): it is a fault of the script or devkit, not of the caller")
            XCTAssertNil(envelope.resultJSON, "\(bad): nothing wrong is embedded")
        }
    }

    func test_aDevkitError_isLiftedWhenTheExitIsTwo() {
        let result = "{\"devkit_error\": {\"kind\": \"environment\", \"message\": \"compiled nothing\"}}"

        let envelope = make(exit: 2, result: result)

        XCTAssertEqual(envelope.exit, 2, "the exit stays")
        XCTAssertEqual(
            envelope.error, EnvelopeError(kind: .environment, message: "compiled nothing"), "kind and message are the script's")
        XCTAssertNil(envelope.resultJSON, "nothing but the error was written, so there is no result")
    }

    func test_aDevkitErrorBesideOtherKeys_leavesTheRestAsTheResult() {
        let result = "{\"devkit_error\": {\"kind\": \"usage\", \"message\": \"m\"}, \"warnings\": []}"

        let envelope = make(exit: 2, result: result)

        XCTAssertEqual(envelope.resultJSON, "{\"warnings\":[]}", "the key is taken out, the rest is the result")
    }

    func test_aDevkitError_atAnyOtherExit_isInternalAndExitTwo() {
        let result = "{\"devkit_error\": {\"kind\": \"usage\", \"message\": \"m\"}}"

        for exit: Int32 in [0, 1, 3, 70, 130] {
            let envelope = make(exit: exit, result: result)

            XCTAssertEqual(envelope.exit, 2, "exit \(exit): a script that reports an error and ends otherwise is wrong")
            XCTAssertEqual(envelope.error?.kind, .internal, "exit \(exit): kind internal")
        }
    }

    func test_aDevkitErrorOfAnUnknownShape_isInternal() {
        for bad in ["{\"devkit_error\": 5}", "{\"devkit_error\": {\"kind\": \"nonsense\", \"message\": \"m\"}}",
            "{\"devkit_error\": {\"kind\": \"usage\"}}", "{\"devkit_error\": {\"kind\": \"signal\", \"message\": \"m\"}}"] {
            let envelope = make(exit: 2, result: bad)

            XCTAssertEqual(envelope.error?.kind, .internal, "\(bad): a kind that a script may not give, or no message")
            XCTAssertEqual(envelope.exit, 2, "\(bad): exit 2")
        }
    }

    func test_aScriptThatEndedWithTwoAndSaidNothing_isUsage() {
        let envelope = make(exit: 2)

        XCTAssertEqual(envelope.status, .usage, "exit 2 is usage")
        XCTAssertEqual(envelope.error?.kind, .usage, "the default kind of a 2")
        XCTAssertEqual(envelope.error?.message, "the command ended with 2; see standard error", "and it points at standard error")
    }

    func test_aStatusOutsideTheContract_isExitTwoWithTheKindInternalAndTheStatusInTheMessage() {
        let envelope = EnvelopeFactory.make(
            tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: "lint", arguments: [], exit: 2,
            output: Data("text\n".utf8), result: Data("{\"a\":1}".utf8), outsideContract: 70)

        XCTAssertEqual(envelope.exit, 2, "the contract has no 70")
        XCTAssertEqual(envelope.status, .usage, "exit 2 is usage")
        XCTAssertEqual(envelope.error, EnvelopeError(kind: .internal, message: "the script ended with status 70"),
            "the status that the script gave is named")
        XCTAssertNil(envelope.resultJSON, "the result of a script that broke the contract is not trusted")
        XCTAssertEqual(envelope.text, "text\n", "the text is kept")
    }

    func test_aSignal_isFailureWithKindSignal() {
        let envelope = make(exit: 130)

        XCTAssertEqual(envelope.status, .failure, "128+n is a failure")
        XCTAssertEqual(envelope.error, EnvelopeError(kind: .signal, message: "ended by signal 2"), "the signal number is named")
    }

    func test_devkitsOwnFailure_hasItsKindAndTheStatusOfItsExit() {
        let usage = EnvelopeFactory.failure(
            tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: "nope", arguments: [], exit: 2, kind: .usage, message: "unknown command")
        let software = EnvelopeFactory.failure(
            tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: "lint", arguments: [], exit: 2, kind: .environment, message: "no git")

        XCTAssertEqual(usage.status, .usage, "2 is usage")
        XCTAssertEqual(usage.error, EnvelopeError(kind: .usage, message: "unknown command"), "kind and message as given")
        XCTAssertEqual(software.status, .usage, "2 is usage, here with kind environment")
        XCTAssertEqual(software.error?.kind, .environment, "kind environment")
        XCTAssertEqual(software.text, "", "nothing ran, so no text")
    }

    func test_text_hasNoColourAndNoBrokenBytes() {
        let coloured = EnvelopeFactory.make(tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: "lint", arguments: [], exit: 0,
            output: Data("\u{1B}[31mred\u{1B}[0m \u{1B}[1;32mgreen\u{1B}[0m\n".utf8), result: nil)
        let broken = EnvelopeFactory.make(tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: "lint", arguments: [], exit: 0,
            output: Data([0x61, 0xFF, 0x62]), result: nil)

        XCTAssertEqual(coloured.text, "red green\n", "colour sequences are removed in JSON mode")
        XCTAssertEqual(broken.text, "a\u{FFFD}b", "a byte that is not UTF-8 becomes the replacement character")
    }

    // MARK: - Helpers

    private func make(command: String = "lint", exit: Int32, output: String = "", result: String? = nil) -> Envelope {
        EnvelopeFactory.make(tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: command, arguments: ["--analyze", "x.log"], exit: exit,
            output: Data(output.utf8), result: result.map { Data($0.utf8) })
    }
}
