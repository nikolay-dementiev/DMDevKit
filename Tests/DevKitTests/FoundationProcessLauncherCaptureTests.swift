import XCTest
import Foundation
import DevKitCore

final class FoundationProcessLauncherCaptureTests: XCTestCase {
    private var directory = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("devkit-capture-\(UUID().uuidString)",
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { [directory] in try? FileManager.default.removeItem(at: directory) }
    }

    func test_planWithAnOutputFile_writesTheChildsStandardOutputThere_andStandardErrorStaysShared() throws {
        let sut = try makeSUT()
        let capture = try makeEmptyFile("capture")
        let script = try makeScript("echo result; echo progress >&2")

        let result = try sut.launcher.run(RunPlan(executable: "/bin/bash", arguments: [script], environment: [:],
            standardOutputFile: capture))

        XCTAssertEqual(result, LaunchResult(outcome: .exited(0), forwardedSignal: nil), "the child ended by itself")
        XCTAssertEqual(try String(contentsOf: capture, encoding: .utf8), "result\n", "standard output went to the file")
        XCTAssertEqual(try sut.standardOutput(), "", "nothing reached the shared output stream")
        XCTAssertEqual(try sut.standardError(), "progress\n", "standard error passes through to the shared stream")
    }

    func test_planWithoutAnOutputFile_stillSharesTheStream() throws {
        let sut = try makeSUT()
        let script = try makeScript("echo shared")

        _ = try sut.launcher.run(RunPlan(executable: "/bin/bash", arguments: [script], environment: [:]))

        XCTAssertEqual(try sut.standardOutput(), "shared\n", "without a file the child writes to the stream of devkit")
    }

    func test_exitCode_isReportedWhileTheOutputIsCaptured() throws {
        let sut = try makeSUT()
        let capture = try makeEmptyFile("capture")
        let script = try makeScript("echo out; exit 3")

        let result = try sut.launcher.run(RunPlan(executable: "/bin/bash", arguments: [script], environment: [:],
            standardOutputFile: capture))

        XCTAssertEqual(result, LaunchResult(outcome: .exited(3), forwardedSignal: nil), "the code is not changed by the capture")
        XCTAssertEqual(try String(contentsOf: capture, encoding: .utf8), "out\n", "the text is there too")
    }

    func test_aChildThatWritesALot_doesNotBlock() throws {
        let sut = try makeSUT()
        let capture = try makeEmptyFile("capture")
        let script = try makeScript("head -c 1000000 /dev/zero | tr '\\0' 'x'")

        _ = try sut.launcher.run(RunPlan(executable: "/bin/bash", arguments: [script], environment: [:],
            standardOutputFile: capture))

        let kept = try Data(contentsOf: capture).count
        XCTAssertEqual(kept, 1_000_000, "a megabyte is more than a pipe holds, and all of it is kept")
    }

    func test_aFileThatCannotBeOpened_isCannotStart() throws {
        let sut = try makeSUT()
        let missing = directory.appendingPathComponent("no-such-folder/capture")
        let script = try makeScript("echo never")

        XCTAssertThrowsError(try sut.launcher.run(RunPlan(executable: "/bin/bash", arguments: [script], environment: [:],
            standardOutputFile: missing)), "no child runs when its output cannot be kept") { error in
            XCTAssertTrue(error is DevKitError, "the failure is a DevKitError, so that devkit can report it")
        }
    }

    // MARK: - Helpers

    private struct SUT {
        let launcher: FoundationProcessLauncher
        let outputURL: URL
        let errorURL: URL
        func standardOutput() throws -> String { try String(contentsOf: outputURL, encoding: .utf8) }
        func standardError() throws -> String { try String(contentsOf: errorURL, encoding: .utf8) }
    }

    private func makeSUT() throws -> SUT {
        let inputURL = try makeEmptyFile("stdin")
        let outputURL = try makeEmptyFile("stdout")
        let errorURL = try makeEmptyFile("stderr")
        let launcher = FoundationProcessLauncher(
            standardInput: try FileHandle(forReadingFrom: inputURL),
            standardOutput: try FileHandle(forWritingTo: outputURL),
            standardError: try FileHandle(forWritingTo: errorURL)
        )
        return SUT(launcher: launcher, outputURL: outputURL, errorURL: errorURL)
    }

    private func makeEmptyFile(_ name: String) throws -> URL {
        let url = directory.appendingPathComponent("\(name)-\(UUID().uuidString)")
        XCTAssertTrue(FileManager.default.createFile(atPath: url.path, contents: nil), "the file \(name) exists")
        return url
    }

    private func makeScript(_ body: String) throws -> String {
        let url = directory.appendingPathComponent("\(UUID().uuidString)-script.sh")
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url.path
    }
}
