import Foundation
import Testing
@testable import LampCore

struct LampWritingDocumentTextTests {
    private typealias DocumentText = LampWritingDocumentText

    @Test(arguments: [
        ("", "", false),
        ("Cafe\u{301}\r\n📖", "Cafe\u{301}\r\n📖", false),
        ("\u{FEFF}", "", true),
        ("\u{FEFF}Notes", "Notes", true),
        ("\u{FEFF}\u{FEFF}Notes", "\u{FEFF}Notes", true),
    ])
    func anOpenedFileEncodesToItsOwnBytes(file: String, text: String, signed: Bool) throws {
        let bytes = Data(file.utf8)
        let opened = try #require(DocumentText(opening: bytes))
        #expect(opened.bytes == bytes)
        #expect(opened.hasSignature == signed)
        #expect(opened.text.utf8.elementsEqual(text.utf8))
        #expect(try opened.encode(opened.text) == bytes)
    }

    @Test(arguments: [
        "", "Cafe\u{301}\r\n📖", "a\u{FEFF}b", "\u{FEFF}", "\u{FEFF}Notes", "\u{FEFF}\u{FEFF}Notes",
    ], [false, true])
    func encodedTextReopensWithEveryScalar(text: String, keepingSignature: Bool) throws {
        let bytes = try DocumentText.encode(text, keepingSignature: keepingSignature)
        let signed = keepingSignature || text.hasPrefix("\u{FEFF}")
        let prefix = signed ? Data([0xEF, 0xBB, 0xBF]) : Data()
        #expect(bytes == prefix + Data(text.utf8))
        let opened = try #require(DocumentText(opening: bytes))
        #expect(opened.text.utf8.elementsEqual(text.utf8))
    }

    @Test(arguments: [
        Data([0xFF]), Data([0xE2, 0x82]), Data([0xC0, 0x80]), Data([0xED, 0xA0, 0x80]), Data([0xFF, 0xFE]),
    ])
    func malformedUTF8IsRefused(bytes: Data) {
        #expect(DocumentText(opening: bytes) == nil)
        #expect(DocumentText.read(bytes) == nil)
    }

    @Test(arguments: ["\0", "\0abc", "a\0b", "abc\0", "\u{FEFF}a\0b"])
    func nullIsOnlyReadableForComparison(text: String) throws {
        let bytes = Data(text.utf8)
        #expect(DocumentText(opening: bytes) == nil)
        let read = try #require(DocumentText.read(bytes))
        #expect(read.text == (read.hasSignature ? String(text.dropFirst()) : text))
        for keep in [false, true] {
            #expect {
                try DocumentText.encode(text, keepingSignature: keep)
            } throws: { ($0 as? CocoaError)?.code == .fileWriteInapplicableStringEncoding }
        }
    }

    @Test func displayReplacesInvalidBytesAndNullAfterOneSignature() {
        let bytes = Data("\u{FEFF}\u{FEFF}a".utf8) + Data([0xFF, 0, 0x62])
        #expect(DocumentText.shown(bytes) == "\u{FEFF}a\u{FFFD}\u{FFFD}b")
    }
}
