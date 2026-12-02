/// A failure of `devkit` itself, as opposed to a failure of the script it runs.
public enum DevKitError: Error, Equatable {
    /// The working directory is not inside a git repository, or git could not say where it is. `gitMessage` is the first line
    /// git wrote on its standard error, such as the "dubious ownership" refusal, and nil when it wrote none.
    case notInRepository(directory: String, gitMessage: String?)
    /// The resource folder that holds the scripts is not there.
    case missingResourceFolder(path: String)
    /// The child could not be started.
    case cannotStart(executable: String, reason: String)
    /// A temporary file that the run needs could not be made or read.
    case scratchFile(reason: String)
    /// A script that `--help` has to read could not be read.
    case unreadableScript(path: String, reason: String)

    /// The status `devkit` exits with for this failure.
    var exitStatus: Int32 {
        switch self {
        case .notInRepository:
            DevKitStatus.usage
        case .missingResourceFolder, .cannotStart, .scratchFile, .unreadableScript:
            DevKitStatus.software
        }
    }

    /// What the envelope calls this failure.
    var kind: ErrorKind {
        switch self {
        case .notInRepository:
            .usage
        case .missingResourceFolder, .cannotStart, .scratchFile, .unreadableScript:
            .environment
        }
    }

    // One line for the user, without the `devkit:` prefix.
    var message: String {
        switch self {
        case .notInRepository(let directory, let gitMessage):
            if let gitMessage {
                "\(directory) is not inside a git repository (git said: \(gitMessage))"
            } else {
                "\(directory) is not inside a git repository"
            }
        case .missingResourceFolder(let path):
            "the resource folder \(path) is missing"
        case .cannotStart(let executable, let reason):
            "cannot start \(executable): \(reason)"
        case .scratchFile(let reason):
            "temporary file: \(reason)"
        case .unreadableScript(let path, let reason):
            "cannot read \(path): \(reason)"
        }
    }
}
