import Foundation

/// Turns the arguments after `devkit` into the start of a script and an exit status.
public struct CommandLineRunner {
    private let table: CommandTable
    private let version: String
    private var tool: ToolIdentity { ToolIdentity(name: "devkit", version: version) }
    private let resourceFolder: URL
    private let workingDirectory: URL
    private let launcher: any ProcessLauncher
    private let repositoryLocator: any RepositoryLocator
    private let directoryInspector: any DirectoryInspector
    private let output: any TextOutput
    private let scriptText: any ScriptTextSource
    private let scratchFiles: any ScratchFiles

    /// - Parameters:
    ///   - table: the commands this run knows.
    ///   - version: the line `--version` prints.
    ///   - resourceFolder: the folder that holds the scripts of the table.
    ///   - workingDirectory: where the repository is looked for.
    ///   - launcher: starts the script.
    ///   - repositoryLocator: finds the git top level of `workingDirectory`.
    ///   - directoryInspector: checks that `resourceFolder` is there.
    ///   - output: the text of `devkit` itself.
    ///   - scriptText: reads the script of a command for `--help`.
    ///   - scratchFiles: makes the files that keep a child's output and its result in `--json` mode.
    public init(
        table: CommandTable,
        version: String,
        resourceFolder: URL,
        workingDirectory: URL,
        launcher: any ProcessLauncher,
        repositoryLocator: any RepositoryLocator,
        directoryInspector: any DirectoryInspector,
        output: any TextOutput,
        scriptText: any ScriptTextSource,
        scratchFiles: any ScratchFiles
    ) {
        self.scriptText = scriptText
        self.scratchFiles = scratchFiles
        self.table = table
        self.version = version
        self.resourceFolder = resourceFolder
        self.workingDirectory = workingDirectory
        self.launcher = launcher
        self.repositoryLocator = repositoryLocator
        self.directoryInspector = directoryInspector
        self.output = output
    }

    /// Runs one invocation and returns the exit status of `devkit`.
    public func run(arguments: [String]) -> Int32 {
        let invocation = InvocationParser.parse(arguments)
        if arguments.first == "--version", !invocation.options.markdown {
            return printVersion(asEnvelope: invocation.options.json)
        }
        if invocation.options.markdown {
            guard invocation.options.help, invocation.command == nil, !invocation.options.json else {
                return refuseMarkdown(invocation)
            }
            return printMarkdown()
        }
        guard let name = invocation.command else {
            return runWithoutCommand(invocation.options)
        }
        guard let command = table.command(named: name) else {
            if invocation.options.json {
                return printFailure(tool: tool, command: name, arguments: invocation.arguments, exit: ExitContract.failure,
                    kind: .usage, message: "unknown command '\(name)'")
            }
            output.writeError("devkit: unknown command '\(name)'\n\(usage())")
            return ExitContract.failure
        }
        if invocation.options.help {
            return printHelp(for: command, invocation)
        }
        return launch(command, invocation)
    }

    /// `devkit --help`, `devkit --help --json` and the mistake of no command at all.
    private func runWithoutCommand(_ options: DevKitOptions) -> Int32 {
        if options.help {
            if options.json {
                return printCatalog()
            }
            output.writeOut(usage())
            return 0
        }
        if options.json {
            return printFailure(tool: tool, command: nil, arguments: [], exit: ExitContract.failure, kind: .usage,
                message: "no command was given")
        }
        output.writeError(usage())
        return ExitContract.failure
    }

    private func launch(_ command: Command, _ invocation: Invocation) -> Int32 {
        var scratch: [URL] = []
        defer { scratch.forEach(scratchFiles.remove) }
        do {
            try requireResourceFolder()
            let root = try repositoryLocator.topLevel(of: workingDirectory)
            guard invocation.options.json else {
                let plan = makePlan(for: command, arguments: invocation.arguments, root: root, capture: nil, resultFile: nil)
                return humanStatus(of: ExitMapping.resolution(for: try launcher.run(plan)))
            }
            let capture = try scratchFiles.makeFile()
            scratch.append(capture)
            let resultFile = try scratchFiles.makeFile()
            scratch.append(resultFile)
            let plan = makePlan(
                for: command, arguments: invocation.arguments, root: root, capture: capture, resultFile: resultFile)
            let resolution = ExitMapping.resolution(for: try launcher.run(plan))
            var exit = ExitContract.failure
            var outside: Int32?
            switch resolution {
            case .status(let status):
                exit = status
            case .outsideContract(let status):
                outside = status
            }
            let envelope = EnvelopeFactory.make(
                tool: tool, command: command.name, arguments: invocation.arguments, exit: exit,
                output: try scratchFiles.contents(of: capture), result: try scratchFiles.contents(of: resultFile),
                outsideContract: outside)
            output.writeOut(EnvelopeEncoder.encode(envelope) + "\n")
            return envelope.exit
        } catch {
            return report(error, command: command.name, arguments: invocation.arguments, json: invocation.options.json)
        }
    }

    /// The status of a script's end when no envelope is printed: a status outside the contract is named on standard error.
    private func humanStatus(of resolution: ExitContract.Reported) -> Int32 {
        switch resolution {
        case .status(let status):
            return status
        case .outsideContract(let status):
            output.writeError("devkit: the script ended with status \(status), which the contract of 0, 1 and 2 does not have\n")
            return ExitContract.failure
        }
    }

    private func printHelp(for command: Command, _ invocation: Invocation) -> Int32 {
        do {
            try requireResourceFolder()
            let script = resourceFolder.appendingPathComponent(command.scriptPath)
            let help = HelpExtractor.text(fromScript: try scriptText.text(of: script))
            if invocation.options.json {
                let envelope = EnvelopeFactory.make(
                    tool: tool, command: command.name, arguments: invocation.arguments, exit: 0,
                    output: Data(help.utf8), result: nil)
                output.writeOut(EnvelopeEncoder.encode(envelope) + "\n")
            } else {
                output.writeOut(help)
            }
            return 0
        } catch {
            return report(error, command: command.name, arguments: invocation.arguments, json: invocation.options.json)
        }
    }

    private func printCatalog() -> Int32 {
        do {
            try requireResourceFolder()
            output.writeOut(CommandCatalog.document(tool: tool, entries: try catalogEntries()) + "\n")
            return 0
        } catch {
            return report(error, command: nil, arguments: [], json: true)
        }
    }

    private func printMarkdown() -> Int32 {
        do {
            try requireResourceFolder()
            output.writeOut(HelpMarkdown.commandsPart(entries: try catalogEntries()))
            return 0
        } catch {
            return report(error, command: nil, arguments: [], json: false)
        }
    }

    /// `--markdown` is the reference of all commands: it goes with `--help`, with no command and without `--json`.
    private func refuseMarkdown(_ invocation: Invocation) -> Int32 {
        let message = "--markdown goes with --help and no command, and not with --json"
        guard invocation.options.json else {
            output.writeError("devkit: \(message)\n")
            return ExitContract.failure
        }
        return printFailure(tool: tool, command: invocation.command, arguments: invocation.arguments,
            exit: ExitContract.failure, kind: .usage, message: message)
    }

    private func catalogEntries() throws -> [CatalogEntry] {
        try table.commands.map { command in
            let script = resourceFolder.appendingPathComponent(command.scriptPath)
            return CatalogEntry(name: command.name, summary: command.summary, interpreter: command.interpreter,
                help: HelpExtractor.text(fromScript: try scriptText.text(of: script)))
        }
    }

    private func requireResourceFolder() throws {
        guard directoryInspector.isDirectory(at: resourceFolder) else {
            throw DevKitError.missingResourceFolder(path: resourceFolder.path)
        }
    }

    /// Says what went wrong with the call itself: in the envelope in JSON mode, on standard error otherwise.
    private func report(_ error: any Error, command: String?, arguments: [String], json: Bool) -> Int32 {
        let known = error as? DevKitError
        let message = known?.message ?? error.localizedDescription
        let status = known?.exitStatus ?? ExitContract.failure
        guard json else {
            output.writeError("devkit: \(message)\n")
            return status
        }
        return printFailure(
            tool: tool, command: command, arguments: arguments, exit: status, kind: known?.kind ?? .internal,
            message: message)
    }

    private func printVersion(asEnvelope: Bool) -> Int32 {
        guard asEnvelope else {
            output.writeOut("\(version)\n")
            return ExitContract.success
        }
        struct VersionResult: Encodable { let version: String }
        let resultJSON: String
        do {
            let data = try JSONEncoder().encode(VersionResult(version: version))
            guard let text = String(bytes: data, encoding: .utf8) else {
                return printFailure(tool: tool, command: nil, arguments: [], exit: ExitContract.failure, kind: .internal,
                    message: "the version was encoded as bytes that are not UTF-8")
            }
            resultJSON = text
        } catch {
            return printFailure(tool: tool, command: nil, arguments: [], exit: ExitContract.failure, kind: .internal,
                message: "the version could not be encoded: \(error.localizedDescription)")
        }
        let envelope = Envelope(tool: tool, command: nil, arguments: [], status: .ok, exit: ExitContract.success,
            resultJSON: resultJSON, text: "\(version)\n", error: nil)
        output.writeOut(EnvelopeEncoder.encode(envelope) + "\n")
        return ExitContract.success
    }

    private func printFailure(
        tool: ToolIdentity, command: String?, arguments: [String], exit: Int32, kind: ErrorKind, message: String
    ) -> Int32 {
        let envelope = EnvelopeFactory.failure(
            tool: tool, command: command, arguments: arguments, exit: exit, kind: kind, message: message)
        output.writeOut(EnvelopeEncoder.encode(envelope) + "\n")
        return exit
    }

    private func makePlan(for command: Command, arguments: [String], root: URL, capture: URL?, resultFile: URL?) -> RunPlan {
        let script = resourceFolder.appendingPathComponent(command.scriptPath).path
        var environment = [
            DevKitEnvironment.repositoryRoot: root.path,
            DevKitEnvironment.resources: resourceFolder.path,
            DevKitEnvironment.configuration: root.appendingPathComponent("devkit.conf").path,
            DevKitEnvironment.work: root.appendingPathComponent(".build/devkit", isDirectory: true).path
        ]
        if let resultFile {
            environment[DevKitEnvironment.result] = resultFile.path
            environment["NO_COLOR"] = "1"
        }
        switch command.interpreter {
        case .bash:
            return RunPlan(executable: "/bin/bash", arguments: [script] + arguments, environment: environment,
                standardOutputFile: capture)
        case .python:
            return RunPlan(executable: "/usr/bin/env", arguments: ["python3", "-B", script] + arguments, environment: environment,
                standardOutputFile: capture)
        }
    }

    private func usage() -> String {
        let width = table.commands.map(\.name.count).max() ?? 0
        let lines = table.commands.map { "  \($0.name.padding(toLength: width, withPad: " ", startingAt: 0))  \($0.summary)\n" }
        return "Usage: devkit <command> [arguments]\n       devkit --help | --version\n\nCommands:\n" + lines.joined()
    }
}
