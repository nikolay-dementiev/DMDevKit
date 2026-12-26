import XCTest
import Foundation

/// The scripts end with 0, 1 or 2. A literal status above 2 in a script is either a fault of the contract or a fake that a
/// self-test plants, and the second kind is named here with its reason, so that a new literal cannot slip in unseen.
final class ExitContractInventoryTests: XCTestCase {
    func test_noScriptEndsWithAStatusOutsideTheContract_exceptTheListedFakes() throws {
        let offending = try literalStatuses().filter { entry in !Self.allowed.contains { $0.covers(entry) } }

        XCTAssertEqual(offending.map(\.description), [], "a status above 2 in a script, which the contract does not have")
    }

    func test_everyListedFake_stillMatchesALine() throws {
        let found = try literalStatuses()

        let stale = Self.allowed.filter { allowed in !found.contains { allowed.covers($0) } }

        XCTAssertEqual(stale.map { "\($0.file): \($0.needle)" }, [], "an entry of the list that matches no line is removed")
    }

    // MARK: - The list

    private struct Allowed {
        let file: String
        let needle: String
        let reason: String

        func covers(_ entry: Literal) -> Bool { entry.file == file && entry.line.contains(needle) }
    }

    private static let allowed = [
        Allowed(file: "Scripts/check-wrappers.sh", needle: "exit 99", reason: "a fake xcrun and a fake curl that must never run"),
        Allowed(file: "Scripts/check-release.sh", needle: "merge-base", reason: "a fake git of the self-test"),
        Allowed(file: "Scripts/check-release.sh", needle: "--merged", reason: "a fake git of the self-test"),
        Allowed(file: "Scripts/check-release.sh", needle: "cannot run for", reason: "a fake check script that fails"),
        Allowed(file: "Scripts/prepare-simulator.sh", needle: "sys.exit(",
            reason: "the resolve helper: the shell reads its status"),
        Allowed(file: "Scripts/lib/ci-changes-self-test.sh", needle: "exit 128", reason: "a fake git that fails"),
        Allowed(file: "Scripts/lib/ci-changes-proof-self-test.sh", needle: "exit 129",
            reason: "a fake git that has no merge-tree --write-tree"),
        Allowed(file: "Scripts/lib/check-cli-docs-self-test.py", needle: "exit 3", reason: "the text of a fake command"),
        Allowed(file: "Scripts/check-lint-tool.sh", needle: "exit 9", reason: "a fake unzip that fails"),
        Allowed(file: "Scripts/check-lint-tool.sh", needle: "exit 22", reason: "a fake curl that is refused"),
        Allowed(file: "Scripts/launch-example.sh", needle: "trap 'exit 129' HUP", reason: "128 + n of the contract: HUP"),
        Allowed(file: "Scripts/launch-example.sh", needle: "trap 'exit 130' INT", reason: "128 + n of the contract: INT"),
        Allowed(file: "Scripts/launch-example.sh", needle: "trap 'exit 143' TERM", reason: "128 + n of the contract: TERM"),
        Allowed(file: "Scripts/check-installation.sh", needle: "trap 'SIGNAL=129; exit 129' HUP",
            reason: "128 + n of the contract: HUP"),
        Allowed(file: "Scripts/check-installation.sh", needle: "trap 'SIGNAL=130; exit 130' INT",
            reason: "128 + n of the contract: INT"),
        Allowed(file: "Scripts/check-installation.sh", needle: "trap 'SIGNAL=143; exit 143' TERM",
            reason: "128 + n of the contract: TERM"),
        Allowed(file: "Scripts/check-snippets.sh", needle: "trap 'SIGNAL=129; exit 129' HUP",
            reason: "128 + n of the contract: HUP"),
        Allowed(file: "Scripts/check-snippets.sh", needle: "trap 'SIGNAL=130; exit 130' INT",
            reason: "128 + n of the contract: INT"),
        Allowed(file: "Scripts/check-snippets.sh", needle: "trap 'SIGNAL=143; exit 143' TERM",
            reason: "128 + n of the contract: TERM")
    ]

    // MARK: - Reading the scripts

    private struct Literal: CustomStringConvertible {
        let file: String
        let number: Int
        let line: String
        var description: String { "\(file):\(number): \(line.trimmingCharacters(in: .whitespaces))" }
    }

    private func literalStatuses() throws -> [Literal] {
        let folder = EndToEndFixture.resourceFolder(for: Self.self)
        let expression = try NSRegularExpression(pattern: #"(?:\bexit |\\nexit |\breturn |sys\.exit\()\s*([0-9]+)"#)
        var found: [Literal] = []
        let names = try XCTUnwrap(FileManager.default.enumerator(atPath: folder.path), "the resource folder can be read")
        for case let name as String in names where name == "run.sh" || name.hasSuffix(".sh") || name.hasSuffix(".py") {
            let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                let outside = expression.matches(in: line, range: range).contains { match in
                    guard let digits = Range(match.range(at: 1), in: line), let value = Int(line[digits]) else { return false }
                    return value > 2
                }
                if outside { found.append(Literal(file: name, number: index + 1, line: line)) }
            }
        }
        XCTAssertFalse(found.isEmpty, "the fakes of the list are found, so the scan reads the scripts")
        return found
    }
}
