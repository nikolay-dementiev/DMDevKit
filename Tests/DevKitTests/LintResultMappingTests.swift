import XCTest
import Foundation

/// The rows of the result of `lint` are keys of devkit, frozen at 1.0.0. They follow the json reporter of SwiftLint only through
/// this mapping, so a release of SwiftLint that renames a key changes the mapping and not the result.
final class LintResultMappingTests: XCTestCase {
    /// The json reporter of SwiftLint 0.65.1: one violation with a column and one without.
    private static let report = """
    [{"character":18,"file":"/repo/Sources/A.swift","line":2,"reason":"Force unwrapping should be avoided",\
    "rule_id":"force_unwrapping","severity":"Error","type":"Force Unwrapping"},\
    {"character":null,"file":"/repo/Sources/B.swift","line":1,"reason":"File should contain 400 lines or less",\
    "rule_id":"file_length","severity":"Warning","type":"File Length"}]
    """

    func test_theReportOfSwiftLint_isMappedToRowsWithCamelCaseKeys() throws {
        let sut = try makeSUT(report: Self.report)

        let result = try sut.map(files: "12", analyzed: nil)

        XCTAssertEqual(result.status, 0, "the report is mapped: \(result.standardError)")
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "one object: \(result.standardOutput)")
        XCTAssertEqual(object["files"] as? Int, 12, "the files that were linted")
        XCTAssertNil(object["analyzed"], "no analyzer, no key")
        let rows = try XCTUnwrap(object["violations"] as? [[String: Any]], "the violations are rows")
        XCTAssertEqual(rows.count, 2, "one row for each violation")
        XCTAssertEqual(rows[0]["file"] as? String, "/repo/Sources/A.swift", "the file")
        XCTAssertEqual(rows[0]["line"] as? Int, 2, "the line")
        XCTAssertEqual(rows[0]["column"] as? Int, 18, "the column is the character of SwiftLint")
        XCTAssertEqual(rows[0]["severity"] as? String, "error", "severity is error or warning, in lower case")
        XCTAssertEqual(rows[0]["rule"] as? String, "force_unwrapping", "the rule is the rule_id of SwiftLint")
        XCTAssertEqual(rows[0]["message"] as? String, "Force unwrapping should be avoided", "the message is the reason")
        XCTAssertTrue(rows[1]["column"] is NSNull, "a violation without a column has a null column")
        XCTAssertEqual(rows[1]["severity"] as? String, "warning", "the other severity")
    }

    func test_theAnalyzedCount_isWrittenOnlyWhenTheAnalyzerRan() throws {
        let sut = try makeSUT(report: "[]")

        let result = try sut.map(files: "3", analyzed: "2")

        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
            "one object: \(result.standardOutput)")
        XCTAssertEqual(object["analyzed"] as? Int, 2, "the files of the analyzer")
        XCTAssertEqual((object["violations"] as? [Any])?.count, 0, "no violation, no row")
    }

    func test_aReportThatIsNotAnArrayOfObjects_isStatusTwo() throws {
        let sut = try makeSUT(report: "{\"not\":\"an array\"}")

        let result = try sut.map(files: "1", analyzed: nil)

        XCTAssertEqual(result.status, 2, "the report is not a report of SwiftLint")
        XCTAssertEqual(result.standardOutput, "", "no half of a result")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let script: URL
        let reportFile: URL

        func map(files: String, analyzed: String?) throws -> Captured {
            let tail = analyzed.map { [$0] } ?? []
            return try fixture.capture("/usr/bin/env", ["python3", "-I", script.path, reportFile.path, files] + tail,
                in: repository)
        }
    }

    private func makeSUT(report: String) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        let reportFile = repository.appendingPathComponent("report.json")
        try report.write(to: reportFile, atomically: true, encoding: .utf8)
        return SUT(fixture: fixture, repository: repository,
            script: EndToEndFixture.resourceFolder(for: Self.self).appendingPathComponent("Scripts/lib/lint-result.py"),
            reportFile: reportFile)
    }
}
