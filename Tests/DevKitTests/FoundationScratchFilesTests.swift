import XCTest
import Foundation
import DevKitCore

final class FoundationScratchFilesTests: XCTestCase {
    func test_makeFile_createsAnEmptyFileOnlyTheOwnerCanUse() throws {
        let sut = try makeSUT()

        let url = try sut.files.makeFile()

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.size] as? Int, 0, "the file exists and is empty")
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600, "nobody but the owner reads or writes it")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL.path, sut.directory.standardizedFileURL.path,
            "it is made in the folder that was given")
    }

    func test_makeFile_givesADifferentFileEachTime() throws {
        let sut = try makeSUT()

        let first = try sut.files.makeFile()
        let second = try sut.files.makeFile()

        XCTAssertNotEqual(first, second, "two runs never share a file")
    }

    func test_contents_returnsTheBytesOfTheFile() throws {
        let sut = try makeSUT()
        let url = try sut.files.makeFile()
        try Data([0x61, 0xFF, 0x0A]).write(to: url)

        XCTAssertEqual(try sut.files.contents(of: url), Data([0x61, 0xFF, 0x0A]), "bytes that are not UTF-8 are kept as they are")
    }

    func test_contents_ofAFileThatIsNotThere_throws() throws {
        let sut = try makeSUT()

        XCTAssertThrowsError(try sut.files.contents(of: sut.directory.appendingPathComponent("missing")),
            "a result that cannot be read is not an empty one")
    }

    func test_remove_deletesTheFile_andTwiceIsHarmless() throws {
        let sut = try makeSUT()
        let url = try sut.files.makeFile()

        sut.files.remove(url)
        sut.files.remove(url)

        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "the file is gone")
    }

    func test_makeFile_inAFolderThatIsNotThere_throws() throws {
        let sut = try makeSUT()
        let files = FoundationScratchFiles(directory: sut.directory.appendingPathComponent("no-such-folder"))

        XCTAssertThrowsError(try files.makeFile(), "no file, no silent fallback to another place")
    }

    // MARK: - Helpers

    private func makeSUT() throws -> (files: FoundationScratchFiles, directory: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("devkit-scratch-\(UUID().uuidString)",
            isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return (FoundationScratchFiles(directory: directory), directory)
    }
}
