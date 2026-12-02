import XCTest
import Foundation

/// How `check-warnings` reads the names of the files a build compiled: a compiled file is a whole token of a compile line,
/// and `--expect-compiled` wants the whole path of a tracked file under the checkout, spelled as the repository spells it.
final class CheckWarningsCompiledNamesEndToEndTests: XCTestCase {
    private let compilerCall = "/usr/bin/swift-frontend -frontend -c -primary-file "

    func test_aCompiledFile_isAWholeTokenOfTheLine_notTheStartOfOne() throws {
        let rig = try makeRig()
        let root = rig.checkout
        let logs = [
            ("an output file named after the source", compilerCall + "/elsewhere/A.swift -o " + root + "/build/A.swift.o"),
            ("a module file", compilerCall + "/elsewhere/A.swift -emit-module-path " + root + "/build/Lib.swiftmodule")
        ]

        for (name, log) in logs {
            let result = try rig.run(log: log)

            XCTAssertEqual(result.status, 2, "\(name): the build compiled nothing of the checkout: \(result.standardOutput)")
            XCTAssertTrue(result.standardError.contains("compiled nothing"), "\(name): and says so: \(result.standardError)")
        }
        let endOfLine = try rig.run(log: compilerCall + root + "/Sources/Lib/A.swift")
        let quoted = try rig.run(log: compilerCall + "\"" + root + "/Sources/Lib/A.swift\" -o x")
        XCTAssertEqual(endOfLine.status, 0, "a name that ends the line is compiled: \(endOfLine.standardError)")
        XCTAssertEqual(quoted.status, 0, "a name that a quote ends is compiled: \(quoted.standardError)")
    }

    func test_expectCompiled_wantsTheWholePathUnderTheCheckout_notTheEndOfAnyPath() throws {
        let rig = try makeRig()
        let root = rig.checkout
        try "let b = 1\n".write(toFile: root + "/Sources/Lib/B.swift", atomically: true, encoding: .utf8)
        try rig.git(["add", "-A", "-f"])
        let target = "(in target 'Lib' from project 'Lib')"
        let lines = [
            ("a dependency file with the same tail",
                "SwiftCompile normal arm64 " + root + "/.build/checkouts/Dep/Sources/Lib/B.swift " + target),
            ("another tree whose path ends the same",
                "SwiftCompile normal arm64 /other" + root + "/Sources/Lib/B.swift " + target)
        ]

        for (name, line) in lines {
            let result = try rig.run(
                log: rig.compileXcode(root) + "\n" + line, extra: ["--expect-compiled", "Sources/Lib/B.swift"])

            XCTAssertEqual(result.status, 1, "\(name): B.swift of the checkout was not compiled: \(result.standardOutput)")
            XCTAssertTrue(result.standardOutput.contains("Sources/Lib/B.swift"), "\(name): and the file is named")
        }
        let compiled = try rig.run(
            log: rig.compileXcode(root) + "\n" + "SwiftCompile normal arm64 " + root + "/Sources/Lib/B.swift " + target,
            extra: ["--expect-compiled", "Sources/Lib/B.swift"])
        XCTAssertEqual(compiled.status, 0, "the file itself compiled: \(compiled.standardOutput)\(compiled.standardError)")
    }

    func test_expectCompiled_findsATrackedFileWhoseNameHasLettersThatAreNotASCII() throws {
        let rig = try makeRig()
        let root = rig.checkout
        try "let c = 1\n".write(toFile: root + "/Sources/Lib/Caf\u{00E9}.swift", atomically: true, encoding: .utf8)
        try rig.git(["config", "core.quotePath", "true"])
        try rig.git(["add", "-A", "-f"])
        let log = rig.compileXcode(root) + "\n"
            + "SwiftCompile normal arm64 " + root + "/Sources/Lib/Caf\u{00E9}.swift (in target 'Lib' from project 'Lib')"

        let result = try rig.run(log: log, extra: ["--expect-compiled", "Sources/Lib/*.swift"])

        XCTAssertEqual(result.status, 0, "git prints the name quoted unless it is asked not to: \(result.standardOutput)")
        XCTAssertFalse(result.standardOutput.contains("\\303"), "no quoted name reaches the report: \(result.standardOutput)")
    }

    func test_aCompiledFile_isUnderTheRootItself_notUnderTheRootInsideAnotherPath() throws {
        let rig = try makeRig()
        let root = rig.checkout
        let target = "(in target 'Lib' from project 'Lib')"

        let archive = try rig.run(log: "SwiftCompile normal arm64 /archive" + root + "/Sources/Lib/A.swift " + target)

        XCTAssertEqual(
            archive.status, 2, "a copy of the path under another folder is not this checkout: \(archive.standardOutput)")
        XCTAssertTrue(archive.standardError.contains("compiled nothing"), "and says so: \(archive.standardError)")
        let starts = [
            ("a blank", "SwiftCompile normal arm64 " + root + "/Sources/Lib/A.swift " + target),
            ("a tab", "SwiftCompile normal arm64\t" + root + "/Sources/Lib/A.swift " + target),
            ("a quote", "SwiftCompile normal arm64 \"" + root + "/Sources/Lib/A.swift\" " + target),
            ("the link form of the root", "SwiftCompile normal arm64 " + rig.physical + "/Sources/Lib/A.swift " + target)
        ]
        for (name, line) in starts {
            let result = try rig.run(log: line)

            XCTAssertEqual(result.status, 0, "\(name) before the path: the file is compiled: \(result.standardError)")
        }
    }

    func test_expectCompiled_isNotChangedByTheGitVariablesTheCallerHad() throws {
        let rig = try makeRig()
        let root = rig.checkout
        try "let b = 1\n".write(toFile: root + "/Sources/Lib/B.swift", atomically: true, encoding: .utf8)
        try rig.git(["add", "-A", "-f"])
        let index = rig.fixture.directory.appendingPathComponent("other-index").path
        let made = try rig.fixture.capture("/usr/bin/env", ["GIT_INDEX_FILE=" + index, "git", "add", "-f", "Sources/Lib/A.swift"],
            in: URL(fileURLWithPath: root))
        XCTAssertEqual(made.status, 0, "an index that holds only A.swift: \(made.standardError)")

        let result = try rig.run(
            log: rig.compileXcode(root), extra: ["--expect-compiled", "Sources/Lib/*.swift"],
            environment: ["GIT_INDEX_FILE": index])

        XCTAssertEqual(result.status, 1, "the files of the checkout are the files of its own index: \(result.standardOutput)")
        XCTAssertTrue(result.standardOutput.contains("Sources/Lib/B.swift"), "B.swift is missing: \(result.standardOutput)")
    }

    // MARK: - Helpers

    private func makeRig() throws -> CheckWarningsRig {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try CheckWarningsRig(fixture: fixture, testCase: Self.self)
    }
}
