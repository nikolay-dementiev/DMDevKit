import XCTest
import Foundation

/// `devkit check-warnings <log>`: the warnings of a build log that point into the repository, and the proof that the build compiled.
/// The cases are those of the self-test of the script it comes from, run here on the built scripts.
final class CheckWarningsEndToEndTests: XCTestCase {
    func test_aLogIsJudgedByTheWarningsInItsOwnFiles_andByWhetherItCompiledAnything() throws {
        let rig = try makeRig()
        let c = rig.checkout
        let coloured = rig.compileSwiftPM(c) + "\n" + c
            + "/Sources/Lib/A.swift:3:5: \u{1B}[1;33mwarning: \u{1B}[1;39mvariable was never used\u{1B}[0;0m"
        let cases: [(name: String, log: String, status: Int32, text: String)] = [
            ("a warning in the checkout", [rig.compileXcode(c), rig.warning(c)].joined(separator: "\n"), 1,
                "Sources/Lib/A.swift:3:5: warning"),
            ("a clean build", rig.compileSwiftPM(c), 0, "no warning"),
            ("a build that compiled nothing", rig.namesOnly(c), 2, "compiled nothing"),
            ("a warning in a coloured log", coloured, 1, "Sources/Lib/A.swift:3:5: warning"),
            ("a warning outside the checkout", rig.compileXcode(c) + "\n/somewhere/else/Sources/X.swift:1:1: warning: x", 0, "no warning"),
            ("a warning in a dependency under .build",
                rig.compileXcode(c) + "\n\(c)/.build/checkouts/Dep/Sources/D.swift:1:1: warning: x", 0, "no warning"),
            ("a compile line that names no Swift file of the checkout",
                "SwiftCompile normal arm64 Compiling\\ nothing \(c)/Sources/Lib (in target 'Lib' from project 'Lib')\n" + rig.namesOnly(c),
                2, "compiled nothing"),
            ("only a dependency under .build compiled",
                "SwiftCompile normal arm64 \(c)/.build/checkouts/Dep/Sources/D.swift (in target 'Dep' from project 'Dep')\n"
                    + rig.namesOnly(c), 2, "compiled nothing"),
            ("a compile line that also names .build/ for its output",
                "/usr/bin/swift-frontend -frontend -c \(c)/Sources/Lib/A.swift -primary-file \(c)/Sources/Lib/A.swift "
                    + "-o \(c)/.build/debug/Lib.build/A.swift.o", 0, "no warning"),
            ("a compile line with an include path under .build/ before the source",
                "/usr/bin/swift-frontend -frontend -c -I \(c)/.build/debug/Modules -primary-file \(c)/Sources/Lib/A.swift "
                    + "-module-name Lib", 0, "no warning"),
            ("a note that quotes a warning",
                rig.compileXcode(c) + "\n\(c)/Sources/Lib/A.swift:9:1: note: the warning: is silenced here", 0, "no warning"),
            ("a warning that does not start the line", rig.compileXcode(c) + "\nsee " + rig.warning(c), 0, "no warning"),
            ("a compile line that names a folder of the checkout and a Swift file elsewhere",
                "SwiftCompile normal arm64 \(c)/Sources/Lib /somewhere/else/B.swift (in target 'Lib' from project 'Lib')\n"
                    + rig.namesOnly(c), 2, "compiled nothing"),
            ("a line that mentions SwiftCompile without starting with it",
                "echo SwiftCompile normal arm64 \(c)/Sources/Lib/A.swift\n" + rig.namesOnly(c), 2, "compiled nothing"),
            ("a log that never names the checkout", "Build succeeded", 2, "not a build of this checkout")
        ]

        for item in cases {
            let result = try rig.run(log: item.log)

            XCTAssertEqual(result.status, item.status, "\(item.name): the status; \(result.standardOutput)\(result.standardError)")
            XCTAssertTrue((result.standardOutput + result.standardError).contains(item.text),
                "\(item.name): says '\(item.text)': \(result.standardOutput)\(result.standardError)")
        }
    }

    func test_aWarningAfterAByteThatIsNotUTF8_isFound_whateverTheLocaleIs() throws {
        let rig = try makeRig()
        var log = Data((rig.compileSwiftPM(rig.checkout) + "\na byte ").utf8)
        log.append(0xFF)
        log.append(Data((" in the log\n" + rig.warning(rig.checkout) + "\n").utf8))

        let result = try rig.run(logBytes: log, locale: "en_US.UTF-8")

        XCTAssertEqual(result.status, 1, "the warning is found: \(result.standardOutput)\(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("Sources/Lib/A.swift:3:5: warning"), "and printed: \(result.standardOutput)")
    }

    func test_noLog_isStatusTwo() throws {
        let rig = try makeRig()

        let result = try rig.runScript([rig.fixture.directory.appendingPathComponent("no-such-log.txt").path])

        XCTAssertEqual(result.status, 2, "no log, no answer")
        XCTAssertTrue(result.standardError.contains("there is no log"), "the message says so: \(result.standardError)")
    }

    func test_aMistakeInTheArguments_isStatusTwoWithTheUsageLine() throws {
        let rig = try makeRig()
        let log = rig.fixture.directory.appendingPathComponent("log.txt").path
        try rig.compileSwiftPM(rig.checkout).write(toFile: log, atomically: true, encoding: .utf8)

        for arguments in [[], ["--self-test"], [log, "--no-such-option"], [log, "--expect-compiled"], ["--expect-compiled", "x"]] {
            let result = try rig.runScript(arguments)

            XCTAssertEqual(result.status, 2, "\(arguments): wrong usage")
            XCTAssertTrue(result.standardError.contains("usage: devkit check-warnings"), "\(arguments): the usage line: \(result.standardError)")
        }
    }

    func test_expectCompiled_namesATrackedFileThatTheLogDoesNotShowCompiled() throws {
        let rig = try makeRig()
        try "let b = 1\n".write(toFile: rig.checkout + "/Sources/Lib/B.swift", atomically: true, encoding: .utf8)
        try rig.git(["add", "-A", "-f"])

        let missing = try rig.run(log: rig.compileXcode(rig.checkout), extra: ["--expect-compiled", "Sources/Lib/*.swift"])
        let both = try rig.run(log: rig.compileXcode(rig.checkout) + "\n"
            + rig.compileXcode(rig.checkout).replacingOccurrences(of: "A.swift", with: "B.swift"),
            extra: ["--expect-compiled", "Sources/Lib/*.swift"])
        let noMatch = try rig.run(log: rig.compileXcode(rig.checkout), extra: ["--expect-compiled", "Nothing/*.swift"])

        XCTAssertEqual(missing.status, 1, "B.swift was never compiled: \(missing.standardOutput)\(missing.standardError)")
        XCTAssertTrue((missing.standardOutput + missing.standardError).contains("Sources/Lib/B.swift"), "the file is named")
        XCTAssertEqual(both.status, 0, "every tracked file compiled: \(both.standardOutput)\(both.standardError)")
        XCTAssertEqual(noMatch.status, 2, "a pathspec that matches nothing is a typo, not a pass")
        XCTAssertTrue(noMatch.standardError.contains("no tracked file"), "and says so: \(noMatch.standardError)")
    }

    func test_theResultFile_listsTheWarningsTheCountAndWhatWasMissing() throws {
        let rig = try makeRig()
        try "let b = 1\n".write(toFile: rig.checkout + "/Sources/Lib/B.swift", atomically: true, encoding: .utf8)
        try rig.git(["add", "-A", "-f"])

        _ = try rig.run(log: [rig.compileXcode(rig.checkout), rig.warning(rig.checkout)].joined(separator: "\n"),
            extra: ["--expect-compiled", "Sources/Lib/*.swift"])

        let result = try rig.result()
        let warnings = try XCTUnwrap(result["warnings"] as? [[String: Any]], "a list of warnings")
        XCTAssertEqual(warnings.count, 1, "one warning")
        XCTAssertEqual(warnings.first?["file"] as? String, "Sources/Lib/A.swift", "relative to the repository")
        XCTAssertEqual(warnings.first?["line"] as? Int, 3, "the line as a number")
        XCTAssertEqual(warnings.first?["column"] as? Int, 5, "the column as a number")
        XCTAssertEqual(warnings.first?["message"] as? String, "variable was never used", "the message")
        XCTAssertEqual(result["compiled"] as? Int, 1, "one Swift file of the checkout compiled")
        XCTAssertEqual(result["missing"] as? [String], ["Sources/Lib/B.swift"], "the tracked file that did not compile")
    }

    func test_aBuildThatCompiledNothing_leavesTheErrorOfAnEnvironmentInTheResultFile() throws {
        let rig = try makeRig()

        _ = try rig.run(log: rig.namesOnly(rig.checkout))

        let error = try XCTUnwrap(try rig.result()["devkit_error"] as? [String: Any], "the reserved key")
        XCTAssertEqual(error["kind"] as? String, "environment", "the build is what is wrong, not the call")
        XCTAssertTrue((error["message"] as? String ?? "").contains("compiled nothing"), "the message: \(String(describing: error["message"]))")
    }

    func test_underJSON_everyExitIsOneEnvelopeWhoseStatusFollowsTheExit() throws {
        let rig = try makeRig()
        let devkit = EndToEndFixture.devkitURL(for: Self.self)
        let cases: [(log: String, exit: Int, status: String, kind: String?)] = [
            (rig.compileSwiftPM(rig.checkout), 0, "ok", nil),
            ([rig.compileXcode(rig.checkout), rig.warning(rig.checkout)].joined(separator: "\n"), 1, "failure", nil),
            (rig.namesOnly(rig.checkout), 2, "usage", "environment")
        ]

        for item in cases {
            let log = rig.fixture.directory.appendingPathComponent("envelope-log.txt")
            try item.log.write(to: log, atomically: true, encoding: .utf8)

            let result = try rig.fixture.capture(devkit.path, ["--json", "check-warnings", log.path],
                in: URL(fileURLWithPath: rig.checkout), environment: rig.fixture.shimmedEnvironment())

            let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any],
                "exit \(item.exit): one JSON document: \(result.standardOutput)\(result.standardError)")
            XCTAssertEqual(envelope["exit"] as? Int, item.exit, "exit \(item.exit): the exit of the document")
            XCTAssertEqual(result.status, Int32(item.exit), "exit \(item.exit): the exit of the process")
            XCTAssertEqual(envelope["status"] as? String, item.status, "exit \(item.exit): the status")
            XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, item.kind, "exit \(item.exit): the kind of the error")
        }
    }

    // MARK: - Helpers

    private func makeRig() throws -> CheckWarningsRig {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try CheckWarningsRig(fixture: fixture, testCase: Self.self)
    }
}
