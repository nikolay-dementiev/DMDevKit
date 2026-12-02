import XCTest
import Foundation

final class DevkitResultEndToEndTests: XCTestCase {
    func test_rows_becomeAListOfObjectsWithTypedFields() throws {
        let sut = try makeSUT()
        let rows = "a.swift\t12\t5\tvariable 'x' was never used\nb.swift\t3\t1\tsecond\n"
        try rows.write(to: sut.file("rows"), atomically: true, encoding: .utf8)

        let result = try sut.write(
            "--rows warnings file:str,line:int,column:int,message:str \"$ROWS\" --int compiled 14", rows: "rows")

        XCTAssertEqual(result.status, 0, "the result is written: \(result.standardError)")
        let object = try sut.object()
        XCTAssertEqual(object["compiled"] as? Int, 14, "an integer stays an integer")
        let warnings = try XCTUnwrap(object["warnings"] as? [[String: Any]], "a list of objects")
        XCTAssertEqual(warnings.count, 2, "one object per row")
        XCTAssertEqual(warnings[0]["file"] as? String, "a.swift", "a string field")
        XCTAssertEqual(warnings[0]["line"] as? Int, 12, "an int field")
        XCTAssertEqual(warnings[0]["column"] as? Int, 5, "another int field")
        XCTAssertEqual(warnings[0]["message"] as? String, "variable 'x' was never used", "the message")
    }

    func test_valuesThatNeedEscaping_comeBackAsTheyWentIn() throws {
        let sut = try makeSUT()
        let hard = "quote \" back \\ slash / bell \u{07} sep \u{2028} \u{00E9} emoji \u{1F600}"
        try "f\t1\t1\t\(hard)\n".write(to: sut.file("rows"), atomically: true, encoding: .utf8)

        let result = try sut.write(
            "--rows w file:str,line:int,column:int,message:str \"$ROWS\" --string note \"$NOTE\"", rows: "rows",
            extra: ["NOTE": hard])

        XCTAssertEqual(result.status, 0, "the result is written: \(result.standardError)")
        let object = try sut.object()
        let message = (object["w"] as? [[String: Any]])?.first?["message"] as? String
        XCTAssertEqual(message, hard, "escaped by the json module, not by hand")
        XCTAssertEqual(object["note"] as? String, hard, "a single string the same")
    }

    func test_aListOfStrings_comesFromTheLinesOfAFile_andAnEmptyFileIsAnEmptyList() throws {
        let sut = try makeSUT()
        try "one\ntwo words\n".write(to: sut.file("lines"), atomically: true, encoding: .utf8)
        try "".write(to: sut.file("none"), atomically: true, encoding: .utf8)

        let folder = "$(dirname \"$DEVKIT_RESULT\")"
        let result = try sut.write("--strings missing \"\(folder)/lines\" --strings empty \"\(folder)/none\"")

        XCTAssertEqual(result.status, 0, "the result is written: \(result.standardError)")
        let object = try sut.object()
        XCTAssertEqual(object["missing"] as? [String], ["one", "two words"], "one string per line")
        XCTAssertEqual(object["empty"] as? [String], [], "no line, an empty list, not null")
    }

    func test_keys_keepTheOrderOfTheArguments() throws {
        let sut = try makeSUT()

        _ = try sut.write("--int b 1 --int a 2 --string c x")

        let text = try String(contentsOf: sut.resultURL, encoding: .utf8)
        let positions = ["\"b\"", "\"a\"", "\"c\""].map { text.range(of: $0)?.lowerBound }
        XCTAssertFalse(positions.contains { $0 == nil }, "all three keys are in the file: \(text)")
        let found = positions.compactMap { $0 }
        XCTAssertEqual(found, found.sorted(), "b, a, c: the order the arguments came in")
    }

    func test_rawFile_isCopiedByteForByte() throws {
        let sut = try makeSUT()
        let raw = "{\"b\": 1,   \"a\": [true, null]}\n"
        try raw.write(to: sut.file("raw"), atomically: true, encoding: .utf8)

        let result = try sut.write("--raw \"$(dirname \"$DEVKIT_RESULT\")/raw\"")

        XCTAssertEqual(result.status, 0, "the result is written: \(result.standardError)")
        let written = try String(contentsOf: sut.resultURL, encoding: .utf8)
        XCTAssertEqual(written, raw, "an object that a script built itself is not changed")
    }

    func test_withoutTheResultVariable_nothingIsWrittenAndTheStatusIsZero() throws {
        let sut = try makeSUT()

        let result = try sut.write("--int compiled 1", withResultVariable: false)

        XCTAssertEqual(result.status, 0, "a script runs the same with and without --json")
        XCTAssertEqual(result.standardOutput, "", "nothing on standard output")
        XCTAssertEqual(try Data(contentsOf: sut.resultURL).count, 0, "the file is not touched")
    }

    func test_aSecondWrite_replacesTheFirst() throws {
        let sut = try makeSUT()

        _ = try sut.write("--int first 1")
        _ = try sut.write("--int second 2")

        let object = try sut.object()
        XCTAssertNil(object["first"], "the first object is gone")
        XCTAssertEqual(object["second"] as? Int, 2, "the second is the result")
    }

    func test_aMistake_isStatusTwoAndLeavesTheFileAlone() throws {
        let sut = try makeSUT()
        try "only\ttwo\n".write(to: sut.file("rows"), atomically: true, encoding: .utf8)
        let cases = [
            "--int n notanumber",
            "--rows w file:str,line:int \"$ROWS\"",
            "--rows w file:str,line:float \"$ROWS\"",
            "--nonsense x",
            "--int onlykey"
        ]

        for body in cases {
            let result = try sut.write(body, rows: "rows")

            XCTAssertEqual(result.status, 2, "\(body): refused with 2")
            XCTAssertTrue(result.standardError.contains("devkit-result"), "\(body): the message names the helper")
            XCTAssertEqual(try Data(contentsOf: sut.resultURL).count, 0, "\(body): nothing half written")
        }
    }

    func test_anArgumentThatIsNotUTF8_becomesTheReplacementCharacter_andTheFileIsStillWrittenOnce() throws {
        let sut = try makeSUT()
        _ = try sut.write("--int before 1")
        let bad = "\"$(printf 'a\\377b')\""

        let value = try sut.write("--string note \(bad)")
        let valueObject = try sut.object()
        let key = try sut.write("--string \"$(printf 'k\\377')\" fine")
        let keyObject = try sut.object()
        let message = try sut.run("devkit_result_error environment \(bad)")
        let errorObject = try sut.object()

        XCTAssertEqual(value.status, 0, "a value is not a mistake: \(value.standardError)")
        XCTAssertEqual(valueObject["note"] as? String, "a\u{FFFD}b", "the bad byte becomes U+FFFD, as in a file")
        XCTAssertEqual(key.status, 0, "a key is not a mistake: \(key.standardError)")
        XCTAssertEqual(keyObject["k\u{FFFD}"] as? String, "fine", "the key the same")
        XCTAssertEqual(message.status, 0, "the error message of a script is not a mistake: \(message.standardError)")
        let error = try XCTUnwrap(errorObject["devkit_error"] as? [String: Any], "the reserved key")
        XCTAssertEqual(error["message"] as? String, "a\u{FFFD}b", "the message the same")
        XCTAssertFalse(value.standardError.contains("Traceback"), "no traceback: \(value.standardError)")
    }

    func test_error_writesTheReservedKey() throws {
        let sut = try makeSUT()

        let result = try sut.run("devkit_result_error environment 'compiled nothing'")

        XCTAssertEqual(result.status, 0, "the function itself succeeds: \(result.standardError)")
        let error = try XCTUnwrap(try sut.object()["devkit_error"] as? [String: Any], "the reserved key")
        XCTAssertEqual(error["kind"] as? String, "environment", "the kind")
        XCTAssertEqual(error["message"] as? String, "compiled nothing", "the message")
    }

    func test_withoutPython_theHelperFailsWithTwoAndSaysSo() throws {
        let sut = try makeSUT()

        let result = try sut.write("--int n 1", path: "/nonexistent")

        XCTAssertEqual(result.status, 2, "no python3, no result")
        XCTAssertTrue(result.standardError.contains("python3"), "the message names the missing tool")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let library: URL
        let resultURL: URL

        func file(_ name: String) -> URL { resultURL.deletingLastPathComponent().appendingPathComponent(name) }

        func object() throws -> [String: Any] {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: resultURL))
            return try XCTUnwrap(object as? [String: Any], "the result file is one JSON object")
        }

        func run(
            _ body: String, withResultVariable: Bool = true, path: String? = nil, extra: [String: String] = [:]
        ) throws -> Captured {
            var environment = EndToEndFixture.cleanEnvironment.merging(extra) { _, added in added }
            if withResultVariable { environment["DEVKIT_RESULT"] = resultURL.path }
            if let path { environment["PATH"] = path }
            let script = "set -u; . '\(library.path)'; \(body)"
            return try fixture.capture("/bin/bash", ["-c", script], environment: environment)
        }

        func write(
            _ arguments: String, rows: String? = nil, withResultVariable: Bool = true, path: String? = nil,
            extra: [String: String] = [:]
        ) throws -> Captured {
            var extra = extra
            if let rows { extra["ROWS"] = file(rows).path }
            return try run("devkit_result_write \(arguments)", withResultVariable: withResultVariable, path: path, extra: extra)
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let library = EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/lib/devkit-result.sh")
        let resultURL = fixture.directory.appendingPathComponent("result.json")
        XCTAssertTrue(
            FileManager.default.createFile(atPath: resultURL.path, contents: nil), "the result file exists, as devkit makes it")
        return SUT(fixture: fixture, library: library, resultURL: resultURL)
    }
}
