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
        let separators = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "."))
        let cleaned = title.components(separatedBy: separators).joined(separator: "-")
            .trimmingCharacters(in: trim)
        return filename(stem: cleaned.isEmpty ? "Modules" : cleaned, suffix: "." + filenameExtension)
    }

    public static func isMemberName(_ name: String) -> Bool {
        name.utf8.count <= maximumNameBytes && name.hasSuffix(memberSuffix)
            && LampModuleIdentifier.isValid(String(name.dropLast(memberSuffix.count)))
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
            guard isMemberName(name) else { throw WriteError.invalidName(name) }
            let key = LampExactID(name)
            guard var number = nextNumber[key] else {
                nextNumber[key] = 2
                return name
            }
            let stem = String(name.dropLast(memberSuffix.count))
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

    public enum WriteError: Error, Equatable {
        case invalidName(String)
        case tooLarge
        case changedWhileRead(String)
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
        let sizes = try members.map { member in
            try withSource(member.file) { _, size in size }
        }
        guard holds(byteCounts: sizes) else { throw WriteError.tooLarge }

        let output = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard output >= 0 else { throw posixError(errno, url) }
        var finished = false
        defer { if !finished { unlink(url.path) } }
        do {
            let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 20, alignment: 1)
            defer { buffer.deallocate() }
            var directory = Data()
            var offset: UInt32 = 0
            for i in members.indices {
                let size = UInt32(sizes[i])
                let name = names[i]
                let header = localHeader(name: name, size: size)
                try header.withUnsafeBytes { try writeAll($0, to: output, url) }
                let crc = try copy(members[i].file, name: name, size: sizes[i], buffer: buffer, to: output, url)
                try withUnsafeBytes(of: crc.littleEndian) {
                    try writeAll($0, to: output, url, at: off_t(offset) + 14)
                }
                directory.appendCentralRecord(name: name, size: size, crc: crc, offset: offset)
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
        return names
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

    private static func localHeader(name: String, size: UInt32) -> Data {
        var header = Data()
        header.put32(0x0403_4B50)
        header.appendFields(name: name, size: size, crc: 0)
        header.append(contentsOf: name.utf8)
        return header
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
