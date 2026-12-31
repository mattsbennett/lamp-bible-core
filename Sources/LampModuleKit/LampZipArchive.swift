import Foundation

/// Reads the files in a zip archive — enough for the archives Bibles are
/// downloaded in and writings are shared as: stored or deflated entries, no
/// encryption, no ZIP64.
struct LampZipArchive {
    struct Entry: Equatable {
        let path: String
        fileprivate let method: UInt16
        fileprivate let crc: UInt32
        fileprivate let compressedSize: Int
        fileprivate let uncompressedSize: Int
        fileprivate let localHeaderOffset: Int

        var isDirectory: Bool { path.hasSuffix("/") }
        /// The most the entry says it holds, packed or not.
        var declaredSize: Int { max(compressedSize, uncompressedSize) }
    }

    struct CentralRecord {
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressedSize: UInt32
        let uncompressedSize: UInt32
        let localHeaderOffset: UInt32
        let nameBytes: ArraySlice<UInt8>
        let nameLength: Int
        let extraLength: Int
        let commentLength: Int
        let disk: UInt16

        var length: Int { 46 + nameLength + extraLength + commentLength }
        var hasZIP64SizeOrOffset: Bool {
            compressedSize == .max || uncompressedSize == .max || localHeaderOffset == .max
        }

        init(_ bytes: [UInt8], at offset: Int) throws {
            guard offset >= 0, offset <= bytes.count - 46, uint32(bytes, offset) == 0x0201_4B50 else {
                throw ReadError.damaged
            }
            flags = uint16(bytes, offset + 8)
            method = uint16(bytes, offset + 10)
            crc = uint32(bytes, offset + 16)
            compressedSize = uint32(bytes, offset + 20)
            uncompressedSize = uint32(bytes, offset + 24)
            nameLength = Int(uint16(bytes, offset + 28))
            extraLength = Int(uint16(bytes, offset + 30))
            commentLength = Int(uint16(bytes, offset + 32))
            disk = uint16(bytes, offset + 34)
            localHeaderOffset = uint32(bytes, offset + 42)
            let start = offset + 46
            guard start + nameLength <= bytes.count else { throw ReadError.damaged }
            nameBytes = bytes[start..<(start + nameLength)]
        }
    }

    enum ReadError: Error, Equatable {
        case notAZipArchive
        case damaged
        /// ZIP64, encryption, or a compression method other than deflate.
        case unsupported
        case entryTooLarge(String)
    }

    /// An entry that unpacks to more than this is refused rather than unpacked:
    /// a whole Bible with every annotation is a few tens of megabytes.
    static let maximumEntrySize = 256 * 1024 * 1024

    private let bytes: [UInt8]
    let entries: [Entry]

    static func isZip(_ data: Data) -> Bool {
        data.starts(with: [0x50, 0x4B, 0x03, 0x04]) || data.starts(with: [0x50, 0x4B, 0x05, 0x06])
    }

    /// `namesAreUTF8` is for an archive whose writer names files in UTF-8
    /// without marking them so.
    init(data: Data, namesAreUTF8: Bool = false) throws {
        let bytes = [UInt8](data)
        self.bytes = bytes
        guard let end = Self.endOfCentralDirectory(in: bytes) else { throw ReadError.notAZipArchive }

        let entryCount = Int(Self.uint16(bytes, end + 10))
        var offset = Int(Self.uint32(bytes, end + 16))
        guard entryCount != 0xFFFF, offset != 0xFFFF_FFFF else { throw ReadError.unsupported }

        var entries: [Entry] = []
        for _ in 0..<entryCount {
            let record = try CentralRecord(bytes, at: offset)
            guard !record.hasZIP64SizeOrOffset else { throw ReadError.unsupported }

            let nameBytes = record.nameBytes
            // Bit 11 marks a UTF-8 name; older tools wrote code page 437,
            // which matches Latin-1 for the ASCII names Bible archives use.
            let path = namesAreUTF8 || record.flags & 0x0800 != 0
                ? String(decoding: nameBytes, as: UTF8.self)
                : String(bytes: nameBytes, encoding: .isoLatin1) ?? String(decoding: nameBytes, as: UTF8.self)
            if record.flags & 0x0001 == 0 {
                entries.append(Entry(
                    path: path,
                    method: record.method,
                    crc: record.crc,
                    compressedSize: Int(record.compressedSize),
                    uncompressedSize: Int(record.uncompressedSize),
                    localHeaderOffset: Int(record.localHeaderOffset)
                ))
            }
            offset += record.length
        }
        self.entries = entries
    }

    /// An entry's bytes, which must have the checksum the archive gives them.
    func intactContents(of entry: Entry) throws -> Data {
        let data = try contents(of: entry)
        var crc = LampCRC32()
        data.withUnsafeBytes { crc.update($0) }
        guard crc.value == entry.crc else { throw ReadError.damaged }
        return data
    }

    func contents(of entry: Entry) throws -> Data {
        guard entry.uncompressedSize <= Self.maximumEntrySize else { throw ReadError.entryTooLarge(entry.path) }
        let header = entry.localHeaderOffset
        guard header + 30 <= bytes.count, Self.uint32(bytes, header) == 0x0403_4B50 else {
            throw ReadError.damaged
        }
        let start = header + 30 + Int(Self.uint16(bytes, header + 26)) + Int(Self.uint16(bytes, header + 28))
        guard start + entry.compressedSize <= bytes.count else { throw ReadError.damaged }
        let stored = Data(bytes[start..<(start + entry.compressedSize)])

        switch entry.method {
        case 0:
            return stored
        case 8:
            guard entry.uncompressedSize > 0 else { return Data() }
            // LampZlib's format is raw DEFLATE, which is what a zip entry
            // holds. Asking for one byte more than the header declares bounds
            // the memory a lying header can take and shows the lie.
            guard let inflated = try? LampZlib.decompressedPrefix(of: stored, count: entry.uncompressedSize + 1),
                  inflated.count == entry.uncompressedSize else { throw ReadError.damaged }
            return inflated
        default:
            throw ReadError.unsupported
        }
    }

    private static func endOfCentralDirectory(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        // The record is 22 bytes plus a comment of at most 65,535.
        let earliest = max(0, bytes.count - 22 - 0xFFFF)
        var offset = bytes.count - 22
        while offset >= earliest {
            if uint32(bytes, offset) == 0x0605_4B50 { return offset }
            offset -= 1
        }
        return nil
    }

    static func uint16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }
}
