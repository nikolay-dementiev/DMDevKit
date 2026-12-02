import Foundation

/// Reads a script from the file system as UTF-8 text.
public struct FoundationScriptTextSource: ScriptTextSource {
    /// Creates the source.
    public init() {}

    /// - Throws: `DevKitError.unreadableScript` when the file cannot be read as UTF-8 text.
    public func text(of script: URL) throws -> String {
        do {
            return try String(contentsOf: script, encoding: .utf8)
        } catch {
            throw DevKitError.unreadableScript(path: script.path, reason: error.localizedDescription)
        }
    }
}
