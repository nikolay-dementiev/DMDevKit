import Foundation
import os

/// Writes an envelope as the one JSON document that `--json` prints.
public enum EnvelopeEncoder {
    /// The document on one line, without a final newline, keys in the order of the design.
    public static func encode(_ envelope: Envelope) -> String {
        let error = envelope.error.map {
            "{\"kind\":\(string($0.kind.rawValue)),\"message\":\(string($0.message))}"
        } ?? "null"
        let fields = [
            "\"schema\":\(schema)",
            "\"tool\":\(tool(envelope.tool))",
            "\"command\":\(envelope.command.map(string) ?? "null")",
            "\"arguments\":[\(envelope.arguments.map(string).joined(separator: ","))]",
            "\"status\":\(string(envelope.status.rawValue))",
            "\"exit\":\(envelope.exit)",
            "\"result\":\(envelope.resultJSON ?? "null")",
            "\"text\":\(string(envelope.text))",
            "\"error\":\(error)"
        ]
        return "{\(fields.joined(separator: ","))}"
    }

    /// The number of the schema of the documents that this encoder writes.
    public static let schema = 2

    /// The object that names the tool, in the order name, version.
    public static func tool(_ identity: ToolIdentity) -> String {
        "{\"name\":\(string(identity.name)),\"version\":\(string(identity.version))}"
    }

    private static let logger = Logger(subsystem: "DMDevKit", category: "envelope")

    /// A JSON string literal. Foundation does the escaping, so no character is escaped by hand here; a slash stays as it is.
    static func string(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
            let array = String(data: data, encoding: .utf8)
        else {
            // Not reachable for a Swift String, which is always valid Unicode. If it ever is, the document stays one valid
            // JSON text, and the lost value is reported at fault level instead of being dropped without a trace.
            logger.fault("a string could not be written as JSON; an empty string stands in its place")
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }
}
