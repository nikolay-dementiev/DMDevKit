/// The exit statuses of `devkit` and of the feature CLIs that share its contract: 0, 1 or 2, and 128 + n for a signal.
public enum ExitContract {
    /// The command did what it was asked to do, or the check found nothing.
    public static let success: Int32 = 0
    /// A check ran and found a problem.
    public static let finding: Int32 = 1
    /// The call or the machine is wrong: usage, configuration, environment or an internal fault. The kind of the envelope
    /// tells them apart.
    public static let failure: Int32 = 2

    /// What an exit status of a child is reported as.
    public enum Reported: Sendable, Equatable {
        /// The status is part of the contract and stays as it is.
        case status(Int32)
        /// The child ended with this status, which the contract does not have. It is reported as `failure`.
        case outsideContract(Int32)
    }

    /// The report for a child that ended with `code`: 0, 1 and 2 stay; 129 to 159 stay, because a shell ends with 128 + n
    /// when its own child was killed by a signal n of the system (1 to 31); every other code is outside the contract.
    public static func resolve(exited code: Int32) -> Reported {
        switch code {
        case success, finding, failure, 129...159:
            .status(code)
        default:
            .outsideContract(code)
        }
    }
}
