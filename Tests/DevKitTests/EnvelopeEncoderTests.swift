import XCTest
import Foundation
import DevKitContract

final class EnvelopeEncoderTests: XCTestCase {
    func test_keys_comeInTheOrderOfTheDesign() throws {
        let text = EnvelopeEncoder.encode(makeEnvelope())

        let positions = try ["schema", "tool", "command", "arguments", "status", "exit", "result", "text", "error"].map { key in
            try XCTUnwrap(text.range(of: "\"\(key)\":"), "the key \(key) is written").lowerBound
        }
        XCTAssertEqual(positions, positions.sorted(), "schema, tool, command, arguments, status, exit, result, text, error")
    }

    func test_theDocument_isOneJSONObjectWithTheValuesOfTheEnvelope() throws {
        let text = EnvelopeEncoder.encode(makeEnvelope(resultJSON: "{\"compiled\": 14}",
            error: EnvelopeError(kind: .environment, message: "no log")))

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "one JSON object")

        XCTAssertEqual(object["schema"] as? Int, 2, "schema 2")
        let tool = try XCTUnwrap(object["tool"] as? [String: Any], "the tool is an object")
        XCTAssertEqual(tool["name"] as? String, "devkit", "the name of the tool")
        XCTAssertEqual(tool["version"] as? String, "9.9.9", "the version of the tool")
        XCTAssertNil(object["devkit"], "the key of schema 1 is gone")
        XCTAssertEqual(object["command"] as? String, "check-warnings", "the command")
        XCTAssertEqual(object["arguments"] as? [String], ["a b", "--x"], "the arguments, each one element")
        XCTAssertEqual(object["status"] as? String, "failure", "the status word")
        XCTAssertEqual(object["exit"] as? Int, 1, "the exit")
        XCTAssertEqual((object["result"] as? [String: Any])?["compiled"] as? Int, 14, "the result object is embedded")
        XCTAssertEqual(object["text"] as? String, "line\n", "the text")
        XCTAssertEqual((object["error"] as? [String: Any])?["kind"] as? String, "environment", "the error kind")
        XCTAssertEqual((object["error"] as? [String: Any])?["message"] as? String, "no log", "the error message")
    }

    func test_theToolObject_hasTheNameBeforeTheVersion() {
        let text = EnvelopeEncoder.encode(makeEnvelope())

        XCTAssertTrue(text.contains("\"schema\":2,\"tool\":{\"name\":\"devkit\",\"version\":\"9.9.9\"},\"command\":"),
            "schema 2, then the tool as name and version, then the command: \(text)")
    }

    func test_noCommandNoResultNoError_areNull() throws {
        let text = EnvelopeEncoder.encode(makeEnvelope(command: nil, resultJSON: nil, error: nil))

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "one JSON object")

        XCTAssertTrue(object["command"] is NSNull, "no command is null")
        XCTAssertTrue(object["result"] is NSNull, "no result is null")
        XCTAssertTrue(object["error"] is NSNull, "no error is null")
    }

    func test_theResult_isEmbeddedAsGiven() {
        let text = EnvelopeEncoder.encode(makeEnvelope(resultJSON: "{\"b\":1,\"a\":2}"))

        XCTAssertTrue(text.contains("\"result\":{\"b\":1,\"a\":2}"), "the order of the keys of the script is kept")
    }

    func test_text_isEscapedSoThatTheDocumentStaysOneLine() throws {
        let hard = "quote \" back \\ slash / tab \t newline \n bell \u{07} sep \u{2028} emoji \u{1F600}"
        let text = EnvelopeEncoder.encode(makeEnvelope(arguments: [hard], text: hard))

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "one JSON object")

        XCTAssertEqual(object["text"] as? String, hard, "every character comes back as it went in")
        XCTAssertEqual(object["arguments"] as? [String], [hard], "arguments are escaped the same way")
        XCTAssertFalse(text.contains("\n"), "no raw line break: the document is one line")
        XCTAssertFalse(text.contains("\\/"), "a slash is not escaped, paths stay readable")
    }

    // MARK: - Helpers

    private func makeEnvelope(
        command: String? = "check-warnings", arguments: [String] = ["a b", "--x"], resultJSON: String? = nil,
        text: String = "line\n", error: EnvelopeError? = nil
    ) -> Envelope {
        Envelope(tool: ToolIdentity(name: "devkit", version: "9.9.9"), command: command, arguments: arguments,
            status: .failure, exit: 1, resultJSON: resultJSON, text: text, error: error)
    }
}
