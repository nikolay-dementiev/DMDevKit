import XCTest
import Foundation
import DevKitCore

final class CommandLineRunnerMarkdownTests: XCTestCase {
    func test_helpMarkdown_printsThePartOfTheTableAndExitsZero() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--help", "--markdown"])

        XCTAssertEqual(status, 0, "the reference is not an error")
        XCTAssertEqual(doubles.output.standardOutput, expectedPart(), "the part of the commands of the table, in its order")
        XCTAssertEqual(doubles.output.standardError, "", "nothing on standard error")
        XCTAssertEqual(doubles.launcher.plans.count, 0, "no script ran")
        XCTAssertEqual(doubles.scripts.asked.map(\.lastPathComponent), ["alpha.sh", "beta.py"], "each header was read once")
    }

    func test_theTwoOptions_inTheOtherOrder_giveTheSamePart() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--markdown", "--help"])

        XCTAssertEqual(status, 0, "the order of the options does not matter")
        XCTAssertEqual(doubles.output.standardOutput, expectedPart(), "the same part")
    }

    func test_markdownWithoutHelp_isAUsageError() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--markdown"])

        XCTAssertEqual(status, 64, "--markdown alone is a mistake of the caller")
        XCTAssertTrue(
            doubles.output.standardError.contains(Self.refusal), "it says what goes with it: \(doubles.output.standardError)")
        XCTAssertEqual(doubles.output.standardOutput, "", "nothing on standard output")
    }

    func test_markdownWithACommand_isAUsageError() {
        for arguments in [["alpha", "--help", "--markdown"], ["--help", "--markdown", "alpha"], ["alpha", "--markdown"]] {
            let (sut, doubles) = makeSUT()

            let status = sut.run(arguments: arguments)

            XCTAssertEqual(status, 64, "\(arguments): the part is for no command")
            XCTAssertTrue(doubles.output.standardError.contains(Self.refusal), "\(arguments): it says why")
            XCTAssertEqual(doubles.launcher.plans.count, 0, "\(arguments): no script ran")
        }
    }

    func test_markdownWithJson_isAUsageErrorInAnEnvelope() throws {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--help", "--markdown", "--json"])

        XCTAssertEqual(status, 64, "the part has no JSON form")
        let document = try JSONSerialization.jsonObject(with: Data(doubles.output.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one JSON object")
        let error = try XCTUnwrap(object["error"] as? [String: Any], "an error")
        XCTAssertEqual(error["kind"] as? String, "usage", "kind usage")
        XCTAssertEqual(error["message"] as? String, Self.refusal, "the message says what goes with it")
        XCTAssertEqual(doubles.output.standardError, "", "in JSON mode the envelope is the whole answer")
    }

    func test_versionWithMarkdown_isAUsageError() {
        for arguments in [["--version", "--markdown"], ["--version", "--help", "--markdown"]] {
            let (sut, doubles) = makeSUT()

            let status = sut.run(arguments: arguments)

            XCTAssertEqual(status, 64, "\(arguments): --version does not take --markdown")
            XCTAssertTrue(doubles.output.standardError.contains(Self.refusal), "\(arguments): it says why")
            XCTAssertEqual(doubles.output.standardOutput, "", "\(arguments): the version is not printed")
        }
    }

    func test_versionAlone_stillPrintsTheVersion() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--version"])

        XCTAssertEqual(status, 0, "--version is not an error")
        XCTAssertEqual(doubles.output.standardOutput, "0.1.2-test\n", "the version line")
    }

    func test_helpAndCatalog_areNotChanged() {
        let (sut, doubles) = makeSUT()
        let (second, secondDoubles) = makeSUT()

        _ = sut.run(arguments: ["--help"])
        _ = second.run(arguments: ["--help", "--json"])

        XCTAssertTrue(
            doubles.output.standardOutput.hasPrefix("Usage: devkit <command> [arguments]\n"), "--help is the usage text")
        XCTAssertTrue(secondDoubles.output.standardOutput.hasPrefix("{\"schema\":2,"), "--help --json is the catalog")
    }

    func test_aScriptThatCannotBeRead_isDevkitsFailure() {
        let (sut, doubles) = makeSUT()
        doubles.scripts.error = DevKitError.unreadableScript(path: "/resources/Scripts/alpha.sh", reason: "gone")

        let status = sut.run(arguments: ["--help", "--markdown"])

        XCTAssertEqual(status, 70, "devkit's own failure, as for the catalog")
        XCTAssertTrue(doubles.output.standardError.contains("cannot read /resources/Scripts/alpha.sh"), "the file is named")
        XCTAssertEqual(doubles.output.standardOutput, "", "no half of a part is printed")
    }

    // MARK: - Helpers

    private static let refusal = "--markdown goes with --help and no command, and not with --json"
    private static let alphaHelp = "#!/bin/bash\n#\n# Does the <alpha> work.\n#\n#   devkit alpha\n\nset -e\n"
    private static let betaHelp = "#!/usr/bin/env python3\n# Does the beta work.\n"

    private func expectedPart() -> String {
        HelpMarkdown.commandsPart(entries: [
            CatalogEntry(name: "alpha", summary: "Do the alpha work", interpreter: .bash,
                help: HelpExtractor.text(fromScript: Self.alphaHelp)),
            CatalogEntry(name: "beta", summary: "Do the beta work", interpreter: .python,
                help: HelpExtractor.text(fromScript: Self.betaHelp))
        ])
    }

    private struct Doubles {
        let output = SpyOutput()
        let launcher = ScriptPlayingLauncher()
        let locator = StubRepositoryLocator()
        let files = StubScratchFiles()
        let scripts = StubScriptTextSource()
    }

    private func makeSUT() -> (sut: CommandLineRunner, doubles: Doubles) {
        let doubles = Doubles()
        doubles.scripts.texts["alpha.sh"] = Self.alphaHelp
        doubles.scripts.texts["beta.py"] = Self.betaHelp
        let sut = CommandLineRunner(
            table: CommandTable(commands: [
                Command(name: "alpha", scriptPath: "Scripts/alpha.sh", summary: "Do the alpha work"),
                Command(name: "beta", scriptPath: "Scripts/beta.py", summary: "Do the beta work")
            ]),
            version: "0.1.2-test",
            resourceFolder: URL(fileURLWithPath: "/resources", isDirectory: true),
            workingDirectory: URL(fileURLWithPath: "/repo/sub", isDirectory: true),
            launcher: doubles.launcher,
            repositoryLocator: doubles.locator,
            directoryInspector: StubDirectoryInspector(),
            output: doubles.output,
            scriptText: doubles.scripts,
            scratchFiles: doubles.files
        )
        return (sut, doubles)
    }
}
