import Foundation

/// A writing's document as the editor and review marks read it, with the
/// original bytes for a conditional save.
public struct LampWritingDocumentText: Equatable, Sendable {
    public static let signature = Data([0xEF, 0xBB, 0xBF])

    public let text: String
    public let bytes: Data
    public let hasSignature: Bool

    /// Only strict UTF-8 without NUL can be edited.
    public init?(opening bytes: Data) {
        guard let read = Self.read(bytes), !read.text.utf8.contains(0) else { return nil }
        self.text = read.text
        self.bytes = bytes
        self.hasSignature = read.hasSignature
    }

    public static func encode(_ text: String, keepingSignature: Bool) throws -> Data {
        guard !text.utf8.contains(0) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding, userInfo: [
                NSLocalizedDescriptionKey: "This document contains a null character. Remove it before saving.",
            ])
        }
        // Protect a literal first U+FEFF from being consumed on reopening.
        let signed = keepingSignature || text.unicodeScalars.first == "\u{FEFF}"
        return signed ? signature + Data(text.utf8) : Data(text.utf8)
    }

    public func encode(_ text: String) throws -> Data {
        try Self.encode(text, keepingSignature: hasSignature)
    }

    public static func notText(named name: String) -> CocoaError {
        CocoaError(.fileReadInapplicableStringEncoding, userInfo: [
            NSLocalizedDescriptionKey: "\(name) is not a text file, so it can't be edited here.",
        ])
    }

    /// For display only. Never save the replacements over the original bytes.
    public static func shown(_ bytes: Data) -> String {
        String(decoding: split(bytes).body, as: UTF8.self)
            .replacingOccurrences(of: "\0", with: "\u{FFFD}")
    }

    /// Trash and review carry can compare held text even when it contains NUL.
    static func read(_ bytes: Data) -> (text: String, hasSignature: Bool)? {
        let (body, hasSignature) = split(bytes)
        guard let text = String(validating: body, as: UTF8.self) else { return nil }
        return (text, hasSignature)
    }

    private static func split(_ bytes: Data) -> (body: Data, hasSignature: Bool) {
        guard bytes.starts(with: signature) else { return (bytes, false) }
        return (bytes.dropFirst(signature.count), true)
    }
}
