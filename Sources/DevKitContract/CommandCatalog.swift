/// One command as the catalog of `devkit --help --json` lists it.
public struct CatalogEntry: Sendable, Equatable {
    /// The name of the command, as it is typed.
    public let name: String
    /// One line that says what the command does.
    public let summary: String
    /// What runs the script of the command, or `nil` for a command that is not a script (a Swift command of a feature CLI);
    /// the catalog leaves the key out then.
    public let interpreter: Interpreter?
    /// The header of the script, with the comment marks taken off.
    public let help: String

    /// Creates the entry of one command.
    public init(name: String, summary: String, interpreter: Interpreter?, help: String) {
        self.name = name
        self.summary = summary
        self.interpreter = interpreter
        self.help = help
    }
}

/// The catalog that `devkit --help --json` prints, schema 2.
public enum CommandCatalog {
    /// The exit statuses a caller can meet, in the order of the list.
    private static let exits: [(code: String, meaning: String)] = [
        ("0", "ok: the check ran and found nothing, or the action succeeded"),
        ("1", "failure: the check ran and found a problem"),
        ("2", "usage or could not run: bad arguments, a refused devkit.conf, input that is not what the command needs, " +
            "or devkit itself failed; the kind of the error says which"),
        ("128+n", "ended by signal n")
    ]

    /// The document on one line, without a final newline.
    public static func document(tool: ToolIdentity, entries: [CatalogEntry]) -> String {
        let exitFields = exits.map { "\(EnvelopeEncoder.string($0.code)):\(EnvelopeEncoder.string($0.meaning))" }
        let commands = entries.map { entry in
            var interpreterField = ""
            switch entry.interpreter {
            case .bash: interpreterField = "\"interpreter\":\"bash\","
            case .python: interpreterField = "\"interpreter\":\"python\","
            case nil: break
            }
            return "{\"name\":\(EnvelopeEncoder.string(entry.name)),\"summary\":\(EnvelopeEncoder.string(entry.summary))," +
                "\(interpreterField)\"help\":\(EnvelopeEncoder.string(entry.help))}"
        }
        let schema = EnvelopeEncoder.schema
        let toolField = EnvelopeEncoder.tool(tool)
        return "{\"schema\":\(schema),\"tool\":\(toolField),\"exits\":{\(exitFields.joined(separator: ","))}," +
            "\"commands\":[\(commands.joined(separator: ","))]}"
    }
}
