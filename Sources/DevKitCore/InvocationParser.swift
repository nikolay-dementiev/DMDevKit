/// The options that `devkit` reads for itself, before the command and at the start of the command's arguments.
public struct DevKitOptions: Equatable, Sendable {
    /// `--json`: print one JSON document instead of the text of the command.
    public var json: Bool
    /// `--help`: print the help of the command, or the catalog, instead of running.
    public var help: Bool
    /// `--markdown`: with `--help` and no command, print the per-command part of the command reference.
    public var markdown: Bool

    /// Creates the options.
    public init(json: Bool, help: Bool, markdown: Bool = false) {
        self.json = json
        self.help = help
        self.markdown = markdown
    }
}

/// The command line split into what `devkit` reads and what the script gets.
public struct Invocation: Equatable, Sendable {
    /// The options that `devkit` read.
    public var options: DevKitOptions
    /// The first word that is not an option, if there is one.
    public var command: String?
    /// What the script gets, unchanged and without the options and the end marker that `devkit` consumed.
    public var arguments: [String]

    /// Creates the invocation.
    public init(options: DevKitOptions, command: String?, arguments: [String]) {
        self.options = options
        self.command = command
        self.arguments = arguments
    }
}

/// Splits a command line by the rule of the command line design: options before the command and again at the start of its
/// arguments, up to the first word that is neither; `--` ends them and is consumed; a later `--json` is the script's.
public enum InvocationParser {
    /// Splits the arguments that follow `devkit` on the command line.
    public static func parse(_ arguments: [String]) -> Invocation {
        var options = DevKitOptions(json: false, help: false)
        var rest = arguments[...]
        var ended = readOptions(&rest, into: &options)
        guard let command = rest.popFirst() else {
            return Invocation(options: options, command: nil, arguments: [])
        }
        if !ended {
            ended = readOptions(&rest, into: &options)
        }
        return Invocation(options: options, command: command, arguments: Array(rest))
    }

    /// Reads options from the front of `rest`. Returns true when it met the end marker and consumed it.
    private static func readOptions(_ rest: inout ArraySlice<String>, into options: inout DevKitOptions) -> Bool {
        while let word = rest.first {
            switch word {
            case "--json": options.json = true
            case "--help": options.help = true
            case "--markdown": options.markdown = true
            case "--":
                rest.removeFirst()
                return true
            default: return false
            }
            rest.removeFirst()
        }
        return false
    }
}
