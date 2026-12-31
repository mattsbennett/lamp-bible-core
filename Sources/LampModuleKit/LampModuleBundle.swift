#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#endif
import Foundation

/// A stored zip of whole .lamp files in share order.
public enum LampModuleBundle {
    public static let filenameExtension = "lampbundle"
    public static let typeIdentifier = "com.neus.lamp-bible.lampbundle"
    public static let mostMembers = 1_000

    private static let memberSuffix = ".lamp"
    private static let maximumNameBytes = 255

    public static func isBundle(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == filenameExtension
    }

    public static func filename(titled title: String) -> String {
        filename(titled: title, orElse: "Modules", suffix: "." + filenameExtension)
    }

    /// A title as a filename, without what a filename can't hold.
    package static func filename(titled title: String, orElse untitled: String, suffix: String) -> String {
        let separators = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let cleaned = title.components(separatedBy: separators).joined(separator: "-")
            .trimmingCharacters(in: trim)
        return filename(stem: cleaned.isEmpty ? untitled : cleaned, suffix: suffix)
    }

    public static func isMemberName(_ name: String) -> Bool {
        memberStem(name) != nil
    }

    private static func memberStem(_ name: String) -> String? {
        guard name.utf8.count <= maximumNameBytes, LampPath.hasSuffix(memberSuffix, in: name) else { return nil }
        let stem = String(decoding: name.utf8.dropLast(memberSuffix.utf8.count), as: UTF8.self)
        return LampModuleIdentifier.isValid(stem) ? stem : nil
    }

    private static func filename(stem: String, suffix: String) -> String {
        var remaining = maximumNameBytes - suffix.utf8.count
        let prefix = stem.unicodeScalars.prefix { scalar in
            remaining -= scalar.utf8.count
            return remaining >= 0
        }
        return String(prefix) + suffix
    }

    private static func uniqueNames(_ names: [String]) throws -> [String] {
        var nextNumber: [LampExactID: Int] = [:]
        return try names.map { name in
            guard let stem = memberStem(name) else { throw WriteError.invalidName(name) }
            let key = LampExactID(name)
            guard var number = nextNumber[key] else {
                nextNumber[key] = 2
                return name
            }
            var candidate: String
            repeat {
                candidate = filename(stem: stem, suffix: "-\(number)" + memberSuffix)
                number += 1
            } while nextNumber[LampExactID(candidate)] != nil
            nextNumber[key] = number
            nextNumber[LampExactID(candidate)] = 2
            return candidate
        }
    }

    /// Reserve the longest possible name in both headers before names are known.
    public static func holds(byteCounts: [Int64]) -> Bool {
        guard byteCounts.count <= mostMembers else { return false }
        var offset: Int64 = 0
        for count in byteCounts {
            guard UInt32(exactly: count) != nil else { return false }
            offset += 30 + Int64(maximumNameBytes) + count
        }
        offset += Int64(byteCounts.count * (46 + maximumNameBytes))
        return offset <= UInt32.max
    }

    public enum WriteError: LocalizedError, Equatable {
        case invalidName(String)
        case tooLarge
        case changedWhileRead(String)

        public var errorDescription: String? {
            switch self {
            case .invalidName: "A module has an invalid filename."
            case .tooLarge: "These modules are too large to share as one file."
            case .changedWhileRead: "A module changed while it was being shared. Try again."
            }
        }
    }

    /// Returns the names as stored. The callback receives each completed member's zero-based index.
    @discardableResult
    public static func write(
        _ members: [(file: URL, name: String)], to url: URL,
        afterEach: (Int) throws -> Void = { _ in }
    ) throws -> [String] {
        guard members.count <= mostMembers else { throw WriteError.tooLarge }
        let names = try uniqueNames(members.map(\.name))
        // A bundle can have more members than the process can hold open.
        let sizes = try members.map { try size(of: $0.file) }
        guard holds(byteCounts: sizes) else { throw WriteError.tooLarge }
        try writeStored(
            members.indices.map { (members[$0].file, names[$0], sizes[$0]) }, to: url, afterEach: afterEach
        )
        return names
    }

    static func size(of file: URL) throws -> Int64 {
        try withSource(file) { _, size in size }
    }

    /// How long `writeStored` makes the zip.
    static func storedLength(_ members: [(name: String, size: Int64)]) -> Int64 {
        members.reduce(22) { $0 + 76 + 2 * Int64($1.name.utf8.count) + $1.size }
    }

    /// Writes a stored zip of whole files where nothing is yet. The names are
    /// unique, and the caller has checked that everything fits its field.
    static func writeStored(
        _ members: [(file: URL, name: String, size: Int64)], to url: URL,
        afterEach: (Int) throws -> Void = { _ in }
    ) throws {
        let output = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { throw posixError(errno, url) }
        var finished = false
        defer { if !finished { unlink(url.path) } }
        do {
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 1)
            defer { buffer.deallocate() }
            var directory = Data()
            var offset: UInt32 = 0
            for (i, member) in members.enumerated() {
                let size = UInt32(member.size)
                let header = localHeader(name: member.name, size: size)
                try header.withUnsafeBytes { try writeAll($0, to: output, url) }
                let crc = try copy(member.file, name: member.name, size: member.size, buffer: buffer, to: output, url)
                try withUnsafeBytes(of: crc.littleEndian) {
                    try writeAll($0, to: output, url, at: off_t(offset) + 14)
                }
                directory.appendCentralRecord(name: member.name, size: size, crc: crc, offset: offset)
                offset += UInt32(header.count) + size
                try afterEach(i)
            }
            directory.appendEndRecord(count: UInt16(members.count), offset: offset)
            try directory.withUnsafeBytes { try writeAll($0, to: output, url) }
        } catch {
            close(output)
            throw error
        }
        guard close(output) == 0 else { throw posixError(errno, url) }
        finished = true
    }

    private static func withSource<T>(_ url: URL, _ body: (Int32, Int64) throws -> T) throws -> T {
        let input = open(url.path, O_RDONLY | O_NONBLOCK)
        guard input >= 0 else { throw posixError(errno, url) }
        defer { close(input) }
        return try body(input, sourceSize(input, url))
    }

    private static func sourceSize(_ input: Int32, _ url: URL) throws -> Int64 {
        var status = stat()
        guard fstat(input, &status) == 0 else { throw posixError(errno, url) }
        guard status.st_mode & S_IFMT == S_IFREG else { throw posixError(EINVAL, url) }
        return Int64(status.st_size)
    }

    private static func copy(
        _ file: URL, name: String, size: Int64, buffer: UnsafeMutableRawBufferPointer,
        to output: Int32, _ url: URL
    ) throws -> UInt32 {
        try withSource(file) { input, currentSize in
            guard currentSize == size else { throw WriteError.changedWhileRead(name) }
            var remaining = size
            var crc = LampCRC32()
            while true {
                let count = read(input, buffer.baseAddress, buffer.count)
                if count < 0 {
                    if errno == EINTR { continue }
                    throw posixError(errno, file)
                }
                if count == 0 { break }
                remaining -= Int64(count)
                guard remaining >= 0 else { throw WriteError.changedWhileRead(name) }
                let bytes = UnsafeRawBufferPointer(rebasing: buffer[..<count])
                crc.update(bytes)
                try writeAll(bytes, to: output, url)
            }
            // A truncation behind the read position can still leave the byte count exact.
            guard remaining == 0, try sourceSize(input, file) == size else {
                throw WriteError.changedWhileRead(name)
            }
            return crc.value
        }
    }

    private static func localHeader(name: String, size: UInt32, crc: UInt32 = 0) -> Data {
        var header = Data()
        header.put32(0x0403_4B50)
        header.appendFields(name: name, size: size, crc: crc)
        header.append(contentsOf: name.utf8)
        return header
    }

    public enum ReadError: LocalizedError, Equatable {
        case notABundle
        case damaged
        case newerFormat
        case empty

        public var errorDescription: String? {
            switch self {
            case .notABundle: "This isn't a Lamp module bundle."
            case .damaged: "This module bundle is damaged and can't be opened."
            case .newerFormat: "This module bundle was made by a newer version of Lamp. Update Lamp to open it."
            case .empty: "This module bundle holds no modules."
            }
        }
    }

    public struct Member: Sendable {
        public let name: String
        public let byteCount: Int64
    }

    public struct Contents: Sendable {
        public let members: [Member]
        public var unknownEntries: Int { entries.count - members.count }

        private struct Entry: Sendable {
            let name: String
            let offset: Int64
            let size: UInt32
            let crc: UInt32

            func bodyOffset(_ input: Int32, _ url: URL) throws -> Int64 {
                let header = localHeader(name: name, size: size, crc: crc)
                let actual = try Contents.bytes(input, url, at: offset, count: header.count)
                guard LampZipArchive.uint32(actual, 18) != .max, LampZipArchive.uint32(actual, 22) != .max
                else { throw ReadError.newerFormat }
                guard actual.elementsEqual(header) else { throw ReadError.damaged }
                return offset + Int64(header.count)
            }
        }

        private let url: URL
        private let fileSize: Int64
        private let entries: [Entry]

        /// Local headers and member bytes are checked only on unpack.
        public init(fileAt url: URL) throws {
            self.url = url
            (fileSize, entries) = try withSource(url) { input, size in
                (size, try Self.directory(input, url, size: size))
            }
            members = entries.compactMap {
                isMemberName($0.name) ? Member(name: $0.name, byteCount: Int64($0.size)) : nil
            }
            guard !members.isEmpty else { throw ReadError.empty }
        }

        private static func directory(_ input: Int32, _ url: URL, size: Int64) throws -> [Entry] {
            let endOffset = size - 22
            guard endOffset >= 0 else { throw ReadError.notABundle }
            let end = try bytes(input, url, at: endOffset, count: 22)
            guard LampZipArchive.uint32(end, 0) == 0x0605_4B50 else {
                let start = try bytes(input, url, at: 0, count: 4)
                throw LampZipArchive.isZip(Data(start)) ? ReadError.damaged : ReadError.notABundle
            }
            let disk = LampZipArchive.uint16(end, 4)
            let directoryDisk = LampZipArchive.uint16(end, 6)
            let onDisk = LampZipArchive.uint16(end, 8)
            let count = Int(LampZipArchive.uint16(end, 10))
            let length = LampZipArchive.uint32(end, 12)
            let offset = LampZipArchive.uint32(end, 16)
            guard disk != .max, directoryDisk != .max, onDisk != .max, count <= mostMembers,
                  length != .max, offset != .max else { throw ReadError.newerFormat }
            guard Int64(offset) + Int64(length) == endOffset else {
                if endOffset >= 20 {
                    let locator = try bytes(input, url, at: endOffset - 20, count: 4)
                    if LampZipArchive.uint32(locator, 0) == 0x0706_4B50 { throw ReadError.newerFormat }
                }
                throw ReadError.damaged
            }
            guard disk == 0, directoryDisk == 0, onDisk == count, LampZipArchive.uint16(end, 20) == 0,
                  length <= count * (46 + maximumNameBytes) else { throw ReadError.damaged }
            let directory = try bytes(input, url, at: Int64(offset), count: Int(length))
            return try parse(directory, count: count, offset: offset)
        }

        private static func parse(_ directory: [UInt8], count: Int, offset: UInt32) throws -> [Entry] {
            var entries: [Entry] = []
            var names = Set<LampExactID>()
            var position = 0
            var local: Int64 = 0
            for _ in 0..<count {
                guard let record = try? LampZipArchive.CentralRecord(directory, at: position) else {
                    throw ReadError.damaged
                }
                guard record.method == 0, record.flags & ~0x0800 == 0,
                      !record.hasZIP64SizeOrOffset, record.disk != .max else { throw ReadError.newerFormat }
                guard record.nameLength <= maximumNameBytes,
                      let name = String(validating: record.nameBytes, as: UTF8.self),
                      LampPath.isComponent(name), names.insert(LampExactID(name)).inserted,
                      record.localHeaderOffset == local else { throw ReadError.damaged }

                // Reuse the writer's exact layout, including dates and attributes.
                var expected = Data()
                expected.appendCentralRecord(
                    name: name, size: record.compressedSize, crc: record.crc, offset: record.localHeaderOffset
                )
                guard directory[position...].starts(with: expected) else { throw ReadError.damaged }
                entries.append(Entry(name: name, offset: local, size: record.compressedSize, crc: record.crc))
                local += 30 + Int64(record.nameLength) + Int64(record.compressedSize)
                position += record.length
            }
            guard position == directory.count, local == offset else { throw ReadError.damaged }
            guard holds(byteCounts: entries.map { Int64($0.size) }) else { throw ReadError.newerFormat }
            return entries
        }

        /// Each member gets a fresh directory so distinct names can share a filesystem spelling.
        public func unpack(into folder: URL) throws -> [URL] {
            try withSource(url) { input, size in
                guard size == fileSize else { throw ReadError.damaged }
                let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 1)
                defer { buffer.deallocate() }
                let created = mkdir(folder.path, 0o700) == 0
                guard created || errno == EEXIST else { throw posixError(errno, folder) }
                var files: [URL] = []
                do {
                    for entry in entries {
                        let start = try entry.bodyOffset(input, url)
                        guard isMemberName(entry.name) else { continue }

                        let directory = folder.appendingPathComponent(String(files.count), isDirectory: true)
                        guard mkdir(directory.path, 0o700) == 0 else { throw posixError(errno, directory) }
                        let file = directory.appendingPathComponent(entry.name)
                        let output = open(file.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
                        guard output >= 0 else {
                            let error = posixError(errno, file)
                            rmdir(directory.path)
                            throw error
                        }
                        files.append(file)
                        try extract(entry, from: input, at: start, to: output, file, buffer: buffer)
                    }
                    return files
                } catch {
                    for file in files {
                        unlink(file.path)
                        rmdir(file.deletingLastPathComponent().path)
                    }
                    if created { rmdir(folder.path) }
                    throw error
                }
            }
        }

        private func extract(
            _ entry: Entry, from input: Int32, at start: Int64, to output: Int32, _ file: URL,
            buffer: UnsafeMutableRawBufferPointer
        ) throws {
            do {
                var crc = LampCRC32()
                var copied: Int64 = 0
                while copied < entry.size {
                    let count = Int(min(Int64(buffer.count), Int64(entry.size) - copied))
                    let chunk = UnsafeMutableRawBufferPointer(rebasing: buffer[..<count])
                    try Self.readAll(input, url, at: start + copied, into: chunk)
                    let bytes = UnsafeRawBufferPointer(chunk)
                    crc.update(bytes)
                    try writeAll(bytes, to: output, file)
                    copied += Int64(count)
                }
                guard crc.value == entry.crc else { throw ReadError.damaged }
            } catch {
                close(output)
                throw error
            }
            guard close(output) == 0 else { throw posixError(errno, file) }
        }

        private static func bytes(_ input: Int32, _ url: URL, at offset: Int64, count: Int) throws -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: count)
            try bytes.withUnsafeMutableBytes { try readAll(input, url, at: offset, into: $0) }
            return bytes
        }

        private static func readAll(
            _ input: Int32, _ url: URL, at offset: Int64, into buffer: UnsafeMutableRawBufferPointer
        ) throws {
            var done = 0
            while done < buffer.count {
                let count = pread(input, buffer.baseAddress! + done, buffer.count - done, off_t(offset) + off_t(done))
                if count < 0 {
                    if errno == EINTR { continue }
                    throw posixError(errno, url)
                }
                guard count > 0 else { throw ReadError.damaged }
                done += count
            }
        }
    }
}

private extension Data {
    mutating func put16(_ value: UInt16) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func put32(_ value: UInt32) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendFields(name: String, size: UInt32, crc: UInt32) {
        put16(10) // Version needed
        put16(0x0800) // UTF-8
        put16(0) // Stored
        put16(0)
        put16(0x0021) // 1980-01-01
        put32(crc)
        put32(size)
        put32(size)
        put16(UInt16(name.utf8.count))
        put16(0) // No extra fields
    }

    mutating func appendCentralRecord(name: String, size: UInt32, crc: UInt32, offset: UInt32) {
        put32(0x0201_4B50)
        put16(20)
        appendFields(name: name, size: size, crc: crc)
        put16(0) // Comment
        put16(0) // Disk
        put16(0) // Internal attributes
        put32(0) // External attributes
        put32(offset)
        append(contentsOf: name.utf8)
    }

    mutating func appendEndRecord(count: UInt16, offset: UInt32) {
        let length = UInt32(self.count)
        put32(0x0605_4B50)
        put16(0)
        put16(0)
        put16(count)
        put16(count)
        put32(length)
        put32(offset)
        put16(0)
    }
}

private func writeAll(_ bytes: UnsafeRawBufferPointer, to fd: Int32, _ url: URL, at offset: off_t? = nil) throws {
    var done = 0
    while done < bytes.count {
        let start = bytes.baseAddress! + done
        let remaining = bytes.count - done
        let count = if let offset {
            pwrite(fd, start, remaining, offset + off_t(done))
        } else {
            write(fd, start, remaining)
        }
        if count < 0 {
            if errno == EINTR { continue }
            throw posixError(errno, url)
        }
        guard count > 0 else { throw posixError(EIO, url) }
        done += count
    }
}

private func posixError(_ code: Int32, _ url: URL) -> Error {
    NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
}
