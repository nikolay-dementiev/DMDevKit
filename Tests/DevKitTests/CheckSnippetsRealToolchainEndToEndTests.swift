import XCTest
import Foundation

/// `devkit check-snippets` with the real `swift` and `xcodebuild` on a tiny package, so that the form of the logs that the
/// stand-in toolchain prints cannot drift from the real one unseen: one manifest, one block for a command-line tool and one
/// for iOS, and then a block with a warning.
final class CheckSnippetsRealToolchainEndToEndTests: XCTestCase {
    func test_theRealToolchain_passesCleanBlocks_andFindsAWarning() throws {
        let sut = try makeSUT()
        let clean = ["// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\")\n",
            "import Lib\nprint(answer())\n", "import SwiftUI\nimport Lib\nlet text = Text(\"\\(answer())\")\n"]

        let passing = try sut.run(blocks: clean)
        let unchanged = "func show() {\n    var unchanged = answer()\n    print(unchanged)\n}\nshow()\n"
        let failing = try sut.run(blocks: ["import Lib\n" + unchanged])

        XCTAssertEqual(passing.status, 0, "the three blocks build: \(passing.standardError.suffix(3000))")
        XCTAssertTrue(passing.standardOutput.contains("1 manifest, 1 for a command-line tool, 1 for iOS"),
            "one of each kind: \(passing.standardOutput)")
        XCTAssertEqual(failing.status, 1, "a variable that is never changed: \(failing.standardError.suffix(3000))")
        XCTAssertTrue(failing.standardError.contains("a block has a warning:"), "found: \(failing.standardError.suffix(3000))")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(blocks: [String]) throws -> Captured {
            try blocks.map { "```swift\n\($0)```\n" }.joined()
                .write(to: repository.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
            _ = try fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: repository)
            return try fixture.capture(devkit.path, ["check-snippets"], in: repository,
                timeout: EndToEndFixture.fullSelfTestTimeout)
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        let files = [
            "Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Lib\", "
                + "platforms: [.iOS(.v17), .macOS(.v13)], products: [.library(name: \"Lib\", targets: [\"Lib\"])], "
                + "targets: [.target(name: \"Lib\")])\n",
            "Sources/Lib/Lib.swift": "public func answer() -> Int {\n    return 42\n}\n",
            "devkit.conf": "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\n",
            ".gitignore": ".build/\n"
        ]
        for (path, text) in files {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }
}
