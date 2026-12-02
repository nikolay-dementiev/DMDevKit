import XCTest
import Foundation

/// `devkit check-warnings <log>`: the warnings of a build log that point into the repository, and the proof that the
/// build compiled.
/// The cases are those of the self-test of the script it comes from, run here on the built scripts.
final class CheckWarningsEndToEndTests: XCTestCase {
    func test_aLogIsJudgedByTheWarningsInItsOwnFiles_andByWhetherItCompiledAnything() throws {
        let rig = try makeRig()
        let root = rig.checkout
        let coloured = rig.compileSwiftPM(root) + "\n" + root
            + "/Sources/Lib/A.swift:3:5: \u{1B}[1;33mwarning: \u{1B}[1;39mvariable was never used\u{1B}[0;0m"
        let cases = logCases(rig, root: root, coloured: coloured)

        for item in cases {
            let result = try rig.run(log: item.log)
            let output = result.standardOutput + result.standardError

            XCTAssertEqual(result.status, item.status, "\(item.name): the status; \(output)")
            XCTAssertTrue((result.standardOutput + result.standardError).contains(item.text),
                "\(item.name): says '\(item.text)': \(result.standardOutput)\(result.standardError)")
        }
    }

    func test_aWarningIndentedByBlanks_isFound_butNotOneAfterOtherText() throws {
        let rig = try makeRig()
        let root = rig.checkout
        let colour = "\u{1B}[1;33mwarning: \u{1B}[1;39mvariable was never used\u{1B}[0;0m"
        let cases = [
            ("four spaces", "    "), ("a tab", "\t"), ("spaces and a tab", "  \t ")
        ]

        for (name, blanks) in cases {
            let result = try rig.run(log: rig.compileSwiftPM(root) + "\n" + blanks + root + "/Sources/Lib/A.swift:3:5: " + colour)

            let output = result.standardOutput + result.standardError
            XCTAssertEqual(result.status, 1, "\(name): the warning of a Swift 6.4 log is found: \(output)")
            XCTAssertTrue(result.standardOutput.contains("Sources/Lib/A.swift:3:5: warning"), "\(name): and printed")
        }
        let quoted = try rig.run(log: rig.compileSwiftPM(root) + "\n  see " + rig.warning(root))
        XCTAssertEqual(quoted.status, 0, "other text before the path is still no warning: \(quoted.standardOutput)")
    }

    func test_theManifestOfThePackage_isNotACompiledSourceOfTheBuild() throws {
        let rig = try makeRig()
        let root = rig.checkout
        let compile = "/usr/bin/swift-frontend -frontend -c -primary-file "
        let logs = [
            "warning: 'tiny': " + compile + root + "/Package.swift -module-name Tiny",
            compile + root + "/Package@swift-6.0.swift -module-name Tiny"
        ]

        for log in logs {
            let result = try rig.run(log: log + "\n" + rig.namesOnly(root))

            XCTAssertEqual(result.status, 2, "a log with the manifest as its only compile line: \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("compiled nothing"), "and says so: \(result.standardError)")
        }
        let withSource = try rig.run(log: logs[0] + "\n" + rig.compileSwiftPM(root))
        XCTAssertEqual(withSource.status, 0, "the manifest beside a real source does not hide that the source compiled")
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

    func test_aWarningWhoseMessageHoldsAByteThatIsNotUTF8_isInTheResultFileWithTheReplacementCharacter() throws {
        let rig = try makeRig()
        var log = Data((rig.compileSwiftPM(rig.checkout) + "\n" + rig.checkout + "/Sources/Lib/A.swift:3:5: warning: bad ").utf8)
        log.append(0xFF)
        log.append(Data(" byte\n".utf8))

        let result = try rig.run(logBytes: log)

        XCTAssertEqual(result.status, 1, "a warning is status 1 with the result file as well: \(result.standardError)")
        let warnings = try XCTUnwrap(try rig.result()["warnings"] as? [[String: Any]], "the warning is in the result")
        XCTAssertEqual(warnings.first?["message"] as? String, "bad \u{FFFD} byte", "the bad byte becomes U+FFFD, as in the text")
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

        let mistakes = [[], ["--self-test"], [log, "--no-such-option"], [log, "--expect-compiled"], ["--expect-compiled", "x"]]
        for arguments in mistakes {
            let result = try rig.runScript(arguments)

            XCTAssertEqual(result.status, 2, "\(arguments): wrong usage")
            let line = result.standardError
            XCTAssertTrue(line.contains("usage: devkit check-warnings"), "\(arguments): the usage line: \(line)")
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
        let message = error["message"] as? String ?? ""
        XCTAssertTrue(message.contains("compiled nothing"), "the message: \(message)")
    }

    func test_underJSON_everyExitIsOneEnvelopeWhoseStatusFollowsTheExit() throws {
        let rig = try makeRig()
        let devkit = EndToEndFixture.devkitURL(for: Self.self)
        let warned = [rig.compileXcode(rig.checkout), rig.warning(rig.checkout)].joined(separator: "\n")
        let cases = [
            ExitCase(log: rig.compileSwiftPM(rig.checkout), exit: 0, status: "ok", kind: nil),
            ExitCase(log: warned, exit: 1, status: "failure", kind: nil),
            ExitCase(log: rig.namesOnly(rig.checkout), exit: 2, status: "usage", kind: "environment")
        ]

        for item in cases {
            let log = rig.fixture.directory.appendingPathComponent("envelope-log.txt")
            try item.log.write(to: log, atomically: true, encoding: .utf8)

            let result = try rig.fixture.capture(
                devkit.path, ["--json", "check-warnings", log.path],
                in: URL(fileURLWithPath: rig.checkout), environment: rig.fixture.shimmedEnvironment())

            let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
            let envelope = try XCTUnwrap(
                document as? [String: Any],
                "exit \(item.exit): one JSON document: \(result.standardOutput)\(result.standardError)")
            XCTAssertEqual(envelope["exit"] as? Int, item.exit, "exit \(item.exit): the exit of the document")
            XCTAssertEqual(result.status, Int32(item.exit), "exit \(item.exit): the exit of the process")
            XCTAssertEqual(envelope["status"] as? String, item.status, "exit \(item.exit): the status")
            XCTAssertEqual(
                (envelope["error"] as? [String: Any])?["kind"] as? String, item.kind, "exit \(item.exit): the kind of the error")
        }
    }

    // MARK: - Helpers

    /// The canned logs, each with the status and the sentence it must get.
    private func logCases(_ rig: CheckWarningsRig, root: String, coloured: String) -> [Case] {
        let compiledNothing = "compiled nothing"
        let warningText = "Sources/Lib/A.swift:3:5: warning"
        let outside = "\n/somewhere/else/Sources/X.swift:1:1: warning: x"
        let dependency = "\n\(root)/.build/checkouts/Dep/Sources/D.swift:1:1: warning: x"
        let namesNoSwiftFile = "SwiftCompile normal arm64 Compiling\\ nothing \(root)/Sources/Lib "
            + "(in target 'Lib' from project 'Lib')\n"
        let onlyDependency = "SwiftCompile normal arm64 \(root)/.build/checkouts/Dep/Sources/D.swift "
            + "(in target 'Dep' from project 'Dep')\n"
        let outputUnderBuild = "/usr/bin/swift-frontend -frontend -c \(root)/Sources/Lib/A.swift "
            + "-primary-file \(root)/Sources/Lib/A.swift -o \(root)/.build/debug/Lib.build/A.swift.o"
        let includeUnderBuild = "/usr/bin/swift-frontend -frontend -c -I \(root)/.build/debug/Modules "
            + "-primary-file \(root)/Sources/Lib/A.swift -module-name Lib"
        let quotedNote = "\n\(root)/Sources/Lib/A.swift:9:1: note: the warning: is silenced here"
        let folderAndElsewhere = "SwiftCompile normal arm64 \(root)/Sources/Lib /somewhere/else/B.swift "
            + "(in target 'Lib' from project 'Lib')\n"
        let cases: [Case] = [
            Case(name: "a warning in the checkout",
                 log: [rig.compileXcode(root), rig.warning(root)].joined(separator: "\n"), status: 1, text: warningText),
            Case(name: "a clean build", log: rig.compileSwiftPM(root), status: 0, text: "no warning"),
            Case(name: "a build that compiled nothing", log: rig.namesOnly(root), status: 2, text: compiledNothing),
            Case(name: "a warning in a coloured log", log: coloured, status: 1, text: warningText),
            Case(name: "a warning outside the checkout", log: rig.compileXcode(root) + outside, status: 0, text: "no warning"),
            Case(name: "a warning in a dependency under .build", log: rig.compileXcode(root) + dependency, status: 0,
                 text: "no warning"),
            Case(name: "a compile line that names no Swift file of the checkout",
                 log: namesNoSwiftFile + rig.namesOnly(root), status: 2, text: compiledNothing),
            Case(name: "only a dependency under .build compiled",
                 log: onlyDependency + rig.namesOnly(root), status: 2, text: compiledNothing),
            Case(name: "a compile line that also names .build/ for its output", log: outputUnderBuild, status: 0,
                 text: "no warning"),
            Case(name: "a compile line with an include path under .build/ before the source", log: includeUnderBuild,
                 status: 0, text: "no warning"),
            Case(name: "a note that quotes a warning", log: rig.compileXcode(root) + quotedNote, status: 0,
                 text: "no warning"),
            Case(name: "a warning that does not start the line",
                 log: rig.compileXcode(root) + "\nsee " + rig.warning(root), status: 0, text: "no warning"),
            Case(name: "a compile line that names a folder of the checkout and a Swift file elsewhere",
                 log: folderAndElsewhere + rig.namesOnly(root), status: 2, text: compiledNothing),
            Case(name: "a line that mentions SwiftCompile without starting with it",
                 log: "echo SwiftCompile normal arm64 \(root)/Sources/Lib/A.swift\n" + rig.namesOnly(root), status: 2,
                 text: compiledNothing),
            Case(name: "a log that never names the checkout", log: "Build succeeded", status: 2,
                 text: "not a build of this checkout")
        ]
        return cases
    }

    private struct Case {
        let name: String
        let log: String
        let status: Int32
        let text: String
    }

    private struct ExitCase {
        let log: String
        let exit: Int
        let status: String
        let kind: String?
    }

    private func makeRig() throws -> CheckWarningsRig {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try CheckWarningsRig(fixture: fixture, testCase: Self.self)
    }
}
