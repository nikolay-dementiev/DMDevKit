import Foundation

/// Writes an envelope as the one JSON document that `--json` prints.
public enum EnvelopeEncoder {
    /// The document on one line, without a final newline, keys in the order of the design.
    public static func encode(_ envelope: Envelope) -> String {
        ""
    }
}
