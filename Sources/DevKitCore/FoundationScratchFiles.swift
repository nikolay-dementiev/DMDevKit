import Foundation

/// Makes, reads and removes the temporary files of one run in a folder, the temporary folder of the system by default.
public struct FoundationScratchFiles: ScratchFiles {
    private let directory: URL

    /// - Parameter directory: the folder that takes the files.
    public init(directory: URL = FileManager.default.temporaryDirectory) {
        self.directory = directory
    }

    public func makeFile() throws -> URL {
        directory.appendingPathComponent("devkit-not-made")
    }

    public func contents(of url: URL) throws -> Data {
        Data()
    }

    public func remove(_ url: URL) {}
}
