/// How a script of the resource folder is started.
public enum Interpreter: Sendable, Equatable {
    /// `/bin/bash <path> <arguments>`. The file mode does not matter.
    case bash
    /// `python3 -B <path> <arguments>`.
    case python
}
