/// The word of the envelope that sums up the exit status of a command.
public enum EnvelopeStatus: String, Sendable, Equatable {
    /// The exit status is 0, or a finding of a check that a caller accepts.
    case ok
    /// A check ran and found a problem, or the script was ended by a signal.
    case failure
    /// A mistake of the call, or a command that could not run.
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
    /// A mistake in the arguments of a call.
    case usage
    /// A refused or unusable `devkit.conf`.
    case configuration
    /// The machine lacks what the command needs.
    case environment
    /// A fault of `devkit` or of the result of a script.
    case `internal`
    /// A signal ended the script.
    case signal
}

/// What the envelope says about a call that went wrong. A finding of a check is not one.
public struct EnvelopeError: Sendable, Equatable {
    /// What kind of fault it is.
    public let kind: ErrorKind
    /// A sentence that says what went wrong.
    public let message: String

    /// Creates the error.
    public init(kind: ErrorKind, message: String) {
        self.kind = kind
        self.message = message
    }
}

/// The name and the release of the tool that printed a document: `devkit`, or a feature CLI that shares the encoder.
public struct ToolIdentity: Sendable, Equatable {
    /// The name of the tool.
    public let name: String
    /// The release of the tool.
    public let version: String

    /// Creates the identity.
    public init(name: String, version: String) {
        self.name = name
        self.version = version
    }
}

/// The document that `--json` prints, schema 2.
public struct Envelope: Sendable, Equatable {
    /// The tool that printed the document.
    public let tool: ToolIdentity
    /// The name of the command, or nil when the call named none.
    public let command: String?
    /// The arguments of the command, as the script got them.
    public let arguments: [String]
    /// The word that sums up the exit status.
    public let status: EnvelopeStatus
    /// The exit status of the script, or of `devkit` when no script ran.
    public let exit: Int32
    /// The JSON object that the script wrote, as text, or nil.
    public let resultJSON: String?
    /// What the script printed on standard output, in UTF-8 and without colour codes.
    public let text: String
    /// Nil for a call that went well, else what went wrong.
    public let error: EnvelopeError?

    /// Creates the document.
    public init(
        tool: ToolIdentity, command: String?, arguments: [String], status: EnvelopeStatus, exit: Int32,
        resultJSON: String?, text: String, error: EnvelopeError?
    ) {
        self.tool = tool
        self.command = command
        self.arguments = arguments
        self.status = status
        self.exit = exit
        self.resultJSON = resultJSON
        self.text = text
        self.error = error
    }
}
