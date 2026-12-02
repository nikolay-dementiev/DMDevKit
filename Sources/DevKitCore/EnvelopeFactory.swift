import Foundation

/// Makes the envelope of a run from what the run left behind.
public enum EnvelopeFactory {
    /// The envelope of a command that ran.
    /// - Parameters:
    ///   - exit: the exit status of the command, 128+n for a signal.
    ///   - output: what the command wrote to standard output.
    ///   - result: the bytes of the file that `DEVKIT_RESULT` named, or nil when there was none.
    public static func make(version: String, command: String?, arguments: [String], exit: Int32, output: Data, result: Data?) -> Envelope {
        Envelope(devkit: version, command: command, arguments: arguments, status: .failure, exit: exit, resultJSON: nil,
            text: "", error: nil)
    }

    /// The envelope of a call that never ran a script, or that `devkit` ended itself.
    public static func failure(version: String, command: String?, arguments: [String], exit: Int32, kind: ErrorKind, message: String) -> Envelope {
        Envelope(devkit: version, command: command, arguments: arguments, status: .failure, exit: exit, resultJSON: nil,
            text: "", error: nil)
    }
}
