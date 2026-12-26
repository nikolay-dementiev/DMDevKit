/// A command the user can name: `devkit <name> [arguments]`.
public struct Command: Sendable, Equatable {
    /// The word after `devkit`.
    public let name: String
    /// The script, relative to the resource folder.
    public let scriptPath: String
    /// One line for the help text.
    public let summary: String

    /// - Parameters:
    ///   - name: the word after `devkit`.
    ///   - scriptPath: the script, relative to the resource folder.
    ///   - summary: one line for the help text.
    public init(name: String, scriptPath: String, summary: String) {
        self.name = name
        self.scriptPath = scriptPath
        self.summary = summary
    }

    /// Chosen by the extension of the script: `.py` runs through Python, anything else through Bash.
    public var interpreter: Interpreter {
        scriptPath.hasSuffix(".py") ? .python : .bash
    }
}

/// The commands `devkit` knows. A name that is not in the table is never turned into a path.
public struct CommandTable: Sendable, Equatable {
    /// In the order the help text lists them.
    public let commands: [Command]

    /// - Parameter commands: the commands of the table; names are expected to be unique, the first one wins.
    public init(commands: [Command]) {
        self.commands = commands
    }

    /// The command with this exact name, or nil.
    public func command(named name: String) -> Command? {
        commands.first { $0.name == name }
    }

    /// The commands of this release.
    public static let standard = CommandTable(commands: [
        Command(
            name: "prepare-simulator",
            scriptPath: "Scripts/prepare-simulator.sh",
            summary: "Boot a simulator for a device type and OS version and print its UDID; " +
                "--start <folder> ... and --wait <folder> split it in two steps"
        ),
        Command(
            name: "launch-example",
            scriptPath: "Scripts/launch-example.sh",
            summary: "Install and start the example app on a booted simulator with launch arguments, and save a settled " +
                "screenshot: --udid <udid>, --app, --screenshot, --settle, --timeout, --appearance, --terminate, " +
                "-- <app arguments>"
        ),
        Command(
            name: "ci-retry",
            scriptPath: "Scripts/ci-retry.py",
            summary: "Decide from the answers of the GitHub API whether a failed CI run lost macOS jobs for lack of a " +
                "machine and should start again: --event, --workflow-name, --payload-attempt, --max-reruns, --run, --jobs, " +
                "--annotations, --newer, --summary, --self-test"
        ),
        Command(
            name: "check-api",
            scriptPath: "Scripts/check-api.sh",
            summary: "Compare the public interface of the library with its committed baseline; --update, --since <ref>, " +
                "--self-test"
        ),
        Command(
            name: "export-coverage",
            scriptPath: "Scripts/export-coverage.py",
            summary: "Export the line coverage of a library target from an Xcode result bundle to LCOV: <xcresult> <target> " +
                "<output>"
        ),
        Command(
            name: "coverage-gate",
            scriptPath: "Scripts/coverage-gate.sh",
            summary: "Fail when the line coverage of the library target is under the floor of devkit.conf: <xcresult>"
        ),
        Command(
            name: "count-tests",
            scriptPath: "Scripts/count-tests.sh",
            summary: "Check that every test method of some test files ran and passed in a result bundle: [--label <text>] " +
                "<xcresult> <glob>..."
        ),
        Command(
            name: "check-release",
            scriptPath: "Scripts/check-release.sh",
            summary: "Check a release version against the changelog, the frozen podspec (if there is a pod) and the interface " +
                "since the previous release; --notes <version>, --latest | --releases [<changelog>], --self-test"
        ),
        Command(
            name: "check-tag",
            scriptPath: "Scripts/check-tag.sh",
            summary: "Check that a release tag sits on a commit main has been at and was not moved: " +
                "--on-main | --unmoved <tag> " +
                "--commit <rev>"
        ),
        Command(
            name: "check-wrappers",
            scriptPath: "Scripts/check-wrappers.sh",
            summary: "Prove that the wrapper scripts WRAPPERS lists in devkit.conf forward to devkit faithfully: [<folder>]"
        ),
        Command(
            name: "check-lint-tool",
            scriptPath: "Scripts/check-lint-tool.sh",
            summary: "Prove that the SwiftLint helper stays whole when two runs overlap, with a fake archive and no network"
        ),
        Command(
            name: "check-lint-contract",
            scriptPath: "Scripts/check-lint-contract.sh",
            summary: "Prove that the lint rules of the repository fire where the fixtures of Fixtures/Lint expect"
        ),
        Command(
            name: "lint",
            scriptPath: "Scripts/lint.sh",
            summary: "Lint the repository with the SwiftLint its .swiftlint.yml pins; --analyze <log> adds the analyzer rules"
        ),
        Command(
            name: "swiftlint-fetch",
            scriptPath: "Scripts/swiftlint-fetch.sh",
            summary: "Fetch a SwiftLint version into .build/tools, checked against the checksum table, and print its path"
        ),
        Command(
            name: "ci-changes",
            scriptPath: "Scripts/ci-changes.sh",
            summary: "Tell a CI workflow which job groups a change needs: <event> <base> <ref>; --classify, "
                + "--check-workflow, --check-retry-caller, --self-test"
        ),
        Command(
            name: "check-installation",
            scriptPath: "Scripts/check-installation.sh",
            summary: "Prove that a consumer gets no unapproved dependency or code and that the README manifest builds: "
                + "--self-test"
        ),
        Command(
            name: "check-snippets",
            scriptPath: "Scripts/check-snippets.sh",
            summary: "Build every Swift code block of the documents and doc comments, and fail on an error or a warning"
        ),
        Command(
            name: "check-cli-docs",
            scriptPath: "Scripts/check-cli-docs.sh",
            summary: "Check that the command line section of README.md lists every command: [--expect <name>...], "
                + "--self-test"
        ),
        Command(
            name: "check-warnings",
            scriptPath: "Scripts/check-warnings.sh",
            summary: "Fail when a build log holds a warning in the files of the repository, or shows nothing compiled: <log> "
                + "[--expect-compiled <pathspec>]..."
        )
    ])
}
