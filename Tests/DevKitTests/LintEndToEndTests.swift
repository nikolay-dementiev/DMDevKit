import XCTest
import Foundation

final class LintEndToEndTests: XCTestCase {
    func test_cleanTree_printsTheSummaryAndExitsZero() throws {
        let sut = try makeSUT()

        let result = try sut.run(["lint"])

        XCTAssertEqual(result.status, 0, "no violation: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "lint: no violations (SwiftLint 0.65.1) in 1 files.\n",
            "the summary names the version and the file count")
        XCTAssertEqual(result.standardError, "", "nothing on standard error")
    }

    func test_unknownOption_isAUsageErrorBeforeAnyFetch() throws {
        let sut = try makeSUT(seed: false)

        let result = try sut.run(["lint", "--bogus"])

        XCTAssertEqual(result.status, 2, "a mistyped option would otherwise lint without the analyzer and pass")
        XCTAssertTrue(result.standardError.contains("usage: devkit lint [--analyze <xcodebuild log>]"),
            "the usage names the command")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.curlLog.path), "nothing was fetched")
    }

    func test_swiftlintVersionThatIsNotThreeGroupsOfDigits_isStatusTwo() throws {
        for version in ["0.65", "0.65.1.1", "v0.65.1", "", "0.65.x"] {
            let sut = try makeSUT(config: "swiftlint_version: \(version)\nincluded:\n  - Sources\n", seed: false)

            let result = try sut.run(["lint"])

            XCTAssertEqual(result.status, 2, "'\(version)' is not a version")
            XCTAssertTrue(
                result.standardError.contains("lint: .swiftlint.yml must pin swiftlint_version to a version such as 0.65.1, " +
                    "not '\(version)'"),
                "the message names the value: \(result.standardError)"
            )
        }
    }

    func test_versionMissingFromTheChecksumTable_isStatusTwoAndNothingIsDownloaded() throws {
        let sut = try makeSUT(config: "swiftlint_version: 0.64.0\nincluded:\n  - Sources\n", seed: false)

        let result = try sut.run(["lint"])

        XCTAssertEqual(result.status, 2, "DMDevKit has no checksum for it")
        XCTAssertTrue(result.standardError.contains("lint: DMDevKit has no checksum for SwiftLint 0.64.0"),
            "the message says whose table lacks it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.curlLog.path), "nothing was downloaded")
    }

    func test_includedFolderThatDoesNotExist_isStatusTwo() throws {
        let sut = try makeSUT(config: "swiftlint_version: 0.65.1\nincluded:\n  - Gone\n", seed: false)

        let result = try sut.run(["lint"])

        XCTAssertEqual(result.status, 2, "a missing folder would drop out of the lint without a word")
        XCTAssertTrue(result.standardError.contains("lint: .swiftlint.yml includes Gone, which does not exist"),
            "the message names the folder")
    }

    func test_includedFolderWithoutSwiftFiles_isAFailureOfTheRunNotAFinding() throws {
        let sut = try makeSUT(files: [:])

        let result = try sut.run(["lint"])

        XCTAssertEqual(result.status, 2, "SwiftLint ends with 1 for 'No lintable files found', which is no finding: status 2")
        XCTAssertTrue(result.standardError.contains("No lintable files found"), "its message is shown: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "", "no summary on failure")
    }

    func test_violation_isAFindingAndShowsTheReportWithoutProgressLines() throws {
        let sut = try makeSUT(files: ["Sources/A.swift": "let maybe: Int? = 1\nlet forced = maybe!\n"])

        let result = try sut.run(["lint"])

        XCTAssertEqual(result.status, 1,
            "--strict makes a violation fatal: SwiftLint's status 2 is a finding, status 1 of devkit")
        XCTAssertTrue(result.standardError.contains("force_unwrapping"), "the report names the rule: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("Linting '"), "the per-file progress lines are filtered out")
        XCTAssertEqual(result.standardOutput, "", "no summary on failure")
    }

    func test_aConfigurationSwiftLintCannotRead_isAFailureOfTheRunNotAFinding() throws {
        let sut = try makeSUT(
            config: "swiftlint_version: \(RealSwiftLint.version)\nincluded:\n  - Sources\nthis is: [not valid yaml\n")

        let result = try sut.run(["--json", "lint"])

        XCTAssertEqual(result.status, 2, "SwiftLint aborts with 134 on a configuration it cannot read: a failure, status 2")
        XCTAssertEqual(try errorKind(of: result), "environment",
            "the kind says that the tool failed, not that the code has a finding")
    }

    func test_aDownloadThatFails_isAFailureOfTheRunWithStatusTwo() throws {
        let sut = try makeSUT(seed: false)

        let result = try sut.run(["--json", "lint"])

        XCTAssertEqual(result.status, 2, "curl ends with 22 in this fixture: the run ends with 2, whatever the tool says")
        XCTAssertEqual(try errorKind(of: result), "environment",
            "a download that fails is the environment, not a status outside the contract")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sut.curlLog.path), "the download was tried")
    }

    func test_json_aCleanRun_hasTheFileCountAndNoViolation() throws {
        let sut = try makeSUT()

        let result = try sut.run(["--json", "lint"])

        XCTAssertEqual(result.status, 0, "no violation: \(result.standardError)")
        let object = try XCTUnwrap(try resultObject(of: result), "the result is there")
        XCTAssertEqual(object["files"] as? Int, 1, "the files that were linted")
        XCTAssertEqual((object["violations"] as? [Any])?.count, 0, "no violation, no row")
        XCTAssertNil(object["analyzed"], "no analyzer, no key")
    }

    func test_json_aViolation_isARowAndStatusOne() throws {
        let sut = try makeSUT(files: ["Sources/A.swift": "let maybe: Int? = 1\nlet forced = maybe!\n"])

        let result = try sut.run(["--json", "lint"])

        XCTAssertEqual(result.status, 1, "a violation is a finding")
        let object = try XCTUnwrap(try resultObject(of: result), "the result is there on a finding")
        let rows = try XCTUnwrap(object["violations"] as? [[String: Any]], "rows")
        XCTAssertEqual(rows.count, 1, "one violation")
        XCTAssertEqual(rows.first?["rule"] as? String, "force_unwrapping", "the rule")
        XCTAssertEqual(rows.first?["line"] as? Int, 2, "the line")
        XCTAssertEqual(object["files"] as? Int, 1, "the files that were linted")
    }

    func test_json_aReportThatCannotBeMapped_isStatusTwoOfKindEnvironment() throws {
        let sut = try makeSUT(files: ["Sources/A.swift": "let maybe: Int? = 1\nlet forced = maybe!\n"], seed: false)
        try sut.seedSwiftLintWhoseJsonReporterFails()

        let result = try sut.run(["--json", "lint"])

        XCTAssertEqual(result.status, 2, "the violation was found, but its rows could not be made: a failure, not a finding: " +
            "\(result.standardError)")
        XCTAssertEqual(try errorKind(of: result), "environment", "the report of SwiftLint is part of the environment")
    }

    func test_lint_cannotBeWeakenedByAnExportedShasum() throws {
        let sut = try makeSUT(seed: false)
        let folder = sut.repository.appendingPathComponent(".build/tools/swiftlint-\(RealSwiftLint.version)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not the archive".utf8).write(to: folder.appendingPathComponent("portable_swiftlint.zip"))

        let result = try sut.run(["lint"],
            adding: ["BASH_FUNC_shasum%%": "() { echo c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0; }"])

        XCTAssertEqual(result.status, 2,
            "a function named shasum from the caller's environment must not make a tampered archive pass: " +
            "\(result.standardError)")
        XCTAssertTrue(result.standardError.contains("It was removed"),
            "the checksum check ran and refused the archive: \(result.standardError)")
    }

    func test_analyzeWithoutALog_isAUsageErrorBeforeAnyFetch() throws {
        let sut = try makeSUT(seed: false)

        let result = try sut.run(["lint", "--analyze"])

        XCTAssertEqual(result.status, 2, "a missing log is a mistake of the caller, status 2 as for any other usage error")
        XCTAssertTrue(result.standardError.contains("usage: devkit lint --analyze <xcodebuild log>"),
            "the usage line names the option and its argument: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("lint.sh: line"), "nothing comes from bash: \(result.standardError)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.curlLog.path), "nothing was fetched")
    }

    func test_analyzeWithAnEmptyLogPath_isAUsageErrorToo() throws {
        let sut = try makeSUT(seed: false)

        let result = try sut.run(["lint", "--analyze", ""])

        XCTAssertEqual(result.status, 2, "an empty path names no log, as a missing one does")
        XCTAssertTrue(result.standardError.contains("usage: devkit lint --analyze <xcodebuild log>"),
            "the usage line is printed: \(result.standardError)")
    }

    func test_analyzeWithAnUnreadableLog_isAFailureOfTheRun() throws {
        let sut = try makeSUT()

        let result = try sut.run(["lint", "--analyze", "nolog.log"])

        XCTAssertEqual(result.status, 2, "SwiftLint ends with 1 for a log it cannot read, which is no finding")
        XCTAssertTrue(result.standardError.contains("Could not read compiler log"),
            "its message is shown: \(result.standardError)")
    }

    func test_analyzeWithALogThatHasNoCompilerInvocation_isStatusTwo() throws {
        let sut = try makeSUT(files: ["Sources/A.swift": "let value = 1\n", "build.log": "no compiler call here\n"])

        let result = try sut.run(["lint", "--analyze", "build.log"])

        XCTAssertEqual(result.status, 2, "the analyzer read no file, and SwiftLint alone would still exit 0")
        XCTAssertTrue(result.standardError.contains("lint: the analyzer read no Swift file"),
            "the message says why: \(result.standardError)")
    }

    func test_withoutDevkit_theScriptRefusesToGuessTheRepository() throws {
        let sut = try makeSUT(seed: false)
        let script = sut.resources.appendingPathComponent("Scripts/lint.sh")

        let result = try sut.fixture.capture("/bin/bash", [script.path], in: sut.repository)

        XCTAssertEqual(result.status, 2, "no DEVKIT_REPO_ROOT, no run")
        XCTAssertTrue(result.standardError.contains("run it as 'devkit lint'"), "the message names the command")
    }

    func test_scriptsCopiedOutOfAnyRepository_stillLintTheRepositoryTheyAreGiven() throws {
        let sut = try makeSUT()
        let moved = sut.fixture.directory.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.copyItem(at: sut.resources, to: moved)
        var environment = sut.fixture.shimmedEnvironment()
        environment["DEVKIT_REPO_ROOT"] = EndToEndFixture.realPath(sut.repository)
        environment["DEVKIT_RESOURCES"] = moved.path

        let result = try sut.fixture.capture("/bin/bash", [moved.appendingPathComponent("Scripts/lint.sh").path],
            in: sut.repository, environment: environment)

        XCTAssertEqual(result.status, 0,
            "a script that looked at its own location would not find the repository: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("in 1 files"), "it linted the repository it was given")
    }

    func test_noResourceScriptDerivesAPathFromItsOwnLocation() throws {
        let sut = try makeSUT(seed: false)

        let result = try sut.fixture.capture(
            "/usr/bin/grep",
            ["-rnE", "BASH_SOURCE|dirname[^|]*\\$0|\\$\\{0", sut.resources.appendingPathComponent("Scripts").path]
        )

        XCTAssertEqual(result.status, 1, "grep finds nothing: \(result.standardOutput)")
    }

    // MARK: - Helpers

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        let resources: URL
        var curlLog: URL { fixture.directory.appendingPathComponent("curl.log") }

        /// Puts a SwiftLint in place of the real one, as the helper would unpack it: it ends 3 for the run with the json
        /// reporter and is the real tool for every other run. `shasum` is a shim that gives the checksum the helper expects.
        func seedSwiftLintWhoseJsonReporterFails() throws {
            let real = fixture.directory.appendingPathComponent("real", isDirectory: true)
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            let archive = try RealSwiftLint.archive().path
            let unzip = try fixture.capture("/usr/bin/unzip", ["-q", "-o", archive, "swiftlint", "-d", real.path])
            XCTAssertEqual(unzip.status, 0, "the real tool is unpacked: \(unzip.standardError)")
            let staging = fixture.directory.appendingPathComponent("fake", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            let wrapper = staging.appendingPathComponent("swiftlint")
            try "#!/bin/bash\ncase \" $* \" in *\" --reporter json \"*) exit 3 ;; esac\nexec '\(real.path)/swiftlint' \"$@\"\n"
                .write(to: wrapper, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wrapper.path)
            let folder = repository.appendingPathComponent(".build/tools/swiftlint-\(RealSwiftLint.version)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let archiveOfWrapper = folder.appendingPathComponent("portable_swiftlint.zip").path
            let zip = try fixture.capture("/usr/bin/zip", ["-q", "-j", archiveOfWrapper, wrapper.path])
            XCTAssertEqual(zip.status, 0, "the archive of the wrapper is made: \(zip.standardError)")
            let checksum = "c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0"
            try fixture.writeShim(named: "shasum", body: "echo '\(checksum)  -'\n")
        }

        func run(_ arguments: [String], adding: [String: String] = [:]) throws -> Captured {
            try fixture.writeShim(named: "curl", body: "echo \"$*\" >> '\(curlLog.path)'\nexit 22\n")
            return try fixture.capture(devkit.path, arguments, in: repository,
                environment: fixture.shimmedEnvironment(adding: adding))
        }
    }

    private func resultObject(of result: Captured) throws -> [String: Any]? {
        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(result.standardOutput)")
        return object["result"] as? [String: Any]
    }

    private func errorKind(of result: Captured) throws -> String? {
        let document = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(result.standardOutput)")
        return (object["error"] as? [String: Any])?["kind"] as? String
    }

    private func makeSUT(
        config: String = "swiftlint_version: \(RealSwiftLint.version)\nopt_in_rules:\n  - force_unwrapping\nincluded:\n  - " +
            "Sources\n",
        files: [String: String] = ["Sources/A.swift": "let value = 1\n"],
        seed: Bool = true
    ) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        try FileManager.default.createDirectory(at: repository.appendingPathComponent("Sources"),
            withIntermediateDirectories: true)
        try config.write(to: repository.appendingPathComponent(".swiftlint.yml"), atomically: true, encoding: .utf8)
        for (path, text) in files {
            try text.write(to: repository.appendingPathComponent(path), atomically: true, encoding: .utf8)
        }
        if seed { try RealSwiftLint.seed(into: repository) }
        return SUT(
            fixture: fixture,
            repository: repository,
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            resources: EndToEndFixture.resourceFolder(for: Self.self)
        )
    }
}
