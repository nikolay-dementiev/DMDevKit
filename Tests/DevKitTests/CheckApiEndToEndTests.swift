import XCTest
import Foundation

final class CheckApiEndToEndTests: XCTestCase {
    // MARK: - The self-test

    /// The `ok` lines of `--self-test`: the cases of the normalizer folder and the scenarios of `--since`. Change it with a case.
    static let selfTestCaseCount = 107

    func test_selfTest_runsTheNormalizerCasesOfTheResourcesInARepositoryWithoutFixtures() throws {
        let sut = try makeSUT(conf: nil, files: [:], requiresSdk: false)

        let result = try sut.run(["--self-test"])

        let ok = result.standardOutput.split(separator: "\n").filter { $0.hasPrefix("check-api: ok ") }.count
        XCTAssertEqual(result.status, 0, "every case holds: \(result.standardError)")
        XCTAssertEqual(ok, Self.selfTestCaseCount,
            "the normalizer cases and the scenarios of --since, all reported: \(result.standardOutput.suffix(300))")
        XCTAssertFalse(result.standardOutput.contains("FAIL"), "no case failed")
        XCTAssertFalse(result.standardError.contains("FAIL"), "no case failed")
    }

    // MARK: - Compare, update, since on a package the test builds

    func test_update_writesTheBaselineAndCompareMatchesIt() throws {
        let sut = try makeSUT()

        let update = try sut.run(["--update"])
        let compare = try sut.run([])

        XCTAssertEqual(update.status, 0, "the baseline is written: \(update.standardError)")
        XCTAssertTrue(update.standardOutput.contains("baseline updated: Fixtures/API/public-interface.txt"),
            "the message names the file: \(update.standardOutput)")
        let baseline = try String(contentsOf: sut.baseline, encoding: .utf8)
        XCTAssertTrue(baseline.contains("public struct Box"), "the public interface is in it: \(baseline)")
        XCTAssertFalse(baseline.contains("hidden"), "a private member is not API")
        XCTAssertEqual(compare.status, 0, "the interface matches: \(compare.standardError)")
        XCTAssertEqual(compare.standardOutput, "check-api: the public interface matches the baseline.\n", "the one summary line")
    }

    func test_aRenamedPublicFunction_failsWithTheRemovedAndTheAddedLine() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.replaceInSource("renameMe", with: "renamedAgain")

        let result = try sut.run([])

        XCTAssertEqual(result.status, 1, "a different interface")
        XCTAssertTrue(result.standardError.contains("the public interface differs from the baseline"),
            "the heading: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("-  public func renameMe()"), "the removed line: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("+  public func renamedAgain()"), "the added line: \(result.standardError)")
    }

    func test_anAddedPublicFunction_failsWithAnAddedLineOnly() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.replaceInSource("public func keep() {}", with: "public func keep() {}\n    public func more() {}")

        let result = try sut.run([])

        XCTAssertEqual(result.status, 1, "any difference fails")
        XCTAssertTrue(result.standardError.contains("+  public func more()"), "the added line: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("-  public"), "nothing was removed: \(result.standardError)")
    }

    func test_json_compareAndUpdate_sayWhatTheyFound() throws {
        let sut = try makeSUT()

        let updated = try sut.json(["--update"])
        XCTAssertEqual(updated.status, 0, "the baseline is written")
        XCTAssertEqual(updated.result as? [String: Bool], ["updated": true], "--update says that it wrote the baseline")

        let same = try sut.json([])
        XCTAssertEqual(same.status, 0, "the same interface")
        XCTAssertEqual(same.result as? [String: String], ["delta": "none"], "nothing differs")

        try sut.replaceInSource("public func keep() {}", with: "public func keep() {}\n    public func more() {}")
        let added = try sut.json([])
        XCTAssertEqual(added.status, 1, "any difference fails")
        XCTAssertEqual(added.result as? [String: String], ["delta": "added"], "lines were only added")

        try sut.replaceInSource("public func renameMe() {}", with: "")
        let removed = try sut.json([])
        XCTAssertEqual(removed.status, 1, "any difference fails")
        XCTAssertEqual(removed.result as? [String: String], ["delta": "removed"], "a line was removed")
    }

    func test_json_compare_aRemovalBeforeAHugeAddition_isStillRemoved() throws {
        let sut = try makeSUT()
        _ = try sut.json(["--update"])
        // The removed line comes first in the diff and more than a pipe buffer of added lines follows it: a reader that stops at
        // the first '-' line must not turn the result of the removal into "added".
        let many = (0..<6000).map { "    public func zzAdded\(String(format: "%05d", $0))() {}" }.joined(separator: "\n")
        try sut.replaceInSource("public func renameMe() {}", with: many)
        let result = try sut.json([])

        XCTAssertEqual(result.status, 1, "any difference fails")
        XCTAssertEqual(result.result as? [String: String], ["delta": "removed"],
            "the renamed function is a removal, however much was added after it")
    }

    func test_aRenamedPrivateFunctionAndAMovedType_leaveTheInterfaceUnchanged() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.replaceInSource("private func hidden() {}", with: "private func renamedPrivately() {}")
        try sut.replaceInSource("public enum Mode { case a, b }", with: "")
        try sut.write("Sources/Fix/Other.swift", "public enum Mode { case a, b }\n")

        let result = try sut.run([])

        XCTAssertEqual(result.status, 0,
            "private members are not API and the order of the files does not matter: \(result.standardError)")
    }

    func test_since_classifiesTheDeltaAgainstAGitRef() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.git(["add", "-f", "Fixtures"])
        try sut.git(["commit", "-q", "-m", "baseline"])
        try sut.git(["tag", "recorded"])

        let same = try sut.since("recorded")
        XCTAssertEqual(same.status, 0, "nothing changed since the tag")
        XCTAssertEqual(same.delta, "none", "the delta is none")

        try sut.replaceInSource("public func keep() {}", with: "public func keep() {}\n    public func more() {}")
        _ = try sut.run(["--update"])
        let added = try sut.since("recorded")
        XCTAssertEqual(added.status, 0,
            "lines were only added: a finding of a comparison is not a fault, and not a breaking change")
        XCTAssertEqual(added.delta, "added", "the delta is added")

        try sut.replaceInSource("public func renameMe() {}", with: "")
        _ = try sut.run(["--update"])
        let removed = try sut.since("recorded")
        XCTAssertEqual(removed.status, 1, "a line was removed")
        XCTAssertEqual(removed.delta, "removed", "the delta is removed")

        XCTAssertEqual(try sut.run(["--since", "no-such-ref"]).status, 2, "an unknown ref could not be compared")
    }

    func test_since_aRefThatHoldsNoBaseline_isStatusZeroWithTheBaselineMissing() throws {
        let sut = try makeSUT()
        try sut.git(["commit", "-q", "--allow-empty", "-m", "no baseline"])
        try sut.git(["tag", "bare"])
        _ = try sut.run(["--update"])

        let result = try sut.since("bare")

        XCTAssertEqual(result.status, 0, "the interface of that ref was not recorded, which is no fault of the caller")
        XCTAssertEqual(result.baseline, "missing", "the result says that the baseline is missing")
        XCTAssertNil(result.delta, "there is nothing to compare, so there is no delta")
    }

    // MARK: - The summary

    /// The text that the inline step "Write the interface delta against the base to the job summary" of the ci.yml of DMAction
    /// (68cc5fc), DMUnLoader (8be9392) and DMVariableBlurView (09a7d60) appends to the job summary: a heading, an empty line and
    /// the output of `check-api --since` with four spaces in front of each line, so that no line can close a fence.
    private func inlineStepSummary(of delta: String) -> String {
        let indented = delta.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map { "    " + $0 }
        return "### Public interface against the base of the pull request\n\n" + indented.joined(separator: "\n") + "\n"
    }

    func test_summary_isTheTextOfTheInlineStepOfTheLibraries() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.git(["add", "-f", "Fixtures"])
        try sut.git(["commit", "-q", "-m", "baseline"])
        try sut.git(["tag", "recorded"])

        let same = try sut.run(["--since", "recorded", "--summary"])
        XCTAssertEqual(same.status, 0, "nothing changed: \(same.standardError)")
        XCTAssertEqual(same.standardOutput, inlineStepSummary(of: try sut.run(["--since", "recorded"]).standardOutput),
            "the same interface: the text of the inline step")

        try sut.replaceInSource("public func keep() {}", with: "public func keep() {}\n    public func more() {}")
        _ = try sut.run(["--update"])
        let added = try sut.run(["--since", "recorded", "--summary"])
        XCTAssertEqual(added.status, 0, "lines were only added: the summary is information")
        XCTAssertEqual(added.standardOutput, inlineStepSummary(of: try sut.run(["--since", "recorded"]).standardOutput),
            "added lines: the text of the inline step")

        try sut.replaceInSource("public func renameMe() {}", with: "")
        _ = try sut.run(["--update"])
        let removed = try sut.run(["--since", "recorded", "--summary"])
        XCTAssertEqual(removed.status, 0, "a removed line is shown, and the comparison of the job is the one that fails")
        XCTAssertEqual(removed.standardOutput, inlineStepSummary(of: try sut.run(["--since", "recorded"]).standardOutput),
            "removed lines: the text of the inline step")
    }

    func test_summary_leavesNoWorkFileBehindThatAnotherRunWouldShare() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])
        try sut.git(["add", "-f", "Fixtures"])
        try sut.git(["commit", "-q", "-m", "baseline"])
        try sut.git(["tag", "recorded"])

        let result = try sut.run(["--since", "recorded", "--summary"])

        XCTAssertEqual(result.status, 0, "the summary was made: \(result.standardError)")
        let folder = sut.repository.appendingPathComponent(".build/devkit/check-api").path
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        XCTAssertFalse(names.contains { $0.hasPrefix("summary-delta") },
            "a file of a fixed name is read and written by two runs at once: \(names)")
    }

    func test_summary_aComparisonThatCannotRun_isStatusTwoWithTheTextOnStandardError() throws {
        let sut = try makeSUT()
        _ = try sut.run(["--update"])

        let result = try sut.run(["--since", "no-such-ref", "--summary"])

        XCTAssertEqual(result.status, 2, "an unknown ref could not be compared")
        XCTAssertTrue(result.standardError.contains("is not a commit"),
            "the reason is on standard error: \(result.standardError)")
    }

    // MARK: - Library evolution

    func test_libraryEvolution_isOnlyEnabledByTheValueYes() throws {
        struct Case {
            let setting: String
            let enabled: Bool
            let why: String
        }
        let cases = [
            Case(setting: "", enabled: false, why: "a missing key means no"),
            Case(setting: "LIBRARY_EVOLUTION=\"no\"\n", enabled: false, why: "no"),
            Case(setting: "LIBRARY_EVOLUTION=\"Yes\"\n", enabled: false, why: "any spelling but yes means no"),
            Case(setting: "LIBRARY_EVOLUTION=\"true\"\n", enabled: false, why: "any value but yes means no"),
            Case(setting: "LIBRARY_EVOLUTION=\"yes\"\n", enabled: true, why: "yes")
        ]
        for item in cases {
            let sut = try makeSUT(
                conf: "DEVKIT_CONF_VERSION=1\nMODULE=\"Fix\"\nSOURCE_DIR=\"Sources/Fix\"\nSWIFT_FLAGS=(-swift-version 6)\n" +
                    item.setting
            )
            let record = sut.fixture.directory.appendingPathComponent("swiftc-arguments")
            // Records every call of xcrun and then runs the real one, so the compile still happens.
            try sut.fixture.writeShim(named: "xcrun", body: "echo \"$*\" >> '\(record.path)'\nexec /usr/bin/xcrun \"$@\"\n")

            let result = try sut.run(["--update"])

            XCTAssertEqual(result.status, 0, "the module compiles (\(item.why)): \(result.standardError)")
            let emission = try String(contentsOf: record,
                encoding: .utf8).split(separator: "\n").first { $0.contains("-emit-module-interface-path") }
            XCTAssertNotNil(emission, "the call that emits the interface was recorded (\(item.why))")
            XCTAssertEqual(
                emission?.contains("-enable-library-evolution"),
                item.enabled,
                "library evolution is \(item.enabled ? "on" : "off") when \(item.why): \(emission ?? "no call")"
            )
        }
    }

    // MARK: - Dependencies and preparation

    func test_dependenciesAreCompiledFirstAndPrepareRunsBeforeEverything() throws {
        let sut = try makeSUT(
            conf: Self.conf(extra: """
            DEPENDENCIES=("Dep|Sources/Dep|-swift-version 6")
            PREPARE=(touch prepared.marker)

            """),
            files: Self.files.merging([
                "Sources/Dep/Dep.swift": "public struct Part { public init() {} }\n",
                "Sources/Fix/Uses.swift": "import Dep\npublic func use(_ part: Part) {}\n"
            ]) { _, new in new }
        )

        let update = try sut.run(["--update"])

        XCTAssertEqual(update.status, 0, "the dependency compiles first and the module imports it: \(update.standardError)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sut.repository.appendingPathComponent("prepared.marker").path),
            "PREPARE ran at the repository root")
        XCTAssertTrue(try String(contentsOf: sut.baseline, encoding: .utf8).contains("public func use"),
            "the module that uses the dependency is in the baseline")
    }

    // MARK: - The check could not be made (status 2)

    func test_aDependencyThatDoesNotCompile_isStatusTwo() throws {
        let sut = try makeSUT(
            conf: Self.conf(extra: "DEPENDENCIES=(\"Dep|Sources/Dep|-swift-version 6\")\n"),
            files: Self.files.merging(["Sources/Dep/Dep.swift": "this is not swift\n"]) { _, new in new }
        )

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "a dependency that does not compile is not a different interface")
        XCTAssertTrue(result.standardError.contains("the dependency Dep does not compile"),
            "the dependency is named: \(result.standardError)")
    }

    func test_aFailingPrepare_isStatusTwo() throws {
        let sut = try makeSUT(conf: Self.conf(extra: "PREPARE=(false)\n"))

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "the preparation failed")
        XCTAssertTrue(result.standardError.contains("the preparation (false) failed"),
            "the command is named: \(result.standardError)")
    }

    func test_noSwiftSource_isStatusTwo() throws {
        let sut = try makeSUT(files: ["Sources/Other/Other.swift": "public struct Other {}\n"])

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "an empty source list must not read as a different interface")
        XCTAssertTrue(result.standardError.contains("no Swift source in Sources/Fix"),
            "the folder is named: \(result.standardError)")
    }

    func test_aModuleWithoutPublicDeclarations_isStatusTwo() throws {
        let sut = try makeSUT(files: ["Sources/Fix/Fix.swift": "struct Internal {}\n"])

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "an empty interface is neither saved nor compared")
        XCTAssertTrue(result.standardError.contains("the public interface is empty"),
            "the reason is named: \(result.standardError)")
    }

    func test_compareWithoutABaseline_isStatusTwo() throws {
        let sut = try makeSUT()

        let result = try sut.run([])

        XCTAssertEqual(result.status, 2, "nothing to compare with")
        XCTAssertTrue(result.standardError.contains("no baseline at Fixtures/API/public-interface.txt. Run with --update"),
            "the way out is named: \(result.standardError)")
    }

    func test_anSdkThatCannotBeLocated_isStatusTwo() throws {
        let sut = try makeSUT(requiresSdk: false)
        try sut.fixture.writeShim(named: "xcrun", body: "exit 1\n")

        let result = try sut.run(["--update"])

        XCTAssertEqual(result.status, 2, "a missing SDK is not a different interface")
        XCTAssertTrue(result.standardError.contains("the iOS simulator SDK cannot be located"),
            "the reason is named: \(result.standardError)")
    }

    func test_missingModuleOrSourceDirectory_areStatusTwoNamingTheKey() throws {
        let withoutModule = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\nSOURCE_DIR=\"Sources/Fix\"\n", requiresSdk: false)
        let withoutSource = try makeSUT(conf: "DEVKIT_CONF_VERSION=1\nMODULE=\"Fix\"\n", requiresSdk: false)

        let first = try withoutModule.run(["--update"])
        let second = try withoutSource.run(["--update"])

        XCTAssertEqual(first.status, 2, "MODULE is required")
        XCTAssertTrue(first.standardError.contains("MODULE"), "the key is named: \(first.standardError)")
        XCTAssertEqual(second.status, 2, "SOURCE_DIR is required")
        XCTAssertTrue(second.standardError.contains("SOURCE_DIR"), "the key is named: \(second.standardError)")
    }

    // MARK: - The path model

    func test_withoutDevkit_theScriptRefusesToGuessTheRepository() throws {
        let sut = try makeSUT(requiresSdk: false)

        let result = try sut.fixture.capture("/bin/bash", [sut.resources.appendingPathComponent("Scripts/check-api.sh").path,
            "--self-test"], in: sut.repository)

        XCTAssertEqual(result.status, 2, "no DEVKIT_REPO_ROOT, no run")
        XCTAssertTrue(result.standardError.contains("run it as 'devkit check-api'"), "the message names the command")
    }

    func test_scriptsCopiedOutOfAnyRepository_stillCheckTheRepositoryTheyAreGiven() throws {
        let sut = try makeSUT()
        let moved = sut.fixture.directory.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.copyItem(at: sut.resources, to: moved)
        var environment = sut.fixture.shimmedEnvironment()
        environment["DEVKIT_REPO_ROOT"] = EndToEndFixture.realPath(sut.repository)
        environment["DEVKIT_RESOURCES"] = moved.path
        environment["DEVKIT_CONF"] = EndToEndFixture.realPath(sut.repository) + "/devkit.conf"
        environment["DEVKIT_WORK"] = EndToEndFixture.realPath(sut.repository) + "/.build/devkit"

        let result = try sut.fixture.capture("/bin/bash", [moved.appendingPathComponent("Scripts/check-api.sh").path, "--update"],
            in: sut.repository, environment: environment)

        XCTAssertEqual(result.status, 0,
            "a script that looked at its own location would not find the repository: \(result.standardError)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sut.baseline.path), "the baseline is in the repository it was given")
    }

    func test_theWorkFolderIsUnderTheDevkitWorkFolder() throws {
        let sut = try makeSUT()

        _ = try sut.run(["--update"])

        let work = sut.repository.appendingPathComponent(".build/devkit/check-api", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: work.appendingPathComponent("Fix.swiftinterface").path),
            "the emitted interface is in DEVKIT_WORK/check-api")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sut.repository.appendingPathComponent(".build/check-api").path),
            "nothing is written to the old place")
    }

    // MARK: - Helpers

    static let files: [String: String] = [
        "Sources/Fix/Fix.swift": """
        public struct Box {
            public init() {}
            public func keep() {}
            public func renameMe() {}
            private func hidden() {}
        }
        public enum Mode { case a, b }

        """
    ]

    static func conf(extra: String = "") -> String {
        "DEVKIT_CONF_VERSION=1\nMODULE=\"Fix\"\nSOURCE_DIR=\"Sources/Fix\"\nSWIFT_FLAGS=(-swift-version " +
            "6)\nLIBRARY_EVOLUTION=\"yes\"\n" + extra
    }

    struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
        let resources: URL
        var baseline: URL { repository.appendingPathComponent("Fixtures/API/public-interface.txt") }

        func run(_ arguments: [String]) throws -> Captured {
            try fixture.capture(devkit.path, ["check-api"] + arguments, in: repository, environment: fixture.shimmedEnvironment())
        }

        /// `check-api --since <ref>` run as `devkit --json`: the status of the process and the `delta` and `baseline` keys of
        /// the result.
        func since(_ ref: String) throws -> SinceResult {
            let captured = try fixture.capture(devkit.path, ["--json", "check-api", "--since", ref], in: repository,
                environment: fixture.shimmedEnvironment())
            let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
            let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
            XCTAssertEqual(object["exit"] as? Int, Int(captured.status), "the envelope carries the exit of the process")
            let result = object["result"] as? [String: Any]
            return SinceResult(
                status: captured.status, delta: result?["delta"] as? String, baseline: result?["baseline"] as? String)
        }

        /// `check-api <arguments>` run as `devkit --json`: the status of the process and the `result` of the envelope.
        func json(_ arguments: [String]) throws -> (status: Int32, result: Any?) {
            let captured = try fixture.capture(devkit.path, ["--json", "check-api"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment())
            let document = try JSONSerialization.jsonObject(with: Data(captured.standardOutput.utf8))
            let object = try XCTUnwrap(document as? [String: Any], "one envelope: \(captured.standardOutput)")
            return (captured.status, object["result"])
        }

        func write(_ path: String, _ text: String) throws {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }

        func replaceInSource(
            _ old: String,
            with new: String,
            in path: String = "Sources/Fix/Fix.swift",
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let url = repository.appendingPathComponent(path)
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains(old) else {
                XCTFail("'\(old)' is in \(path), so the edit changes something", file: file, line: line)
                throw CocoaError(.fileWriteUnknown)
            }
            try text.replacingOccurrences(of: old, with: new).write(to: url, atomically: true, encoding: .utf8)
        }

        func git(_ arguments: [String], file: StaticString = #filePath, line: UInt = #line) throws {
            let result = try fixture.capture(
                "/usr/bin/env",
                [
                    "git", "-c", "user.name=probe", "-c", "user.email=probe@example.invalid",
                    "-c", "commit.gpgsign=false", "-c", "tag.gpgSign=false", "-c", "core.hooksPath=/dev/null"
                ] + arguments,
                in: repository
            )
            XCTAssertEqual(result.status, 0, "git \(arguments) works: \(result.standardError)", file: file, line: line)
        }
    }

    struct MissingSdk: Error, CustomStringConvertible {
        let detail: String
        var description: String { "the tests that compile need the iOS simulator SDK (xcrun --sdk iphonesimulator " +
            "--show-sdk-path): \(detail)" }
    }

    private func makeSUT(
        conf: String? = CheckApiEndToEndTests.conf(),
        files: [String: String] = CheckApiEndToEndTests.files,
        requiresSdk: Bool = true
    ) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        if requiresSdk {
            let sdk = try fixture.capture("/usr/bin/xcrun", ["--sdk", "iphonesimulator", "--show-sdk-path"])
            guard sdk.status == 0 else { throw MissingSdk(detail: sdk.standardError) }
        }
        let repository = try fixture.makeRepository()
        let sut = SUT(
            fixture: fixture,
            repository: repository,
            devkit: EndToEndFixture.devkitURL(for: Self.self),
            resources: EndToEndFixture.resourceFolder(for: Self.self)
        )
        if let conf { try sut.write("devkit.conf", conf) }
        for (path, text) in files { try sut.write(path, text) }
        return sut
    }
}

/// The status of `check-api --since` run as `devkit --json`, with the `delta` and `baseline` keys of its result.
struct SinceResult {
    let status: Int32
    let delta: String?
    let baseline: String?
}
