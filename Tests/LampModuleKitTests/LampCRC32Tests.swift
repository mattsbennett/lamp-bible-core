import Foundation
import Testing
@testable import LampModuleKit

struct LampCRC32Tests {
    @Test func knownVectorsInOnePassAndInPieces() {
        let vectors: [(Data, UInt32)] = [
            (Data("123456789".utf8), 0xCBF4_3926),
            (Data(), 0),
            (Data("The quick brown fox jumps over the lazy dog".utf8), 0x414F_A339),
            (Data(repeating: 0, count: 32), 0x190A_55AD),
            (Data(repeating: 0xFF, count: 32), 0xFF6C_AB0B)
        ]
        for (bytes, expected) in vectors {
            var whole = LampCRC32()
            bytes.withUnsafeBytes { whole.update($0) }
            #expect(whole.value == expected)

            var pieces = LampCRC32()
            for start in stride(from: 0, to: bytes.count, by: 7) {
                bytes[start...].prefix(7).withUnsafeBytes { pieces.update($0) }
            }
            #expect(pieces.value == whole.value)
        }
    }
}
