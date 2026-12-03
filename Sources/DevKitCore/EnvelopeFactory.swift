import Foundation

/// Makes the envelope of a run from what the run left behind.
public enum EnvelopeFactory {
    /// The envelope of a command that ran.
    /// - Parameters:
    ///   - exit: the exit status of the command, 128+n for a signal.
    ///   - output: what the command wrote to standard output.
    ///   - result: the bytes of the file that `DEVKIT_RESULT` named, or nil when there was none.
    ///   - outsideContract: the status that the command ended with when the contract does not have it. The envelope then has
    ///     `exit` as given (2), the kind `internal` and the status in its message, and no result.
    public static func make(
        tool: ToolIdentity, command: String?, arguments: [String], exit: Int32, output: Data, result: Data?,
        outsideContract: Int32? = nil
    ) -> Envelope {
        let text = plainText(output)
        if let outsideContract {
            return Envelope(tool: tool, command: command, arguments: arguments, status: EnvelopeStatus(exit: exit), exit: exit,
                resultJSON: nil, text: text,
                error: EnvelopeError(kind: .internal, message: "the script ended with status \(outsideContract)"))
        }
        switch readResult(result, exit: exit) {
        case .fault(let message):
            return Envelope(tool: tool, command: command, arguments: arguments,
                status: EnvelopeStatus(exit: ExitContract.failure), exit: 2, resultJSON: nil, text: text,
                error: EnvelopeError(kind: .internal, message: message))
        case .read(let resultJSON, let reported):
            return Envelope(tool: tool, command: command, arguments: arguments,
                status: EnvelopeStatus(exit: exit), exit: exit, resultJSON: resultJSON, text: text,
                error: reported ?? defaultError(exit: exit))
        }
    }

    /// The envelope of a call that never ran a script, or that `devkit` ended itself.
    public static func failure(
        tool: ToolIdentity, command: String?, arguments: [String], exit: Int32, kind: ErrorKind, message: String
    ) -> Envelope {
        Envelope(tool: tool, command: command, arguments: arguments, status: EnvelopeStatus(exit: exit),
            exit: exit, resultJSON: nil, text: "", error: EnvelopeError(kind: kind, message: message))
    }

    // MARK: - Result file

    private enum ReadResult {
        case read(resultJSON: String?, error: EnvelopeError?)
        case fault(String)
    }

    /// The kinds that a script may give: `signal` is devkit's to say.
    private static let scriptKinds: Set<String> = ["usage", "configuration", "environment", "internal"]

    private static func readResult(_ data: Data?, exit: Int32) -> ReadResult {
        guard let data, let text = String(data: data, encoding: .utf8) else {
            return data == nil ? .read(resultJSON: nil, error: nil) : .fault("the result file is not UTF-8 text")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .read(resultJSON: nil, error: nil) }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: [])
        } catch {
            return .fault("the result file is not one JSON document: \(error.localizedDescription)")
        }
        guard var object = parsed as? [String: Any] else {
            return .fault("the result file does not hold a JSON object")
        }
        guard let reported = object["devkit_error"] else {
            return .read(resultJSON: trimmed, error: nil)
        }
        guard exit == 2 else {
            return .fault("the command wrote devkit_error but ended with \(exit), not 2")
        }
        guard let shape = reported as? [String: Any], let kind = shape["kind"] as? String, scriptKinds.contains(kind),
            let kindValue = ErrorKind(rawValue: kind), let message = shape["message"] as? String, !message.isEmpty
        else {
            return .fault("devkit_error needs a kind of usage, configuration, environment or internal, and a message")
        }
        object.removeValue(forKey: "devkit_error")
        guard !object.isEmpty else {
            return .read(resultJSON: nil, error: EnvelopeError(kind: kindValue, message: message))
        }
        guard let rest = compact(object) else {
            return .fault("the result beside devkit_error could not be written as one JSON document")
        }
        return .read(resultJSON: rest, error: EnvelopeError(kind: kindValue, message: message))
    }

    private static func compact(_ object: [String: Any]) -> String? {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// What an exit says when the script did not say more. A finding (1) is no error.
    private static func defaultError(exit: Int32) -> EnvelopeError? {
        switch exit {
        case ExitContract.failure:
            EnvelopeError(kind: .usage, message: "the command ended with \(exit); see standard error")
        case 129...:
            EnvelopeError(kind: .signal, message: "ended by signal \(exit - 128)")
        default:
            nil
        }
    }

    // MARK: - Text

    /// The captured text as JSON can carry it: bytes that are not UTF-8 become U+FFFD, colour sequences go.
    private static func plainText(_ output: Data) -> String {
        // The decoding is lossy on purpose: the contract says a byte that is not UTF-8 becomes U+FFFD, never a refusal.
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: output, as: UTF8.self)
        // A literal: the pattern is checked when the package compiles, so there is no error path at run time. It sits here
        // because a Regex is not Sendable and cannot be a static property.
        return text.replacing(#/\x1B\[[0-9;?]*[ -\/]*[@-~]/#, with: "")
    }
}
