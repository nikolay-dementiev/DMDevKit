import XCTest
import Foundation

/// The library product DevKitContract is for the feature CLIs of the libraries, which end with the same exit contract and
/// print the same envelope. A package outside the target graph of DMDevKit depends on it by path and prints an envelope;
/// it has to be the one `devkit` prints.
final class ContractConsumerEndToEndTests: XCTestCase {
    func test_aPackageOutsideTheGraph_printsTheEnvelopeThatDevkitPrints() throws {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let devkit = EndToEndFixture.devkitURL(for: Self.self)
        let version = try fixture.capture(devkit.path, ["--version"], in: directory).standardOutput
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = try fixture.capture(devkit.path, ["--version", "--json"], in: directory)
        let package = Self.consumerPackage()

        let printed = try fixture.capture("/usr/bin/swift",
            ["run", "--package-path", package.path, "--scratch-path", directory.appendingPathComponent("consumer-build").path,
                "consumer", version],
            in: directory, timeout: 600)

        XCTAssertEqual(printed.status, 0,
            "the consumer builds against the product and runs: \(printed.standardError.suffix(600))")
        XCTAssertEqual(printed.standardOutput, expected.standardOutput, "the same envelope, byte for byte")
    }

    private static func consumerPackage(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)").deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ContractConsumer", isDirectory: true)
    }
}
