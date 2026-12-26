import XCTest
import Foundation

/// `devkit coverage-gate` on synthetic `xccov` reports: a stand-in `xcrun` prints the report a test builds, so no Xcode
/// is needed. A function is written `(name, executable, covered)`; the totals of a file are the sums of its functions.
final class CoverageGateEndToEndTests: XCTestCase {
    // MARK: - The exit contract

    func test_theStatusOfEveryReport_is0At100Percent_1BelowTheFloor_and2WhenNothingWasMeasured() throws {
        let rows: [Row] = [
            Row(name: "100 percent", json: Report.full.json, status: 0),
            Row(name: "50 percent", json: Report.half.json, status: 1),
            Row(name: "target absent", json: Report(target: "Other").json, status: 2),
            Row(name: "zero lines", json: Report.zero.json, status: 2),
            Row(name: "missing keys",
                json: #"{"targets":[{"name":"Lib","files":[{"name":"A.swift","path":"/w/A.swift"}]}]}"#, status: 2),
            Row(name: "no JSON", json: "not json", status: 2),
            Row(name: "framework", json: Report(target: "Lib.framework").json, status: 0),
            Row(name: "two targets", json: Report.twoTargets, status: 2),
            Row(name: "Lib with LibTests beside it", json: Report.withTests, status: 0)
        ]
        for row in rows {
            let result = try makeSUT(report: row.json).run()

            XCTAssertEqual(result.status, row.status, "\(row.name): \(result.standardError)")
            XCTAssertFalse(result.standardError.contains("Traceback"), "\(row.name): no traceback")
        }
    }

    func test_aFailingXccov_isStatus2WithItsWordsAndTheXcodeHint() throws {
        let sut = try makeSUT(report: "", xcrunBody: "echo 'Error: no coverage' >&2\nexit 1\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 2, "no measurement")
        XCTAssertTrue(result.standardError.contains("xccov could not read a coverage report from"),
            "the message: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("-enableCodeCoverage YES"), "the hint: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Error: no coverage"), "xccov's own words: \(result.standardError)")
    }

    func test_aSecondArgument_isAUsageError_notAFloor() throws {
        let sut = try makeSUT(report: Report.half.json)

        let result = try sut.run(["Fake.xcresult", "0"])

        XCTAssertEqual(result.status, 2, "the floor comes from devkit.conf alone")
        XCTAssertTrue(result.standardError.contains("usage: devkit coverage-gate <result bundle>"),
            "the usage: \(result.standardError)")
    }

    func test_aMissingBundle_isStatus2BeforeXccovRuns() throws {
        let sut = try makeSUT(report: Report.full.json, xcrunBody: "touch \"$0.called\"\n")

        let result = try sut.run(["Gone.xcresult"])

        XCTAssertEqual(result.status, 2, "no bundle")
        XCTAssertTrue(result.standardError.contains("no result bundle at"), "the message: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.fixture.shimDirectory.path + "/xcrun.called"),
            "xcrun is not called")
    }

    // MARK: - Settings

    func test_aFloorBelow90OrNoNumber_andAMissingTarget_areStatus2NamingTheSetting() throws {
        for line in ["COVERAGE_FLOOR=89", "COVERAGE_FLOOR=abc", "COVERAGE_FLOOR=", ""] {
            let result = try makeSUT(report: Report.full.json, conf: "COVERAGE_TARGET=\"Lib\"\n\(line)\n").run()

            XCTAssertEqual(result.status, 2, "'\(line)'")
            XCTAssertTrue(result.standardError.contains("COVERAGE_FLOOR"), "'\(line)': \(result.standardError)")
        }
        let noTarget = try makeSUT(report: Report.full.json, conf: "COVERAGE_FLOOR=90\n").run()
        XCTAssertEqual(noTarget.status, 2, "a target is required")
        XCTAssertTrue(noTarget.standardError.contains("COVERAGE_TARGET"), "the setting is named: \(noTarget.standardError)")
    }

    func test_aSettingsFileThatEndsTheShell_isStatus2_notAPass() throws {
        let rows = [
            "COVERAGE_TARGET=\"$MISSING_NAME\"\nCOVERAGE_FLOOR=90\n",
            "COVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=90\nexit 0\n"
        ]
        for conf in rows {
            let result = try makeSUT(report: Report.full.json, conf: conf).run()

            XCTAssertEqual(result.status, 2, "nothing was measured: \(conf) \(result.standardError)")
        }
    }

    func test_aFloorAbove100_isStatus2_notAFinding() throws {
        for floor in ["990", "100.5", "99999999999999999999"] {
            let result = try makeSUT(report: Report.full.json, conf: "COVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=\(floor)\n").run()

            XCTAssertEqual(result.status, 2, "\(floor): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("COVERAGE_FLOOR"), "\(floor): \(result.standardError)")
        }
    }

    func test_aModuleOfTheCallersPythonPath_isNotLoaded_soItCannotTurnAPassIntoAFinding() throws {
        let sut = try makeSUT(report: Report.full.json)
        let modules = sut.fixture.directory.appendingPathComponent("modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try "raise RuntimeError('broken')\n".write(to: modules.appendingPathComponent("fractions.py"), atomically: true,
            encoding: .utf8)

        let result = try sut.run(environment: ["PYTHONPATH": modules.path])

        XCTAssertEqual(result.status, 0, "100 percent stays a pass: \(result.standardError)")
    }

    func test_aTargetWithNoExecutableLine_saysSo() throws {
        let result = try makeSUT(report: Report.zero.json).run()

        XCTAssertTrue(result.standardError.contains("has no executable lines in the report"),
            "the reason is named, not only the status: \(result.standardError)")
    }

    func test_theTestTargetBesideTheLibrary_countsNothing() throws {
        let result = try makeSUT(report: Report.withTests).run()

        XCTAssertTrue(result.standardOutput.contains("(100 of 100)"),
            "the numbers of Lib alone: \(result.standardOutput)")
    }

    func test_underJSON_aReportThatCannotBeJudged_isAnEnvironmentError() throws {
        let sut = try makeSUT(report: "not json")

        let result = try sut.run(["Fake.xcresult"], flags: ["--json"])

        let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any])
        XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "environment",
            "the call was right: \(result.standardOutput)")
    }

    func test_underJSON_aMissingOrARefusedSetting_isAConfigurationError() throws {
        for conf in ["COVERAGE_FLOOR=90\n", "COVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=90\nUNKNOWN_SETTING=1\n",
            "COVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=50\n"] {
            let result = try makeSUT(report: Report.full.json, conf: conf).run(flags: ["--json"])

            let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
            let envelope = try XCTUnwrap(parsed as? [String: Any])
            XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
                "the settings are what is wrong: \(result.standardOutput)")
        }
    }

    func test_underJSON_anExclusionThatCannotBeRead_isAConfigurationError() throws {
        let sut = try makeSUT(report: Report.full.json, extra: "COVERAGE_EXCLUDE_TYPES=(\"NoReason\")\n")

        let result = try sut.run(flags: ["--json"])

        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(parsed as? [String: Any])
        XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
            "the value in devkit.conf is what is wrong: \(result.standardOutput)")
    }

    // MARK: - Targets

    func test_theNumberOfMatchingTargets_mustBeOne_andTheMessageNamesThem() throws {
        let none = try makeSUT(report: Report(target: "Other").json).run()
        let two = try makeSUT(report: Report.twoTargets).run()

        XCTAssertTrue(none.standardError.contains("the report has 0 targets named Lib, not one. Targets: Other."),
            "none: \(none.standardError)")
        XCTAssertTrue(two.standardError.contains("the report has 2 targets named Lib, not one. Targets: Lib, Lib.framework."),
            "two: \(two.standardError)")
    }

    // MARK: - Exclusions

    func test_anExcludedFile_isLeftOutWithItsReason_andOnlyThatPath() throws {
        let report = Report(files: [File("A.swift", [Function("A.run()", 50, 50)]),
            File("UI/P.swift", [Function("P.render()", 20, 0)]),
            File("Other/P.swift", [Function("Q.go()", 10, 10)])])

        let result = try makeSUT(report: report.json, extra: "COVERAGE_EXCLUDE_FILES=(\"UI/P.swift|why\")\n").run()

        XCTAssertEqual(result.status, 0, "the excluded file does not count: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.hasPrefix("coverage-gate: Lib 100.00 % of lines (60 of 60), floor 90 %.\n"),
            "the other file of that name still counts: \(result.standardOutput)")
        XCTAssertTrue(result.standardOutput.contains("  left out: UI/P.swift (20 lines): why\n"),
            "the reason is printed: \(result.standardOutput)")
    }

    func test_anExclusionThatMatchesNothing_isStatus2() throws {
        let file = try makeSUT(report: Report.full.json, extra: "COVERAGE_EXCLUDE_FILES=(\"UI/Gone.swift|why\")\n").run()
        let type = try makeSUT(report: Report.full.json, extra: "COVERAGE_EXCLUDE_TYPES=(\"Gone|why\")\n").run()

        XCTAssertEqual(file.status, 2, "a file exclusion cannot outlive its file")
        XCTAssertTrue(file.standardError.contains("the excluded file UI/Gone.swift is not in the report. Remove its exclusion."),
            "the file is named: \(file.standardError)")
        XCTAssertEqual(type.status, 2, "a type exclusion cannot outlive its type")
        XCTAssertTrue(type.standardError.contains("the excluded type Gone has no function in the report. Remove its exclusion."),
            "the type is named: \(type.standardError)")
    }

    func test_anExcludedType_leavesOutItsFunctionsOnly_andItsNameIsNoPattern() throws {
        let report = Report(files: [File("A.swift", [Function("A.run()", 50, 50)]), File("V.swift", [Function("V.view()", 10, 10),
            Function("closure #1 in BlurPreview.body.getter", 20, 0), Function("static BlurPreview.previews.getter", 20, 0),
            Function("NotBlurPreview.x()", 5, 0), Function("BlurPreviewHelper.y()", 5, 0)])])

        let excluded = try makeSUT(report: report.json, extra: "COVERAGE_EXCLUDE_TYPES=(\"BlurPreview|why\")\n").run()
        let pattern = try makeSUT(report: report.json, extra: "COVERAGE_EXCLUDE_TYPES=(\"B.urPreview|why\")\n").run()

        XCTAssertEqual(excluded.status, 1, "60 of 70 is under 90")
        XCTAssertTrue(excluded.standardOutput.contains("(60 of 70)"), "the two other types stay: \(excluded.standardOutput)")
        XCTAssertTrue(excluded.standardOutput.contains("  left out: 40 lines of the functions of BlurPreview: why\n"),
            "the reason is printed: \(excluded.standardOutput)")
        XCTAssertEqual(pattern.status, 2, "a dot in a type name has no meaning, so it matches nothing: \(pattern.standardError)")
    }

    // MARK: - Counting and verdict

    func test_aFileWithLinesAndNoFunctionList_isStatus2() throws {
        let json = #"{"targets":[{"name":"Lib","files":[{"name":"A.swift","path":"/w/A.swift","executableLines":10,"#
            + #""coveredLines":10}]}]}"#

        let result = try makeSUT(report: json).run()

        XCTAssertEqual(result.status, 2, "no list to count from")
        XCTAssertTrue(result.standardError.contains("the report lists no functions for A.swift."),
            "the file is named: \(result.standardError)")
    }

    func test_theVerdictComparesExactly_notTheRoundedNumberThatIsPrinted() throws {
        let halves = [File("A.swift", [Function("a", 50, 50)]), File("B.swift", [Function("b", 50, 40)])]
        let edge = try makeSUT(report: Report(files: halves).json).run()
        let rounded = try makeSUT(report: Report(files: [File("R.swift", [Function("R.big()", 25000, 22499)])]).json).run()

        XCTAssertEqual(edge.status, 0, "at the floor exactly: passes")
        XCTAssertEqual(rounded.status, 1, "89.996 percent is under 90")
        XCTAssertTrue(rounded.standardOutput.contains("90.00 %"), "the printed number is rounded: \(rounded.standardOutput)")
        XCTAssertTrue(rounded.standardError.contains("coverage-gate: below the floor of 90 %."),
            "the finding: \(rounded.standardError)")
    }

    // MARK: - Output

    func test_belowTheFloor_theFilesWithMissingLinesAreListed_andOnlyThose() throws {
        let result = try makeSUT(report: Report.half.json).run()

        XCTAssertEqual(result.standardOutput,
            "coverage-gate: Lib 50.00 % of lines (50 of 100), floor 90 %.\n  B.swift: 50 of 50 lines not covered\n",
            "the verdict line, then the files with missing lines")
        XCTAssertEqual(result.standardError, "coverage-gate: below the floor of 90 %.\n", "the finding on standard error")
    }

    func test_fileTotalsThatDifferFromTheFunctionSums_areShownInOneMoreLine() throws {
        var report = Report.full
        report.fileTotals = ["A.swift": (60, 55)]

        let differs = try makeSUT(report: report.json).run()
        let same = try makeSUT(report: Report.full.json).run()

        XCTAssertTrue(differs.standardOutput.contains("\n  the files' own totals say 105 of 110\n"),
            "the other basis: \(differs.standardOutput)")
        XCTAssertFalse(same.standardOutput.contains("own totals"), "no line when the two agree: \(same.standardOutput)")
    }

    func test_noTemporaryFileStays() throws {
        let sut = try makeSUT(report: Report.half.json)
        let temporary = sut.fixture.directory.appendingPathComponent("tmp dir", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)

        let result = try sut.run(environment: ["TMPDIR": temporary.path])

        XCTAssertEqual(result.status, 1, "the run got as far as the verdict, so it made its temporary files")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: temporary.path), [], "the report is removed")
    }

    // MARK: - Helpers

    struct Row {
        let name: String
        let json: String
        let status: Int32
    }

    struct Function {
        let name: String
        let executable: Int
        let covered: Int

        init(_ name: String, _ executable: Int, _ covered: Int) {
            (self.name, self.executable, self.covered) = (name, executable, covered)
        }
    }

    struct File {
        let name: String
        let functions: [Function]

        init(_ name: String, _ functions: [Function]) {
            (self.name, self.functions) = (name, functions)
        }
    }

    struct Report {
        var target = "Lib"
        var files = [File("A.swift", [Function("A.run()", 50, 50)]), File("B.swift", [Function("B.go()", 50, 50)])]
        var fileTotals: [String: (Int, Int)] = [:]

        static let full = Report()
        static let half = Report(files: [File("A.swift", [Function("A.run()", 50, 50)]),
            File("B.swift", [Function("B.go()", 50, 0)])])
        static let zero = Report(files: [File("A.swift", [])])
        /// What a real report has: the tests are a target of their own, whose name begins like the library's.
        static var withTests: String {
            let tests = Report(target: "LibTests", files: [File("T.swift", [Function("T.run()", 100, 0)])]).targetObject
            return "{\"targets\":[\(Report().targetObject),\(tests)]}"
        }

        static var twoTargets: String {
            let one = Report().targetObject
            let two = Report(target: "Lib.framework").targetObject
            return "{\"targets\":[\(one),\(two)]}"
        }

        var targetObject: String {
            let entries = files.map { entry -> String in
                let name = entry.name
                let summed = (entry.functions.reduce(0) { $0 + $1.executable }, entry.functions.reduce(0) { $0 + $1.covered })
                let totals = fileTotals[name] ?? summed
                let list = entry.functions.map {
                    "{\"name\":\"\($0.name)\",\"executableLines\":\($0.executable),\"coveredLines\":\($0.covered)}"
                }
                let file = name.split(separator: "/").last.map(String.init) ?? name
                return "{\"name\":\"\(file)\",\"path\":\"/w/Sources/Lib/\(name)\",\"executableLines\":\(totals.0),"
                    + "\"coveredLines\":\(totals.1),\"functions\":[\(list.joined(separator: ","))]}"
            }
            return "{\"name\":\"\(target)\",\"files\":[\(entries.joined(separator: ","))]}"
        }

        var json: String { "{\"targets\":[\(targetObject)]}" }
    }

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(
            _ arguments: [String] = ["Fake.xcresult"],
            flags: [String] = [],
            environment: [String: String] = [:]
        ) throws -> Captured {
            try fixture.capture(devkit.path, flags + ["coverage-gate"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment(adding: environment))
        }
    }

    private func makeSUT(
        report: String,
        conf: String = "COVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=90\n",
        extra: String = "",
        xcrunBody: String? = nil
    ) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        try ("DEVKIT_CONF_VERSION=1\nSOURCE_DIR=\"Sources/Lib\"\n" + conf + extra)
            .write(to: repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: repository.appendingPathComponent("Fake.xcresult"),
            withIntermediateDirectories: true)
        try report.write(to: directory.appendingPathComponent("report.json"), atomically: true, encoding: .utf8)
        try fixture.writeShim(named: "xcrun", body: xcrunBody ?? "cat '\(directory.path)/report.json'\n")
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }
}
