/// The word of the envelope that sums up the exit status of a command.
public enum EnvelopeStatus: String, Sendable, Equatable {
    case ok
    case failure
    case usage

    /// The status of an exit. It depends on the command only where a command's exit does not mean what the others' do:
    /// `check-api` ends with 3 or 4 for a baseline that lost a line or is missing, which a caller accepts until the exit
    /// codes are normalized.
    public init(exit: Int32, command: String?) {
        if command == "check-api" && (exit == 3 || exit == 4) {
            self = .ok
            return
        }
        switch exit {
        case 0:
            self = .ok
        case 2, 64, 70:
            self = .usage
        default:
            self = .failure
        }
    }
}

/// Why a call went wrong, for an agent that reads the envelope.
public enum ErrorKind: String, Sendable, Equatable {
    case usage
    case configuration
    case environment
    case `internal`
    case signal
}

/// What the envelope says about a call that went wrong. A finding of a check is not one.
public struct EnvelopeError: Sendable, Equatable {
    public let kind: ErrorKind
    public let message: String

    public init(kind: ErrorKind, message: String) {
        self.kind = kind
        self.message = message
    }
}

/// The document that `--json` prints, schema 1.
public struct Envelope: Sendable, Equatable {
    public let devkit: String
    public let command: String?
    public let arguments: [String]
    public let status: EnvelopeStatus
    public let exit: Int32
    /// The JSON object that the script wrote, as text, or nil.
    public let resultJSON: String?
    public let text: String
    public let error: EnvelopeError?

    public init(
        devkit: String, command: String?, arguments: [String], status: EnvelopeStatus, exit: Int32,
        resultJSON: String?, text: String, error: EnvelopeError?
    ) {
        self.devkit = devkit
        self.command = command
        self.arguments = arguments
        self.status = status
        self.exit = exit
        self.resultJSON = resultJSON
        self.text = text
        self.error = error
    }
}
