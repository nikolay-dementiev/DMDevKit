/// The exit status of `devkit` for the end of its child.
enum ExitMapping {
    /// A signal that `devkit` forwarded decides the status, then the child's exit code under the exit contract, then 128+n for
    /// a child that a signal ended.
    static func resolution(for result: LaunchResult) -> ExitContract.Reported {
        if let forwarded = result.forwardedSignal {
            return .status(128 + forwarded)
        }
        switch result.outcome {
        case .exited(let code):
            return ExitContract.resolve(exited: code)
        case .signaled(let signal):
            return .status(128 + signal)
        }
    }
}
