import XCTest
import Foundation
import DevKitCore

/// The README and the command reference of DMDevKit list every command that `devkit --help` lists. This runs
/// `check-cli-docs` on this repository, so a command that is added or renamed without its documentation fails here.
final class CommandDocumentationEndToEndTests: XCTestCase {
    func test_everyCommandOfTheTable_hasAnEntryAndAHeading() throws {
        let (fixture, root) = try makeSUT()
        let names = CommandTable.standard.commands.map(\.name)

        let result = try fixture.capture(EndToEndFixture.devkitURL(for: Self.self).path,
            ["check-cli-docs", "--expect"] + names, in: root, environment: fixture.shimmedEnvironment(), timeout: 60)

        XCTAssertEqual(result.status, 0, "every command is documented: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, "check-cli-docs: all \(names.count) commands are documented.\n",
            "each name of the table was asked for")
    }

    // MARK: - Helpers

    /// A fixture for the shimmed environment, and the root of this repository, which the command reads.
    private func makeSUT() throws -> (fixture: EndToEndFixture, root: URL) {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return (fixture, root)
    }
}
