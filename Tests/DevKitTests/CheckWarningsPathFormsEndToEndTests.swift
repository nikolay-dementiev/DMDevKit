import XCTest
import Foundation

/// xcodebuild prints the path a checkout was reached through and SwiftPM the real one, and a build run from a real path still prints the
/// link of macOS itself (`/var` for `/private/var`): `check-warnings` finds a warning whichever form the log prints and whichever the root is.
final class CheckWarningsPathFormsEndToEndTests: XCTestCase {
    func test_everyFormOfTheRootAgainstEveryFormOfTheLog_findsTheWarningTheCleanBuildAndTheBuildThatCompiledNothing() throws {
        let rig = try makeRig()
        // The root the script is given, and the path the log prints.
        let forms: [(label: String, root: String, printed: String)] = [
            ("the root as the system gave it, the log prints that path", rig.checkout, rig.checkout),
            ("the root as the system gave it, the log prints the real path", rig.checkout, rig.physical),
            ("the root through a link, the log prints the link", rig.link, rig.link),
            ("the root through a link, the log prints the real path", rig.link, rig.physical),
            ("the real root, the log prints the path the system gave", rig.physical, rig.checkout)
        ]

        for form in forms {
            let warned = try rig.run(log: [rig.compileXcode(form.printed), rig.warning(form.printed)].joined(separator: "\n"), root: form.root)
            let clean = try rig.run(log: rig.compileSwiftPM(form.printed), root: form.root)
            let nothing = try rig.run(log: rig.namesOnly(form.printed), root: form.root)

            XCTAssertEqual(warned.status, 1, "\(form.label): a warning in the checkout: \(warned.standardOutput)\(warned.standardError)")
            XCTAssertTrue(warned.standardOutput.contains("Sources/Lib/A.swift:3:5: warning"), "\(form.label): the warning is printed")
            XCTAssertEqual(clean.status, 0, "\(form.label): a clean build: \(clean.standardOutput)\(clean.standardError)")
            XCTAssertEqual(nothing.status, 2, "\(form.label): a build that compiled nothing: \(nothing.standardOutput)\(nothing.standardError)")
            XCTAssertTrue(nothing.standardError.contains("compiled nothing"), "\(form.label): and says so")
        }
    }

    // MARK: - Helpers

    private func makeRig() throws -> CheckWarningsRig {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return try CheckWarningsRig(fixture: fixture, testCase: Self.self)
    }
}
