import XCTest
import Foundation
import DevKitContract

final class CommandCatalogTests: XCTestCase {
    func test_anEntryWithoutAnInterpreter_hasNoInterpreterKey() throws {
        let entry = CatalogEntry(name: "build", summary: "Build it", interpreter: nil, help: "Builds.\n")

        let commands = try commands(of: [entry])

        XCTAssertEqual(commands.count, 1, "one command")
        XCTAssertEqual(commands[0].keys.sorted(), ["help", "name", "summary"], "the key is left out, not null")
    }

    func test_anEntryWithAnInterpreter_keepsTheKeyBetweenSummaryAndHelp() {
        let entry = CatalogEntry(name: "lint", summary: "Lint it", interpreter: .python, help: "h")

        let document = CommandCatalog.document(tool: ToolIdentity(name: "t", version: "1"), entries: [entry])

        XCTAssertTrue(document.contains("\"summary\":\"Lint it\",\"interpreter\":\"python\",\"help\":\"h\"}"),
            "the order of the keys of an entry with an interpreter is as in schema 2: \(document)")
    }

    // MARK: - Helpers

    private func commands(of entries: [CatalogEntry]) throws -> [[String: Any]] {
        let document = CommandCatalog.document(tool: ToolIdentity(name: "t", version: "1"), entries: entries)
        let object = try JSONSerialization.jsonObject(with: Data(document.utf8)) as? [String: Any]
        return try XCTUnwrap(object?["commands"] as? [[String: Any]], "commands: \(document)")
    }
}
