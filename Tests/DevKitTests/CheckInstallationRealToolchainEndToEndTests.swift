import XCTest
import Foundation

/// `devkit check-installation` with the real `swift` and `git` on a tiny package for the Mac, with no dependency and no
/// network: the real forms of the dump and of Package.resolved, which the stand-in toolchain only imitates.
final class CheckInstallationRealToolchainEndToEndTests: XCTestCase {
    func test_theRealToolchain_buildsTheReadmeManifestFromATaggedCopy_andFindsASourceThatDoesNotCompile() throws {
        let sut = try makeSUT()

        let passing = try sut.run()
        try "public func answer() -> Int { \"no\" }\n"
            .write(to: sut.repository.appendingPathComponent("Sources/Lib/Lib.swift"), atomically: true, encoding: .utf8)
        let failing = try sut.run()

        XCTAssertEqual(passing.status, 0, "every check holds: \(passing.standardError.suffix(3000))")
        XCTAssertTrue(passing.standardOutput.contains("pointed at a copy tagged 1.0.0, resolves and builds for the host"),
            "the copy was built: \(passing.standardOutput)")
        XCTAssertEqual(failing.status, 1, "the sources do not compile: \(failing.standardError.suffix(3000))")
        XCTAssertTrue(failing.standardError.contains("does not resolve or build by version"),
            "the finding: \(failing.standardError.suffix(3000))")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run() throws -> Captured {
            _ = try fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: repository)
            return try fixture.capture(devkit.path, ["check-installation"], in: repository,
                timeout: EndToEndFixture.fullSelfTestTimeout)
        }
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        let url = "https://example.com/Lib.git"
        let readme = "```swift\n// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"App\", "
            + "platforms: [.macOS(.v13)], dependencies: [.package(url: \"\(url)\", from: \"1.0.0\")], targets: ["
            + ".executableTarget(name: \"App\", dependencies: [.product(name: \"Lib\", package: \"Lib\")])])\n```\n"
        let files = [
            "Package.swift": "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name: \"Lib\", "
                + "platforms: [.macOS(.v13)], products: [.library(name: \"Lib\", targets: [\"Lib\"])], "
                + "targets: [.target(name: \"Lib\")])\n",
            "Sources/Lib/Lib.swift": "public func answer() -> Int { 42 }\n",
            "README.md": readme,
            "CHANGELOG.md": "## [1.0.0] - 2026-01-01\n",
            "devkit.conf": "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\nINSTALL_URL=\"\(url)\"\n",
            ".gitignore": ".build/\n"
        ]
        for (path, text) in files {
            let file = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }
}
