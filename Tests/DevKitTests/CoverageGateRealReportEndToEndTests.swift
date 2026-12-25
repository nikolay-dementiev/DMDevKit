import XCTest
import Foundation

/// `devkit coverage-gate` on a report that the real `xccov` of this machine makes of a tiny package, so that the synthetic
/// reports of the other tests cannot drift from the real shape unseen. The package has ten covered functions and one that is
/// not, each of three lines, one file that the settings leave out and one type that they leave out.
///
/// Where `xccov` cannot read the bundle the test is skipped with its words; when `CI` is set a skip is a failure.
final class CoverageGateRealReportEndToEndTests: XCTestCase {
    func test_theNumbersOfARealReport_areTheOnesKnownFromTheSource() throws {
        let sut = try makeSUT()

        let passing = try sut.gate(floor: "90")
        try skipWhenXccovCannotRead(passing)
        let failing = try sut.gate(floor: "91")

        XCTAssertEqual(passing.status, 0, "30 of 33 lines are at least 90 percent: \(passing.standardError)")
        XCTAssertTrue(passing.standardOutput.hasPrefix("coverage-gate: Lib 90.91 % of lines (30 of 33), floor 90 %.\n"),
            "ten covered functions and one that is not: \(passing.standardOutput)")
        XCTAssertTrue(passing.standardOutput.contains("  left out: Out.swift (3 lines): no host runs it\n"),
            "the file is left out: \(passing.standardOutput)")
        let type = "  left out: 3 lines of the functions of Preview: only the canvas runs it\n"
        XCTAssertTrue(passing.standardOutput.contains(type), "the type is left out: \(passing.standardOutput)")
        XCTAssertEqual(failing.status, 1, "a floor just above the number: \(failing.standardError)")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func gate(floor: String) throws -> Captured {
            try ("DEVKIT_CONF_VERSION=1\nSOURCE_DIR=\"Sources/Lib\"\nCOVERAGE_TARGET=\"Lib\"\nCOVERAGE_FLOOR=\(floor)\n"
                + "COVERAGE_EXCLUDE_FILES=(\"Out.swift|no host runs it\")\n"
                + "COVERAGE_EXCLUDE_TYPES=(\"Preview|only the canvas runs it\")\n")
                .write(to: repository.appendingPathComponent("devkit.conf"), atomically: true, encoding: .utf8)
            return try fixture.capture(devkit.path, ["coverage-gate", "result.xcresult"], in: repository)
        }
    }

    private func skipWhenXccovCannotRead(_ result: Captured) throws {
        guard result.status == 2, result.standardError.contains("xccov could not read a coverage report") else { return }
        if ProcessInfo.processInfo.environment["CI"] != nil {
            XCTFail("xccov cannot read the bundle of this runner: \(result.standardError)")
        }
        throw XCTSkip("xccov cannot read the bundle of this machine: \(result.standardError)")
    }

    private func makeSUT() throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        // Not the temporary folder: xccov drops the files of a package built under a symbolic link such as /var or /tmp.
        let built = EndToEndFixture.devkitURL(for: Self.self).deletingLastPathComponent()
        let repository = URL(fileURLWithPath: EndToEndFixture.realPath(built), isDirectory: true)
            .appendingPathComponent("coverage-gate-real-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: repository) }
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        let initialized = try fixture.capture("/usr/bin/env", ["git", "init", "-q"], in: repository)
        XCTAssertEqual(initialized.status, 0, "a repository of its own: \(initialized.standardError)")
        for (path, text) in Self.package {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let test = try fixture.capture("/usr/bin/xcrun", ["xcodebuild", "test", "-scheme", "Lib", "-destination",
            "platform=macOS", "-derivedDataPath", repository.appendingPathComponent("dd").path, "-enableCodeCoverage", "YES",
            "-resultBundlePath", repository.appendingPathComponent("result.xcresult").path, "-quiet"], in: repository,
            timeout: EndToEndFixture.fullSelfTestTimeout)
        XCTAssertEqual(test.status, 0, "the tiny package builds and tests: \(test.standardOutput.suffix(2000))")
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }

    private static let package = [
        "Package.swift": """
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(
            name: "Lib",
            platforms: [.macOS(.v13)],
            products: [.library(name: "Lib", targets: ["Lib"])],
            targets: [.target(name: "Lib"), .testTarget(name: "LibTests", dependencies: ["Lib"])]
        )

        """,
        "Sources/Lib/A.swift": (1...10).map { "public func covered\($0)() -> Int {\n    return \($0)\n}\n" }.joined()
            + "public func uncovered() -> Int {\n    return 0\n}\n"
            + "public enum Preview {\n    public static func show() -> Int {\n        return 1\n    }\n}\n",
        "Sources/Lib/Out.swift": "public func render() -> Int {\n    return 2\n}\n",
        "Tests/LibTests/LibTests.swift": """
        import XCTest
        import Lib

        final class LibTests: XCTestCase {
            func test_covered() {
                let sum = covered1() + covered2() + covered3() + covered4() + covered5()
                    + covered6() + covered7() + covered8() + covered9() + covered10()
                XCTAssertEqual(sum, 55, "the ten functions")
            }
        }

        """
    ]
}
