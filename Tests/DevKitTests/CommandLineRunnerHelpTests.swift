import XCTest
import Foundation
import DevKitCore

final class CommandLineRunnerHelpTests: XCTestCase {
    func test_commandHelp_printsTheHeaderOfTheScriptAndExitsZero() {
        let (sut, doubles) = makeSUT()
        doubles.scripts.texts["alpha.sh"] = "#!/bin/bash\n#\n# Does the alpha work.\n#\n#   devkit alpha\n\nset -e\n"

        let status = sut.run(arguments: ["alpha", "--help"])

        XCTAssertEqual(status, 0, "help is not an error")
        XCTAssertEqual(
            doubles.output.standardOutput, "\nDoes the alpha work.\n\n  devkit alpha\n", "the header, without the comment marks")
        XCTAssertEqual(doubles.output.standardError, "", "nothing on standard error")
        XCTAssertEqual(doubles.launcher.plans.count, 0, "the script did not run")
        XCTAssertEqual(doubles.scripts.asked.map(\.path), ["/resources/Scripts/alpha.sh"], "the script of the command was read")
    }

    func test_helpBeforeTheCommand_isTheSameAsAfterIt() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--help", "alpha"])

        XCTAssertEqual(status, 0, "help is not an error")
        XCTAssertEqual(doubles.scripts.asked.count, 1, "the script of alpha was read")
        XCTAssertEqual(doubles.launcher.plans.count, 0, "and not run")
    }

    func test_aHelpBehindAScriptArgument_isTheScripts() {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["alpha", "--analyze", "--help"])

        XCTAssertEqual(doubles.launcher.plans.first?.arguments, ["/resources/Scripts/alpha.sh", "--analyze", "--help"],
            "--help is devkit's only at the start of the arguments")
        XCTAssertEqual(doubles.scripts.asked.count, 0, "nothing was read for help")
    }

    func test_commandHelp_withJson_isAnEnvelopeWhoseTextIsTheHelp() throws {
        let (sut, doubles) = makeSUT()
        doubles.scripts.texts["alpha.sh"] = "#!/bin/bash\n# Does the alpha work.\n"

        let status = sut.run(arguments: ["alpha", "--help", "--json"])

        let document = try JSONSerialization.jsonObject(with: Data(doubles.output.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one JSON object")
        XCTAssertEqual(status, 0, "help is not an error")
        XCTAssertEqual(object["command"] as? String, "alpha", "the command")
        XCTAssertEqual(object["text"] as? String, "Does the alpha work.\n", "the help is the text")
        XCTAssertEqual(object["status"] as? String, "ok", "status ok")
        XCTAssertTrue(object["result"] is NSNull, "no result")
    }

    func test_help_ofAnUnknownCommand_isAUsageError() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["nope", "--help"])

        XCTAssertEqual(status, 64, "an unknown command")
        XCTAssertTrue(doubles.output.standardError.contains("unknown command 'nope'"), "it is named on standard error")
    }

    func test_help_ofAScriptThatCannotBeRead_isDevkitsFailure() {
        let (sut, doubles) = makeSUT()
        doubles.scripts.error = DevKitError.unreadableScript(path: "/resources/Scripts/alpha.sh", reason: "gone")

        let status = sut.run(arguments: ["alpha", "--help"])

        XCTAssertEqual(status, 70, "devkit's own failure")
        XCTAssertTrue(doubles.output.standardError.contains("cannot read /resources/Scripts/alpha.sh"), "the file is named")
    }

    func test_help_withoutACommand_isStillTheUsageText() {
        let (sut, doubles) = makeSUT()

        let status = sut.run(arguments: ["--help"])

        XCTAssertEqual(status, 0, "help is not an error")
        XCTAssertEqual(doubles.output.standardOutput,
            "Usage: devkit <command> [arguments]\n       devkit --help | --version\n\nCommands:\n" +
            "  alpha  Do the alpha work\n  beta   Do the beta work\n", "the text of the usage is not changed")
    }

    func test_catalog_listsEveryCommandInTheOrderOfTheTable() throws {
        let (sut, doubles) = makeSUT()
        doubles.scripts.texts["alpha.sh"] = "#!/bin/bash\n# Alpha help.\n"
        doubles.scripts.texts["beta.py"] = "#!/usr/bin/env python3\n# Beta help.\n"

        let status = sut.run(arguments: ["--help", "--json"])

        let document = try JSONSerialization.jsonObject(with: Data(doubles.output.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "one JSON object")
        let commands = try XCTUnwrap(object["commands"] as? [[String: Any]], "a list of commands")
        XCTAssertEqual(status, 0, "the catalog is not an error")
        XCTAssertEqual(object["schema"] as? Int, 2, "schema 2")
        let tool = try XCTUnwrap(object["tool"] as? [String: Any], "the tool is an object")
        XCTAssertEqual(tool["name"] as? String, "devkit", "the name of the tool")
        XCTAssertEqual(tool["version"] as? String, "0.1.2-test", "the version of the tool")
        XCTAssertEqual(commands.map { $0["name"] as? String }, ["alpha", "beta"], "in the order of the table")
        XCTAssertEqual(
            commands.map { $0["summary"] as? String }, ["Do the alpha work", "Do the beta work"], "the one-line summaries")
        XCTAssertEqual(commands.map { $0["interpreter"] as? String }, ["bash", "python"], "the interpreter of each")
        XCTAssertEqual(commands.map { $0["help"] as? String }, ["Alpha help.\n", "Beta help.\n"], "the help of each script")
        XCTAssertFalse(((object["exits"] as? [String: Any]) ?? [:]).isEmpty, "the exit contract is in the catalog")
        XCTAssertEqual(doubles.output.standardError, "", "nothing on standard error")
    }

    func test_catalog_keysOfTheEntriesAreInTheOrderOfTheDesign() throws {
        let (sut, doubles) = makeSUT()

        _ = sut.run(arguments: ["--json", "--help"])

        let text = doubles.output.standardOutput
        let positions = try ["schema", "tool", "exits", "commands"].map { key in
            try XCTUnwrap(text.range(of: "\"\(key)\":"), "the key \(key) is written").lowerBound
        }
        XCTAssertEqual(positions, positions.sorted(), "schema, tool, exits, commands")
        let entry = try XCTUnwrap(text.range(of: "\"name\":"), "an entry").lowerBound
        let order = try ["name", "summary", "interpreter", "help"].map { key in
            try XCTUnwrap(text.range(of: "\"\(key)\":", range: entry..<text.endIndex), "the key \(key)").lowerBound
        }
        XCTAssertEqual(order, order.sorted(), "name, summary, interpreter, help")
    }

    func test_catalog_ofAScriptThatCannotBeRead_isDevkitsFailure() throws {
        let (sut, doubles) = makeSUT()
        doubles.scripts.error = DevKitError.unreadableScript(path: "/resources/Scripts/alpha.sh", reason: "gone")

        let status = sut.run(arguments: ["--help", "--json"])

        XCTAssertEqual(status, 70, "devkit's own failure")
        let document = try JSONSerialization.jsonObject(with: Data(doubles.output.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "even then one JSON object, an envelope")
        XCTAssertEqual((object["error"] as? [String: Any])?["kind"] as? String, "environment", "kind environment")
    }

    // MARK: - Helpers

    struct Doubles {
        let output = SpyOutput()
        let launcher = ScriptPlayingLauncher()
        let locator = StubRepositoryLocator()
        let files = StubScratchFiles()
        let scripts = StubScriptTextSource()
    }

    private func makeSUT() -> (sut: CommandLineRunner, doubles: Doubles) {
        let doubles = Doubles()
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
