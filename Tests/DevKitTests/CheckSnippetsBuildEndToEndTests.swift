import XCTest
import Foundation

/// How `devkit check-snippets` builds the blocks and reads the logs. A stand-in `swift` and `xcodebuild` compile what the
/// generated packages hold: a block that holds BREAKME is an error, one that holds WARNME a warning.
final class CheckSnippetsBuildEndToEndTests: XCTestCase {
    private static let tool = "import Lib\nprint(1)\n"
    private static let ios = "@preconcurrency import UIKit\nimport Lib\nlet v = UIView()\n"
    private static let manifest = "// swift-tools-version: 6.0\nlet p = Package(name: \"x\")\n"

    // MARK: - A clean run

    func test_aCleanRun_countsTheKinds_andNamesTheFiles() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.manifest, Self.tool], "docs/i.md": [Self.ios]])

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "every block builds: \(result.standardError)")
        XCTAssertEqual(result.standardOutput,
            "check-snippets: 3 Swift blocks build without a warning, 1 manifest, 1 for a command-line tool, 1 for iOS, "
                + "from README.md, docs/i.md.\n", "the summary")
    }

    func test_aSecondSwiftMode_buildsEveryBlockTwice_andSaysSo() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]], conf: "SNIPPET_SWIFT_MODES=(5 6)\n")

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "both modes build: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("1 for a command-line tool, 0 for iOS, in Swift 6 and Swift 5 mode, from"),
            "the modes: \(result.standardOutput)")
    }

    func test_aPackageWithNoMacOS_buildsEveryBlockForIOS() throws {
        // A declaration: a file of a library target takes no top-level expression.
        let sut = try makeSUT(blocks: ["README.md": ["import Lib\nfunc show() {}\n"]], platforms: ["ios": "18.0"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "a tool block built for iOS: \(result.standardError)")
        XCTAssertTrue(result.standardOutput.contains("0 for a command-line tool, 1 for iOS"), "counts: \(result.standardOutput)")
    }

    // MARK: - The generated packages

    func test_theGeneratedPackages_takeTheFloorsOfTheCheckout_andBuildTheSecondModeAsATargetOfItsOwn() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool, Self.ios]], conf: "SNIPPET_SWIFT_MODES=(5 6)\n",
            platforms: ["ios": "17.4", "macos": "12.3"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "both kinds build: \(result.standardError)")
        let tool = try sut.generated("tool/Package.swift")
        let ios = try sut.generated("ios/Package.swift")
        XCTAssertTrue(tool.contains(".macOS(\"12.3\")"), "the floor of the checkout: \(tool)")
        XCTAssertTrue(ios.contains(".iOS(\"17.4\")"), "the floor of the checkout: \(ios)")
        XCTAssertTrue(tool.contains("name: \"Snippet01Swift5\", dependencies: [.product(name: \"Lib\", package: \"Lib\")], "
            + "swiftSettings: [.swiftLanguageMode(.v5)])"), "a target in Swift 5 mode: \(tool)")
        XCTAssertTrue(ios.contains("\"Snippet02Swift5\""), "the iOS block twice too: \(ios)")
    }

    func test_aPathWithLettersOutsideASCII_isWrittenAsItIs() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]], name: "Проєкт")

        let result = try sut.run()

        XCTAssertEqual(result.status, 0, "the build runs: \(result.standardError)")
        let manifest = try sut.generated("tool/Package.swift")
        XCTAssertTrue(manifest.contains("Проєкт"), "a Swift string has no \\u escape of four digits: \(manifest)")
    }

    func test_anImportOfUIKit_inAPackageWithNoIOS_isAFinding() throws {
        let result = try makeSUT(blocks: ["README.md": [Self.ios]], platforms: ["macos": "13.0"]).run()

        XCTAssertEqual(result.status, 1, "a block the package cannot run: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the package declares no iOS"), "why: \(result.standardError)")
    }

    func test_everyBrokenToolBlock_isNamed_althoughTheBuildStopsAtTheFirst() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool + "BREAKME\n", Self.tool + "BREAKME\n"]])

        let result = try sut.run()

        XCTAssertTrue(result.standardError.contains("Snippet01 README.md:2"), "the first: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Snippet02 README.md:7"), "the second: \(result.standardError)")
    }

    func test_aBlockLeftFromAnEarlierRun_isNotBuilt_andAWarningOfTheLibraryIsNotAFinding() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]])
        let stale = sut.repository.appendingPathComponent(".build/check-snippets/tool/Sources/Snippet99")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        try "BREAKME\n".write(to: stale.appendingPathComponent("main.swift"), atomically: true, encoding: .utf8)

        let result = try sut.run(environment: ["FAKE_LIBRARY_WARNING": "1"])

        XCTAssertEqual(result.status, 0, "the folder is written anew, and only a block's warning counts: \(result.standardError)")
    }

    func test_theBuilds_skipThePluginQuestion_andGoOnAfterAnError() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.ios]])

        _ = try sut.run()

        let calls = try String(contentsOf: sut.fixture.directory.appendingPathComponent("calls"), encoding: .utf8)
        XCTAssertTrue(calls.contains("-skipPackagePluginValidation"), "a build plugin must not stop the build: \(calls)")
        XCTAssertTrue(calls.contains("-IDEBuildingContinueBuildingAfterErrors=YES"), "every broken block is named: \(calls)")
    }

    func test_aWarningThatCutsIntoACompileLine_isReadOnItsOwnLine_andTheModuleIsSeen() throws {
        let result = try makeSUT(blocks: ["README.md": [Self.tool]]).run(environment: ["FAKE_SPLIT": "1"])

        XCTAssertEqual(result.status, 1, "a warning of a block, not a block that was not compiled: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("\nprivate") || result.standardError.contains("\n/"),
            "the warning starts a line: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("was not compiled"), "both streams are whole: \(result.standardError)")
    }

    func test_aLibraryThatDoesNotBuild_isStatus2_andNoBlockIsNamed() throws {
        let result = try makeSUT(blocks: ["README.md": [Self.tool]]).run(environment: ["FAKE_LIBRARY_ERROR": "1"])

        XCTAssertEqual(result.status, 2, "the documents are not at fault: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the library does not build"), "the words: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("do not build:"), "no block is blamed: \(result.standardError)")
    }

    func test_aBuildThatNamesNoBlock_isNotRepeatedForEachBlock() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool, Self.tool]])

        _ = try sut.run(environment: ["FAKE_RESOLVE_FAIL": "1"])

        let calls = try String(contentsOf: sut.fixture.directory.appendingPathComponent("calls"), encoding: .utf8)
        XCTAssertEqual(calls.components(separatedBy: "swift build").count - 1, 1, "one build: \(calls)")
    }

    func test_theBuildsOfTheSingleBlocks_areInTheLogFile() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool + "BREAKME\n", Self.tool]])

        _ = try sut.run()

        let log = try sut.generated("tool.log")
        XCTAssertTrue(log.contains("Snippet02"), "the block after the failing one was built alone, and the file says so: \(log)")
    }

    func test_aWarningOrAnErrorOnlyInTheSecondMode_isAFindingWithItsPlace() throws {
        for marker in ["WARN5", "BREAK5"] {
            let sut = try makeSUT(blocks: ["README.md": [Self.tool + marker + "\n"]], conf: "SNIPPET_SWIFT_MODES=(5 6)\n")

            let result = try sut.run()

            XCTAssertEqual(result.status, 1, "\(marker): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("Snippet01 README.md:2"), "\(marker): \(result.standardError)")
        }
    }

    func test_eachMissingCompileLine_isSeen_onItsOwn() throws {
        for target in ["Snippet01", "Snippet02", "SnippetCanary"] {
            let sut = try makeSUT(blocks: ["README.md": [Self.tool, Self.ios]])

            let result = try sut.run(environment: ["FAKE_NO_LINE": target])

            XCTAssertEqual(result.status, 2, "\(target): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("\(target)"), "\(target): \(result.standardError)")
        }
    }

    func test_aFindingInOneBuild_andAnUnprovedOne_giveStatus1_withBothMessages() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool + "BREAKME\n", Self.ios]])

        let result = try sut.run(environment: ["FAKE_NO_LINE": "Snippet02"])

        XCTAssertEqual(result.status, 1, "a finding wins: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("do not build"), "the finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("was not compiled"), "the other: \(result.standardError)")
    }

    func test_aModuleOfTheCallersPythonPath_isNotLoaded() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]])
        let modules = sut.fixture.directory.appendingPathComponent("modules", isDirectory: true)
        try FileManager.default.createDirectory(at: modules, withIntermediateDirectories: true)
        try "raise RuntimeError('broken')\n".write(to: modules.appendingPathComponent("shutil.py"), atomically: true,
            encoding: .utf8)

        let result = try sut.run(environment: ["PYTHONPATH": modules.path])

        XCTAssertEqual(result.status, 0, "the command uses its own modules: \(result.standardError)")
    }

    func test_underJSON_aCheckThatCouldNotBeMade_isAnEnvironmentError() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]])

        let result = try sut.run(["--json"], environment: ["FAKE_NO_CANARY": "1"])

        let envelope = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8)) as? [String: Any])
        XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "environment",
            "the call was right: \(result.standardOutput)")
    }

    func test_underJSON_aMissingOrARefusedSetting_isAConfigurationError() throws {
        for conf in ["MODULE=\"\"\n", "UNKNOWN_SETTING=1\n"] {
            let sut = try makeSUT(blocks: ["README.md": [Self.tool]], conf: conf)

            let result = try sut.run(["--json"])

            let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
            let envelope = try XCTUnwrap(parsed as? [String: Any])
            XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
                "the settings are what is wrong: \(result.standardOutput)")
        }
    }

    func test_underJSON_aSwiftModeThatDoesNotExist_isAConfigurationError() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]], conf: "SNIPPET_SWIFT_MODES=(4)\n")

        let result = try sut.run(["--json"])

        let parsed = try JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
        let envelope = try XCTUnwrap(parsed as? [String: Any])
        XCTAssertEqual((envelope["error"] as? [String: Any])?["kind"] as? String, "configuration",
            "the value in devkit.conf is what is wrong: \(result.standardOutput)")
    }

    // MARK: - Findings

    func test_aBrokenBlockOfEachKind_isNamedInOneRun_withItsFileAndLine() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool + "BREAKME\n", Self.ios + "BREAKME\n"]])

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the blocks for a command-line tool do not build"),
            "the tool build: \(result.standardError)")
        let other = "the blocks for iOS do not build"
        XCTAssertTrue(result.standardError.contains(other), "the other build ran: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Snippet01 README.md:2"), "the map: \(result.standardError)")
    }

    func test_aWarningInABlock_isAFinding() throws {
        let result = try makeSUT(blocks: ["README.md": [Self.tool + "WARNME\n"]]).run()

        XCTAssertEqual(result.status, 1, "a warning: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("a block has a warning:"), "the message: \(result.standardError)")
    }

    func test_aManifestThatDoesNotEvaluate_isAFinding() throws {
        let result = try makeSUT(blocks: ["README.md": [Self.manifest + "BREAKME\n"]]).run()

        XCTAssertEqual(result.status, 1, "a broken manifest: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the manifest at README.md:2 does not evaluate:"),
            "the block is named: \(result.standardError)")
    }

    // MARK: - A run that proves nothing

    func test_aLogWithoutTheCanaryOrACompileLine_isStatus2() throws {
        let rows = [("FAKE_NO_CANARY", "the canary's warning is not in"), ("FAKE_NO_LINE", "was not compiled in this run")]
        for (knob, message) in rows {
            let sut = try makeSUT(blocks: ["README.md": [Self.tool, Self.ios]])

            let result = try sut.run(environment: [knob: "1"])

            XCTAssertEqual(result.status, 2, "\(knob): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains(message), "\(knob): \(result.standardError)")
        }
    }

    func test_aBuildThatCouldNotRun_isStatus2_notAFindingOfTheBlocks() throws {
        let sut = try makeSUT(blocks: ["README.md": [Self.tool]])

        let result = try sut.run(environment: ["FAKE_RESOLVE_FAIL": "1"])

        XCTAssertEqual(result.status, 2, "dependencies did not resolve: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("the build could not run:"), "the reason: \(result.standardError)")
    }

    func test_aPackageWithNoPlatform_andAModeThatDoesNotExist_areStatus2() throws {
        let none = try makeSUT(blocks: ["README.md": [Self.tool]], platforms: [:]).run()
        let mode = try makeSUT(blocks: ["README.md": [Self.tool]], conf: "SNIPPET_SWIFT_MODES=(4)\n").run()

        XCTAssertEqual(none.status, 2, "nothing to build for: \(none.standardError)")
        XCTAssertTrue(none.standardError.contains("declares no iOS and no macOS platform"), "why: \(none.standardError)")
        XCTAssertEqual(mode.status, 2, "no such mode: \(mode.standardError)")
        XCTAssertTrue(mode.standardError.contains("SNIPPET_SWIFT_MODES"), "the setting: \(mode.standardError)")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func generated(_ path: String) throws -> String {
            try String(contentsOf: repository.appendingPathComponent(".build/check-snippets/" + path), encoding: .utf8)
        }

        func run(_ flags: [String] = [], environment: [String: String] = [:]) throws -> Captured {
            try fixture.capture(devkit.path, flags + ["check-snippets"], in: repository,
                environment: fixture.shimmedEnvironment(adding: environment))
        }
    }

    private func makeSUT(
        blocks: [String: [String]],
        conf: String = "",
        platforms: [String: String] = ["ios": "18.0", "macos": "13.0"],
        name: String = "repo"
    ) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository(named: name)
        for (path, texts) in blocks {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try texts.map { "```swift\n\($0)```\n" }.joined().write(to: url, atomically: true, encoding: .utf8)
        }
        try ("DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\n" + conf)
            .write(to: repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)
        _ = try fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: repository)
        let dump = platforms.map { "{\"platformName\":\"\($0.key)\",\"version\":\"\($0.value)\"}" }.joined(separator: ",")
        try "{\"platforms\":[\(dump)]}".write(to: directory.appendingPathComponent("dump.json"), atomically: true,
            encoding: .utf8)
        let fake = directory.appendingPathComponent("fake.py")
        try Self.fake.write(to: fake, atomically: true, encoding: .utf8)
        for name in ["swift", "xcodebuild"] {
            try fixture.writeShim(named: name, body: "exec python3 '\(fake.path)' \(name) '\(directory.path)/dump.json' \"$@\"\n")
        }
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }

    private static let fake = """
    import os, sys
    name, dump, args = sys.argv[1], sys.argv[2], sys.argv[3:]

    def option(flag):
        return args[args.index(flag) + 1] if flag in args else None

    open(os.path.join(os.path.dirname(dump), "calls"), "a").write(name + " " + " ".join(args) + "\\n")
    if args[:2] == ["package", "dump-package"]:
        folder = option("--package-path")
        if "/manifests/" not in folder:
            sys.stderr.write("warning: something in a manifest\\n")
            print(open(dump).read()); sys.exit(0)
        if "BREAKME" in open(folder + "/Package.swift").read():
            print("error: the manifest is wrong"); sys.exit(1)
        print("{}"); sys.exit(0)
    if os.environ.get("FAKE_RESOLVE_FAIL"):
        print("error: could not resolve the package dependencies"); sys.exit(1)
    if os.environ.get("FAKE_LIBRARY_ERROR"):
        print("/x/Sources/Lib/Lib.swift:1:1: error: the library does not build")
        print(os.getcwd() + "/Sources/Snippet01/main.swift:1:8: error: unable to resolve module dependency: 'Lib'")
        sys.exit(1)
    if os.environ.get("FAKE_LIBRARY_WARNING"):
        print("/x/Sources/Lib/Lib.swift:1:1: warning: the library's own")
    package = option("--package-path") or os.getcwd()
    only = option("--target")
    status = 0
    for target in sorted(os.listdir(package + "/Sources")):
        if only and target != only:
            continue
        folder = package + "/Sources/" + target
        source = folder + "/" + sorted(os.listdir(folder))[0]
        text = open(source).read()
        missing = os.environ.get("FAKE_NO_LINE")
        if not (missing == target or (missing == "1" and target != "SnippetCanary")):
            if name == "swift" and os.environ.get("FAKE_SPLIT"):
                sys.stdout.write("swiftc -module-na")
                sys.stdout.flush()
                sys.stderr.write(source + ":2:1: warning: in the other stream\\n")
                sys.stderr.flush()
                sys.stdout.write("me " + target + " -emit-module\\n")
            elif name == "swift":
                print("swiftc -module-name " + target + " -emit-module")
            else:
                print("SwiftCompile normal arm64 " + source + " (in target '" + target + "')")
        if target == "SnippetCanary" and not os.environ.get("FAKE_NO_CANARY"):
            print(source + ":1:5: warning: variable was never mutated")
        if "WARN5" in text and target.endswith("Swift5"):
            print(source + ":2:1: warning: only in the old mode")
        if "BREAK5" in text and target.endswith("Swift5"):
            print(source + ":2:1: error: only in the old mode")
            status = 1
        if "WARNME" in text:
            print(source + ":2:1: warning: something")
        if "BREAKME" in text:
            print(source + ":2:1: error: cannot find it in scope")
            status = 1
            if name == "swift" and not only:
                break
    sys.exit(status)

    """
}
