import XCTest
import Foundation
import DevKitCore

/// The per-command part of `Documentation/CLI.md` is generated from the headers of the scripts. This regenerates it and fails
/// on any difference: a header edited without regenerating, a command added to the table without an entry, or the committed
/// part edited by hand.
final class CliReferenceSyncTests: XCTestCase {
    func test_theCommittedPart_isWhatTheBinaryPrints() throws {
        let fixture = try makeFixture()
        let committed = try committedPart(of: referenceText())

        let result = try fixture.capture(EndToEndFixture.devkitURL(for: Self.self).path, ["--help", "--markdown"], timeout: 60)

        XCTAssertEqual(result.status, 0, "the part is printed: \(result.standardError)")
        XCTAssertEqual(result.standardOutput, committed, Self.advice)
    }

    func test_theCommittedPart_isWhatTheHeadersRenderTo() throws {
        let generated = try generate(resources: EndToEndFixture.resourceFolder(for: Self.self), table: .standard)

        XCTAssertEqual(try committedPart(of: referenceText()), generated, Self.advice)
    }

    func test_everyCommandOfTheTable_hasAnEntryInTheCommittedPart() throws {
        let committed = try committedPart(of: referenceText())

        for command in CommandTable.standard.commands {
            XCTAssertTrue(committed.contains("\n### \(command.name)\n"), "\(command.name) has an entry. \(Self.advice)")
        }
    }

    // MARK: - The discriminators: each of these is a difference the test must see

    func test_aHeaderEditedWithoutRegenerating_isSeen() throws {
        let fixture = try makeFixture()
        let resources = try copyOfResources(in: fixture)
        let script = resources.appendingPathComponent("Scripts/lint.sh")
        let text = try String(contentsOf: script, encoding: .utf8)
        try text.replacingOccurrences(of: "# Lints the repository", with: "# Checks the repository")
            .write(to: script, atomically: true, encoding: .utf8)

        let generated = try generate(resources: resources, table: .standard)

        XCTAssertNotEqual(try committedPart(of: referenceText()), generated, "an edit of a header changes the generated part")
    }

    func test_aCommandAddedToTheTableWithoutAnEntry_isSeen() throws {
        let fixture = try makeFixture()
        let resources = try copyOfResources(in: fixture)
        try "#!/bin/bash\n# Does the extra work.\n".write(
            to: resources.appendingPathComponent("Scripts/extra.sh"), atomically: true, encoding: .utf8)
        let table = CommandTable(
            commands: CommandTable.standard.commands + [Command(name: "extra", scriptPath: "Scripts/extra.sh", summary: "Extra")])

        let generated = try generate(resources: resources, table: table)

        XCTAssertNotEqual(try committedPart(of: referenceText()), generated, "a command of the table has an entry in the part")
        XCTAssertTrue(generated.contains("\n### extra\n"), "and the entry is the new one")
    }

    func test_theCommittedPartEditedByHand_isSeen() throws {
        let committed = try committedPart(of: referenceText())
        let edited = committed.replacingOccurrences(of: "### lint\n", with: "### lint\n\nA sentence written by hand.\n")

        let generated = try generate(resources: EndToEndFixture.resourceFolder(for: Self.self), table: .standard)

        XCTAssertNotEqual(edited, generated, "a hand edit of the committed part is not what the headers render to")
        XCTAssertNotEqual(edited, committed, "and the edit did change the text")
    }

    // MARK: - Helpers

    private static let advice = "Regenerate the part: { sed '/^<!-- devkit:commands:begin -->$/,$d' Documentation/CLI.md; "
        + "swift run devkit --help --markdown; } > CLI.new && mv CLI.new Documentation/CLI.md"

    private func makeFixture() throws -> EndToEndFixture {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return fixture
    }

    private func referenceText() throws -> String {
        let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Documentation/CLI.md"), encoding: .utf8)
    }

    /// The lines from the begin marker to the end marker, as `devkit --help --markdown` prints them.
    private func committedPart(of document: String) throws -> String {
        let lines = document.components(separatedBy: "\n")
        let begin = try XCTUnwrap(lines.firstIndex(of: HelpMarkdown.beginMarker), "CLI.md has the begin marker")
        let end = try XCTUnwrap(lines.firstIndex(of: HelpMarkdown.endMarker), "CLI.md has the end marker")
        return lines[begin...end].joined(separator: "\n") + "\n"
    }

    /// What the part is for the scripts in this folder and the commands of this table.
    private func generate(resources: URL, table: CommandTable) throws -> String {
        let entries = try table.commands.map { command in
            let script = try String(contentsOf: resources.appendingPathComponent(command.scriptPath), encoding: .utf8)
            return CatalogEntry(
                name: command.name, summary: command.summary, interpreter: command.interpreter,
                help: HelpExtractor.text(fromScript: script))
        }
        return HelpMarkdown.commandsPart(entries: entries)
    }

    private func copyOfResources(in fixture: EndToEndFixture) throws -> URL {
        let copy = fixture.directory.appendingPathComponent("resources", isDirectory: true)
        try FileManager.default.copyItem(at: EndToEndFixture.resourceFolder(for: Self.self), to: copy)
        return copy
    }
}
