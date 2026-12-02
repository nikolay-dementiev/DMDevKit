import XCTest
import Foundation
import DevKitCore

/// What every command of `CommandTable.standard` owes a caller, checked on the built `devkit`: a header that names the
/// command and its exit statuses, and a mistake in the arguments that `--json` turns into one document.
final class CommandContractEndToEndTests: XCTestCase {
    func test_everyCommand_printsAHeaderThatNamesItselfAndItsExitStatuses() throws {
        let sut = try makeSUT()
        var faults: [String] = []

        for name in Self.names {
            let result = try sut.fixture.capture(sut.devkit.path, [name, "--help"], in: sut.repository)

            if result.status != 0 { faults.append("\(name): --help exits \(result.status): \(result.standardError)") }
            if !result.standardOutput.contains("devkit \(name)") {
                faults.append("\(name): the header never says 'devkit \(name)'")
            }
            if result.standardOutput.range(of: "exit (status|code)", options: [.regularExpression, .caseInsensitive]) == nil {
                faults.append("\(name): the header has no paragraph on its exit statuses")
            }
        }

        XCTAssertEqual(faults, [], "every command documents itself the same way")
    }

    func test_everyCommand_turnsAMistakeInItsArgumentsIntoOneDocumentWithStatusTwo() throws {
        let sut = try makeSUT()
        var faults: [String] = []

        for name in Self.names where !Self.ignoreArguments.contains(name) {
            let result = try sut.fixture.capture(sut.devkit.path, ["--json", name, "--no-such-option-for-the-contract"],
                in: sut.repository, environment: sut.fixture.shimmedEnvironment(), timeout: 60)

            let document = try? JSONSerialization.jsonObject(with: Data(result.standardOutput.utf8))
            guard let envelope = document as? [String: Any] else {
                faults.append("\(name): standard output is not one JSON object: \(result.standardOutput.prefix(120))")
                continue
            }
            if envelope["command"] as? String != name {
                faults.append("\(name): the document names \(String(describing: envelope["command"]))")
            }
            if envelope["status"] as? String != "usage" {
                faults.append("\(name): status \(String(describing: envelope["status"]))")
            }
            if envelope["exit"] as? Int != 2 || result.status != 2 { faults.append("\(name): exit \(result.status)") }
            if result.standardOutput.utf8.contains(0x1B) { faults.append("\(name): a color code reached the document") }
        }

        XCTAssertEqual(faults, [], "a refused call is a usage error with exit 2, whatever the command")
    }

    func test_theCatalog_carriesTheHeaderThatEachCommandPrints() throws {
        let sut = try makeSUT()

        let catalog = try sut.fixture.capture(sut.devkit.path, ["--help", "--json"], in: sut.repository)

        let document = try JSONSerialization.jsonObject(with: Data(catalog.standardOutput.utf8))
        let object = try XCTUnwrap(document as? [String: Any], "the catalog is one JSON object")
        let entries = try XCTUnwrap(object["commands"] as? [[String: Any]], "a list of commands")
        for entry in entries {
            let name = try XCTUnwrap(entry["name"] as? String, "every entry has a name")
            let printed = try sut.fixture.capture(sut.devkit.path, [name, "--help"], in: sut.repository)

            XCTAssertEqual(entry["help"] as? String, printed.standardOutput, "\(name): the catalog and --help say the same")
            XCTAssertFalse((entry["summary"] as? String ?? "").isEmpty, "\(name): the entry has a summary")
        }
    }

    // MARK: - Helpers

    private static let names = CommandTable.standard.commands.map(\.name)

    /// Commands that read no argument and run the same with any: a known gap of their scripts, kept out of the mistake
    /// check until a task makes them refuse what they do not take (phase 4, exit normalization).
    private static let ignoreArguments: Set<String> = ["check-lint-tool"]

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return SUT(fixture: fixture, repository: try fixture.makeRepository(), devkit: EndToEndFixture.devkitURL(for: Self.self))
    }
}
