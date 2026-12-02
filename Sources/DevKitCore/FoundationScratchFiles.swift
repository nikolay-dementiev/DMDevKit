import Foundation
import os

/// Makes, reads and removes the temporary files of one run in a folder, the temporary folder of the system by default.
public struct FoundationScratchFiles: ScratchFiles {
    private let directory: URL
    private static let logger = Logger(subsystem: "DMDevKit", category: "scratch")

    /// - Parameter directory: the folder that takes the files.
    public init(directory: URL = FileManager.default.temporaryDirectory) {
        self.directory = directory
    }

    /// - Throws: `DevKitError.scratchFile` when the folder is not there or not writable.
    public func makeFile() throws -> URL {
        let url = directory.appendingPathComponent("devkit-\(UUID().uuidString)")
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw DevKitError.scratchFile(reason: "cannot make a file in \(directory.path)")
        }
        return url
    }

    /// - Throws: `DevKitError.scratchFile` when the file cannot be read.
    public func contents(of url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            throw DevKitError.scratchFile(reason: "cannot read \(url.path): \(error.localizedDescription)")
        }
    }

    /// Removes the file; one that is not there is not a fault, one that cannot be removed is logged.
    public func remove(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try FileManager.default.removeItem(at: url)
        } catch {
            Self.logger.error("cannot remove \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
