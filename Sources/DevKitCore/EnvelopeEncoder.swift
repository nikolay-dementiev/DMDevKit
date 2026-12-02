import Foundation

/// Writes an envelope as the one JSON document that `--json` prints.
public enum EnvelopeEncoder {
    /// The document on one line, without a final newline, keys in the order of the design.
    public static func encode(_ envelope: Envelope) -> String {
        let error = envelope.error.map {
            "{\"kind\":\(string($0.kind.rawValue)),\"message\":\(string($0.message))}"
        } ?? "null"
        let fields = [
            "\"schema\":1",
            "\"devkit\":\(string(envelope.devkit))",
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

    /// A JSON string literal. Foundation does the escaping, so no character is escaped by hand here; a slash stays as it is.
    static func string(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
            let array = String(data: data, encoding: .utf8)
        else {
            return "\"\""
        }
        return String(array.dropFirst().dropLast())
    }
}
