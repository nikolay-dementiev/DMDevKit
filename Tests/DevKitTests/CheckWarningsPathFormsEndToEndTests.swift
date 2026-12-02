import XCTest
import Foundation

/// xcodebuild prints the path a checkout was reached through and SwiftPM the real one, and a build run from a real
/// path still prints the link of macOS itself (`/var` for `/private/var`): `check-warnings` finds a warning
/// whichever form the log prints and whichever the root is.
final class CheckWarningsPathFormsEndToEndTests: XCTestCase {
    /// The root the script is given, and the path the log prints.
    private struct Form {
        let label: String
        let root: String
        let printed: String
    }

    func test_everyFormOfTheRootAgainstEveryFormOfTheLog_findsTheWarningTheCleanBuildAndTheBuildThatCompiledNothing() throws {
        let rig = try makeRig()
        let forms = [
            Form(label: "the root as the system gave it, the log prints that path", root: rig.checkout, printed: rig.checkout),
            Form(
                label: "the root as the system gave it, the log prints the real path",
                root: rig.checkout, printed: rig.physical),
            Form(label: "the root through a link, the log prints the link", root: rig.link, printed: rig.link),
            Form(label: "the root through a link, the log prints the real path", root: rig.link, printed: rig.physical),
            Form(label: "the real root, the log prints the path the system gave", root: rig.physical, printed: rig.checkout)
        ]

        for form in forms {
            let warnedLog = [rig.compileXcode(form.printed), rig.warning(form.printed)].joined(separator: "\n")
            let warned = try rig.run(log: warnedLog, root: form.root)
            let clean = try rig.run(log: rig.compileSwiftPM(form.printed), root: form.root)
            let nothing = try rig.run(log: rig.namesOnly(form.printed), root: form.root)
            let label = form.label

            XCTAssertEqual(
                warned.status, 1, "\(label): a warning in the checkout: \(warned.standardOutput)\(warned.standardError)")
            XCTAssertTrue(
                warned.standardOutput.contains("Sources/Lib/A.swift:3:5: warning"), "\(label): the warning is printed")
            XCTAssertEqual(
                clean.status, 0, "\(label): a clean build: \(clean.standardOutput)\(clean.standardError)")
            XCTAssertEqual(
                nothing.status, 2, "\(label): a build that compiled nothing: \(nothing.standardOutput)\(nothing.standardError)")
            XCTAssertTrue(nothing.standardError.contains("compiled nothing"), "\(label): and says so")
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
