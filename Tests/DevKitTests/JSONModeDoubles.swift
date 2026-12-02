import Foundation
import DevKitCore

/// In-memory scratch files: a file is a URL with bytes behind it, and nothing touches the disk.
final class StubScratchFiles: ScratchFiles {
    private(set) var made: [URL] = []
    private(set) var removed: [URL] = []
    private var storage: [URL: Data] = [:]
    var makeError: (any Error)?
    var readError: (any Error)?

    func makeFile() throws -> URL {
        if let makeError { throw makeError }
        let url = URL(fileURLWithPath: "/scratch/file-\(made.count)")
        made.append(url)
        storage[url] = Data()
        return url
    }

    func contents(of url: URL) throws -> Data {
        if let readError { throw readError }
        guard let data = storage[url] else { throw DevKitError.scratchFile(reason: "no such file \(url.path)") }
        return data
    }

    func remove(_ url: URL) {
        removed.append(url)
        storage[url] = nil
    }

    func write(_ text: String, to url: URL) {
        storage[url] = Data(text.utf8)
    }

    func write(_ data: Data, to url: URL) {
        storage[url] = data
    }
}

final class StubScriptTextSource: ScriptTextSource {
    private(set) var asked: [URL] = []
    var texts: [String: String] = [:]
    var error: (any Error)?

    func text(of script: URL) throws -> String {
        asked.append(script)
        if let error { throw error }
        return texts[script.lastPathComponent] ?? "#!/bin/bash\n#\n# Default help of \(script.lastPathComponent).\n\nset -e\n"
    }
}

/// A launcher that lets a test play the script: it writes the capture file and the result file, then ends with a given code.
final class ScriptPlayingLauncher: ProcessLauncher {
    private(set) var plans: [RunPlan] = []
    var outcome: ChildOutcome = .exited(0)
    var forwardedSignal: Int32?
    var error: (any Error)?
    var play: ((RunPlan) -> Void)?

    func run(_ plan: RunPlan) throws -> LaunchResult {
        plans.append(plan)
        if let error { throw error }
        play?(plan)
        return LaunchResult(outcome: outcome, forwardedSignal: forwardedSignal)
    }
}
