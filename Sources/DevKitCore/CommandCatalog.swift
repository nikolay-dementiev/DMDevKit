/// One command as the catalog of `devkit --help --json` lists it.
public struct CatalogEntry: Sendable, Equatable {
    /// The name of the command, as it is typed.
    public let name: String
    /// One line that says what the command does.
    public let summary: String
    /// What runs the script of the command.
    public let interpreter: Interpreter
    /// The header of the script, with the comment marks taken off.
    public let help: String

    /// Creates the entry of one command.
    public init(name: String, summary: String, interpreter: Interpreter, help: String) {
        self.name = name
        self.summary = summary
        self.interpreter = interpreter
        self.help = help
    }
}

/// The catalog that `devkit --help --json` prints, schema 1.
public enum CommandCatalog {
    /// The exit statuses a caller can meet, in the order of the list.
    private static let exits: [(code: String, meaning: String)] = [
        ("0", "ok: the check ran and found nothing, or the action succeeded"),
        ("1", "failure: the check ran and found a problem"),
        ("2", "usage or could not run: bad arguments, a refused devkit.conf, or input that is not what the command needs"),
        ("3", "check-api --since only: the baseline lost a line; counted as ok in the envelope until statuses are normalized"),
        ("4", "check-api --since only: the baseline is missing; counted as ok in the envelope until the statuses are normalized"),
        ("64", "devkit itself: no command, an unknown command, or run outside a git repository"),
        ("70", "devkit itself: the resource folder is missing, or git or the interpreter cannot start"),
        ("128+n", "ended by signal n")
    ]

    /// The document on one line, without a final newline.
    public static func document(tool: ToolIdentity, entries: [CatalogEntry]) -> String {
        let exitFields = exits.map { "\(EnvelopeEncoder.string($0.code)):\(EnvelopeEncoder.string($0.meaning))" }
        let commands = entries.map { entry in
            let interpreter: String
            switch entry.interpreter {
            case .bash: interpreter = "bash"
            case .python: interpreter = "python"
            }
            return "{\"name\":\(EnvelopeEncoder.string(entry.name)),\"summary\":\(EnvelopeEncoder.string(entry.summary))," +
                "\"interpreter\":\(EnvelopeEncoder.string(interpreter)),\"help\":\(EnvelopeEncoder.string(entry.help))}"
        }
        return "{\"schema\":\(EnvelopeEncoder.schema),\"tool\":\(EnvelopeEncoder.tool(tool)),\"exits\":{\(exitFields.joined(separator: ","))}," +
            "\"commands\":[\(commands.joined(separator: ","))]}"
    }
}
