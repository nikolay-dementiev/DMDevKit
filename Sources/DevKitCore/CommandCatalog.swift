/// One command as the catalog of `devkit --help --json` lists it.
public struct CatalogEntry: Sendable, Equatable {
    public let name: String
    public let summary: String
    public let interpreter: Interpreter
    public let help: String

    public init(name: String, summary: String, interpreter: Interpreter, help: String) {
        self.name = name
        self.summary = summary
        self.interpreter = interpreter
        self.help = help
    }
}

/// The catalog that `devkit --help --json` prints, schema 1.
public enum CommandCatalog {
    /// The document on one line, without a final newline.
    public static func document(version: String, entries: [CatalogEntry]) -> String {
        ""
    }
}
