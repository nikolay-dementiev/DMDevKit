import XCTest
import Foundation

/// What `devkit check-snippets` reads and refuses before it builds anything. No compiler is needed: every case ends on a
/// finding of the reading, or with nothing to build.
final class CheckSnippetsReadingEndToEndTests: XCTestCase {
    // MARK: - The files

    func test_aTrackedMarkdownFileTwoFoldersDeep_isRead_andAnUntrackedOneIsNot() throws {
        let sut = try makeSUT(files: ["docs/a/b.md": "```swift\nlet x = 1\n"], untracked: ["new.md": "```Swift\n```\n"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("docs/a/b.md: the Swift block that starts on line 1 is not closed"),
            "the tracked file: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("new.md"), "an untracked file is not read: \(result.standardError)")
    }

    // MARK: - Fences

    func test_aFenceOfAnotherShape_isAFinding_notASkippedBlock() throws {
        for fence in ["~~~swift", "``` swift", "```Swift", "- ```swift", "> ```swift", "```swift title"] {
            let result = try makeSUT(files: ["README.md": "text\n\(fence)\nlet x = 1\n"]).run()

            XCTAssertEqual(result.status, 1, "\(fence): \(result.standardError)")
            let finding = "README.md:2: write a Swift block's fence as ```swift on a line of its own"
            XCTAssertTrue(result.standardError.contains(finding), "\(fence): \(result.standardError)")
        }
    }

    func test_insideABlock_everyLineIsContent() throws {
        let sut = try makeSUT(files: ["README.md": "```swift\n~~~swift\n```\n~~~Swift\n"])

        let result = try sut.run()

        XCTAssertTrue(result.standardError.contains("README.md:4:"), "the fence after the block: \(result.standardError)")
        XCTAssertFalse(result.standardError.contains("README.md:2:"), "a line inside the block: \(result.standardError)")
    }

    // MARK: - Doc comments

    func test_aDocCommentBlockThatRunsIntoCode_isAFinding() throws {
        let sut = try makeSUT(files: ["Sources/Lib/A.swift": "/// ```swift\n/// let x = 1\nfunc a() {}\n"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Sources/Lib/A.swift:1: the Swift block of this doc comment is not closed"),
            "the fence is named: \(result.standardError)")
    }

    func test_aDocCommentBlockThatIsOpenAtTheEndOfTheFile_isAFinding() throws {
        // No newline at the end: nothing comes after the last line of the block.
        let sut = try makeSUT(files: ["Sources/Lib/A.swift": "/// ```swift\n/// let x = 1"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        XCTAssertTrue(result.standardError.contains("Sources/Lib/A.swift:1: the Swift block of this doc comment is not closed"),
            "the fence is named: \(result.standardError)")
    }

    func test_aBlockInABlockComment_isRefused_notSkipped() throws {
        let sut = try makeSUT(files: ["Sources/Lib/A.swift": "/**\n```swift\nlet x = 1\n```\n*/\nfunc a() {}\n"])

        let result = try sut.run()

        XCTAssertEqual(result.status, 1, "a finding: \(result.standardError)")
        let finding = "Sources/Lib/A.swift:2: a Swift block outside a /// comment is not compiled"
        XCTAssertTrue(result.standardError.contains(finding), "the line is named: \(result.standardError)")
    }

    // MARK: - Nothing to check, and usage

    func test_noBlockAtAll_isStatus2() throws {
        let result = try makeSUT(files: ["README.md": "no code here\n", "Sources/Lib/A.swift": "/// text\nfunc a() {}\n"]).run()

        XCTAssertEqual(result.status, 2, "a check of nothing proves nothing: \(result.standardError)")
        let reason = "the documentation has no Swift block."
        XCTAssertTrue(result.standardError.contains(reason), "the reason: \(result.standardError)")
    }

    func test_anArgument_isStatus2_andNothingIsChecked() throws {
        let sut = try makeSUT(files: ["README.md": "~~~swift\n"])

        for argument in ["x", "--verbose"] {
            let result = try sut.run([argument])

            XCTAssertEqual(result.status, 2, "\(argument): \(result.standardError)")
            XCTAssertTrue(result.standardError.contains("takes no argument"), "\(argument): \(result.standardError)")
        }
    }

    func test_theFindingsAreOnStandardError() throws {
        let result = try makeSUT(files: ["README.md": "~~~swift\n"]).run()

        XCTAssertEqual(result.standardOutput, "", "standard output carries only the summary of a clean run")
    }

    // MARK: - Helpers

    private struct SUT {
        let fixture: EndToEndFixture
        let repository: URL
        let devkit: URL

        func run(_ arguments: [String] = []) throws -> Captured {
            try fixture.capture(devkit.path, ["check-snippets"] + arguments, in: repository,
                environment: fixture.shimmedEnvironment())
        }
    }

    private func makeSUT(files: [String: String], untracked: [String: String] = [:]) throws -> SUT {
        let fixture = try EndToEndFixture()
        let directory = fixture.directory
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let repository = try fixture.makeRepository()
        let tracked = files.merging(["devkit.conf": "DEVKIT_CONF_VERSION=1\nMODULE=\"Lib\"\n"]) { first, _ in first }
        try write(tracked, into: repository)
        let added = try fixture.capture("/usr/bin/env", ["git", "add", "-A"], in: repository)
        XCTAssertEqual(added.status, 0, "the files are tracked: \(added.standardError)")
        try write(untracked, into: repository)
        return SUT(fixture: fixture, repository: repository, devkit: EndToEndFixture.devkitURL(for: Self.self))
    }

    private func write(_ files: [String: String], into repository: URL) throws {
        for (path, text) in files {
            let url = repository.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
