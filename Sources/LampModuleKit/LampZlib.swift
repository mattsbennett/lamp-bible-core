#if canImport(Compression)
import Compression
#else
import LampDeflate
#endif
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// Unpacks zlib data — the raw DEFLATE that `NSData.compressed(using: .zlib)`
/// writes — straight into a file, a chunk at a time.
///
/// A module can unpack to hundreds of megabytes. Unpacking one in memory,
/// beside the sync archive it arrived in, is more than iOS allows an app, so
/// anything bound for disk should come through here rather than through
/// `NSData.decompressed(using:)`.
public enum LampZlib {
    // Bump LampSyncModuleRefusals.rules if this limit changes what sync refuses.
    /// The most a module may unpack to, 6 GiB: the plan's proposal (D4),
    /// unmeasured, kept the same on both apps.
    public static let largestModule: Int64 = 6 << 30

    public enum DecompressionError: Error, Equatable {
        /// The data is damaged, or ends before the stream does.
        case invalidData
        /// The unpacked bytes would pass the most the caller allows.
        case tooLarge
    }

    /// Unpacks the file at `source` into `url`, a chunk at a time from file
    /// to file, so neither the packed nor the unpacked bytes are ever held
    /// in memory. Reads through a file descriptor, not a mapping: a file a
    /// reader picks may be on a volume that mapping does not trust, where
    /// `.mappedIfSafe` would read it whole.
    ///
    /// Replaces whatever is at `url`. Throws `tooLarge` once the unpacked
    /// bytes would pass `maximumBytes`, and `invalidData` for damaged or
    /// truncated input; either way, nothing is left at `url`. A source that
    /// is not a regular file is `invalidData`, and a `url` that is the
    /// source, by any name, is refused before anything is written.
    public static func decompress(fileAt source: URL, to url: URL, maximumBytes: Int64 = .max) throws {
        try decompress(fileAt: source, to: url, maximumBytes: maximumBytes, afterEachWrite: {})
    }

    /// `afterEachWrite` runs after each chunk is written, for a test to
    /// sample the footprint while the unpack is under way.
    static func decompress(
        fileAt source: URL, to url: URL, maximumBytes: Int64, afterEachWrite: () -> Void
    ) throws {
        let (input, inputStatus) = try openRegularFile(source)
        defer { close(input) }
        // Not truncated until it is known not to be the source, by a link
        // or another name: emptying it would destroy what is being read.
        let output = open(url.path, O_WRONLY | O_CREAT, 0o644)
        guard output >= 0 else { throw posixError(errno, url) }
        var finished = false
        var ownsOutput = false
        defer {
            close(output)
            if ownsOutput, !finished { unlink(url.path) }
        }
        var outputStatus = stat()
        guard fstat(output, &outputStatus) == 0 else { throw posixError(errno, url) }
        guard outputStatus.st_dev != inputStatus.st_dev || outputStatus.st_ino != inputStatus.st_ino else {
            throw posixError(EINVAL, url)
        }
        ownsOutput = true
        guard ftruncate(output, 0) == 0 else { throw posixError(errno, url) }

        try decode(input, from: source, maximumBytes: maximumBytes) { chunk, count in
            try writeAll(chunk, count: count, to: output, url)
            afterEachWrite()
        }
        finished = true
    }

    /// The SHA-256, in lowercase hex, of what the file at `source` unpacks
    /// to, read and unpacked a chunk at a time: a check that a packed file
    /// holds exactly what it was packed from, without unpacking it to memory
    /// or to disk. Throws as `decompress(fileAt:to:maximumBytes:)` does.
    public static func sha256OfDecompressed(fileAt source: URL, maximumBytes: Int64 = .max) throws -> String {
        let (input, _) = try openRegularFile(source)
        defer { close(input) }
        var hasher = SHA256()
        try decode(input, from: source, maximumBytes: maximumBytes) { chunk, count in
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: chunk, count: count))
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Opens `url` for reading, refusing anything but a regular file. Not
    /// blocking, so a FIFO is refused rather than waited on.
    private static func openRegularFile(_ url: URL) throws -> (Int32, stat) {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { throw posixError(errno, url) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            let failure = errno
            close(descriptor)
            throw posixError(failure, url)
        }
        guard status.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            throw DecompressionError.invalidData
        }
        return (descriptor, status)
    }

    private static func writeAll(_ bytes: UnsafeMutablePointer<UInt8>, count: Int, to descriptor: Int32, _ url: URL) throws {
        var offset = 0
        while offset < count {
            let wrote = write(descriptor, bytes + offset, count - offset)
            if wrote < 0 {
                if errno == EINTR { continue }
                throw posixError(errno, url)
            }
            offset += wrote
        }
    }

    private static func posixError(_ code: Int32, _ url: URL) -> Error {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSFilePathErrorKey: url.path])
    }
}

// Apple platforms unpack and pack through Compression, everywhere else
// through core's own zlib at the same settings; the Mac's tests hold the two
// to the same bytes.
#if canImport(Compression)
extension LampZlib {
    /// Replaces whatever is at `url` with the unpacked bytes.
    public static func decompress(_ data: Data, to url: URL) throws {
        try process(data, operation: COMPRESSION_STREAM_DECODE, to: url)
    }

    /// Packs the file at `source` into `url`, a chunk at a time, in the
    /// format `NSData.compressed(using: .zlib)` writes.
    public static func compress(fileAt source: URL, to url: URL) throws {
        try process(Data(contentsOf: source, options: .alwaysMapped), operation: COMPRESSION_STREAM_ENCODE, to: url)
    }

    /// As much of the unpacked start as `data`, which may be only the start
    /// of a compressed body, yields, up to `count` bytes. Never throws: a
    /// short or truncated input gives a shorter start.
    public static func decompressedStart(of data: Data, upTo count: Int) -> Data {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard count > 0, !data.isEmpty,
              compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { return Data() }
        defer { compression_stream_destroy(stream) }
        var start = Data(count: count)
        let produced = start.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) -> Int in
            data.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                guard let from = source.bindMemory(to: UInt8.self).baseAddress,
                      let to = output.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                stream.pointee.src_ptr = from
                stream.pointee.src_size = source.count
                stream.pointee.dst_ptr = to
                stream.pointee.dst_size = count
                while stream.pointee.dst_size > 0 {
                    let before = stream.pointee.dst_size
                    let status = compression_stream_process(stream, 0)
                    guard status == COMPRESSION_STATUS_OK, stream.pointee.dst_size < before else { break }
                }
                return count - stream.pointee.dst_size
            }
        }
        return start.prefix(produced)
    }

    /// The first `count` unpacked bytes, or all of them if there are fewer,
    /// without unpacking the rest: enough to read a header from a body that
    /// may unpack to hundreds of megabytes.
    public static func decompressedPrefix(of data: Data, count: Int) throws -> Data {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            == COMPRESSION_STATUS_OK
        else { throw DecompressionError.invalidData }
        defer { compression_stream_destroy(stream) }
        var prefix = Data(count: count)
        let produced = try prefix.withUnsafeMutableBytes { (output: UnsafeMutableRawBufferPointer) -> Int in
            try data.withUnsafeBytes { (source: UnsafeRawBufferPointer) -> Int in
                guard let start = source.bindMemory(to: UInt8.self).baseAddress,
                      let destination = output.bindMemory(to: UInt8.self).baseAddress
                else { throw DecompressionError.invalidData }
                stream.pointee.src_ptr = start
                stream.pointee.src_size = source.count
                stream.pointee.dst_ptr = destination
                stream.pointee.dst_size = count
                // All the input is given at once, so it is final from the start.
                let finalize = Int32(bitPattern: COMPRESSION_STREAM_FINALIZE.rawValue)
                while stream.pointee.dst_size > 0 {
                    let before = stream.pointee.dst_size
                    let status = compression_stream_process(stream, finalize)
                    if status == COMPRESSION_STATUS_END { break }
                    guard status == COMPRESSION_STATUS_OK, stream.pointee.dst_size < before else {
                        throw DecompressionError.invalidData
                    }
                }
                return count - stream.pointee.dst_size
            }
        }
        return prefix.prefix(produced)
    }

    /// Packs `data` in memory, as `NSData.compressed(using: .zlib)` does.
    /// A file bound for disk should go through `compress(fileAt:to:)`.
    public static func compress(_ data: Data) throws -> Data {
        try (data as NSData).compressed(using: .zlib) as Data
    }

    /// Unpacks `data` in memory. Throws for data that is damaged, truncated
    /// or empty; bytes after the stream's end are ignored. Anything that may
    /// unpack to more than a few megabytes should go to disk through
    /// `decompress(_:to:)`.
    public static func decompress(_ data: Data) throws -> Data {
        try (data as NSData).decompressed(using: .zlib) as Data
    }

    /// Unpacks what `input` reads, handing each chunk to `sink` as it is
    /// made, until the stream ends.
    private static func decode(
        _ input: Int32, from source: URL, maximumBytes: Int64,
        sink: (UnsafeMutablePointer<UInt8>, Int) throws -> Void
    ) throws {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
            == COMPRESSION_STATUS_OK
        else { throw DecompressionError.invalidData }
        defer { compression_stream_destroy(stream) }

        let chunkSize = 1 << 20
        let inputChunk = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { inputChunk.deallocate() }
        let outputChunk = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { outputChunk.deallocate() }

        stream.pointee.src_ptr = UnsafePointer(inputChunk)
        stream.pointee.src_size = 0
        var inputEnded = false
        var produced: Int64 = 0
        while true {
            if stream.pointee.src_size == 0, !inputEnded {
                let count = read(input, inputChunk, chunkSize)
                if count < 0, errno == EINTR { continue }
                guard count >= 0 else { throw posixError(errno, source) }
                inputEnded = count == 0
                stream.pointee.src_ptr = UnsafePointer(inputChunk)
                stream.pointee.src_size = count
            }
            stream.pointee.dst_ptr = outputChunk
            stream.pointee.dst_size = chunkSize
            let flags = inputEnded ? Int32(bitPattern: COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(stream, flags)
            let made = chunkSize - stream.pointee.dst_size
            if made > 0 {
                produced += Int64(made)
                guard produced <= maximumBytes else { throw DecompressionError.tooLarge }
                try sink(outputChunk, made)
            }
            switch status {
            case COMPRESSION_STATUS_END:
                return
            case COMPRESSION_STATUS_OK where made > 0 || stream.pointee.src_size > 0 || !inputEnded:
                continue
            default:
                // An error, or input exhausted with the stream unfinished:
                // a truncated module must not pass as a short one.
                throw DecompressionError.invalidData
            }
        }
    }

    private static func process(_ data: Data, operation: compression_stream_operation, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }

        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, operation, COMPRESSION_ZLIB)
            == COMPRESSION_STATUS_OK
        else { throw DecompressionError.invalidData }
        defer { compression_stream_destroy(stream) }

        let chunkSize = 1 << 20
        let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { chunk.deallocate() }

        try data.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            guard let start = source.bindMemory(to: UInt8.self).baseAddress else {
                throw DecompressionError.invalidData
            }
            stream.pointee.src_ptr = start
            stream.pointee.src_size = source.count
            let finalize = Int32(bitPattern: COMPRESSION_STREAM_FINALIZE.rawValue)

            while true {
                stream.pointee.dst_ptr = chunk
                stream.pointee.dst_size = chunkSize
                let status = compression_stream_process(stream, finalize)
                let produced = chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    try autoreleasepool {
                        try handle.write(contentsOf: UnsafeBufferPointer(start: chunk, count: produced))
                    }
                }
                switch status {
                case COMPRESSION_STATUS_END:
                    return
                case COMPRESSION_STATUS_OK where produced > 0 || stream.pointee.src_size > 0:
                    continue
                default:
                    // An error, or input exhausted with the stream unfinished:
                    // a truncated module must not pass as a short one.
                    throw DecompressionError.invalidData
                }
            }
        }
    }
}
#else
extension LampZlib {
    /// Replaces whatever is at `url` with the unpacked bytes.
    public static func decompress(_ data: Data, to url: URL) throws {
        let handle = try openForWriting(url)
        defer { try? handle.close() }
        try portable {
            try LampDeflate.inflate(data) { try handle.write(contentsOf: $0) }
        }
    }

    /// Packs the file at `source` into `url`, a chunk at a time, in the
    /// format `NSData.compressed(using: .zlib)` writes.
    /// The file is mapped and packed whole, as on Apple platforms: zlib's
    /// bytes can depend on where its input runs out.
    public static func compress(fileAt source: URL, to url: URL) throws {
        let data = try Data(contentsOf: source, options: .alwaysMapped)
        let output = try openForWriting(url)
        defer { try? output.close() }
        try portable {
            try LampDeflate.deflate(data) { try output.write(contentsOf: $0) }
        }
    }

    /// As much of the unpacked start as `data`, which may be only the start
    /// of a compressed body, yields, up to `count` bytes. Never throws: a
    /// short or truncated input gives a shorter start.
    public static func decompressedStart(of data: Data, upTo count: Int) -> Data {
        LampDeflate.inflateStart(data, upTo: count)
    }

    /// The first `count` unpacked bytes, or all of them if there are fewer,
    /// without unpacking the rest: enough to read a header from a body that
    /// may unpack to hundreds of megabytes.
    public static func decompressedPrefix(of data: Data, count: Int) throws -> Data {
        try portable { try LampDeflate.inflatePrefix(data, count: count) }
    }

    /// Packs `data` in memory, as `NSData.compressed(using: .zlib)` does.
    /// A file bound for disk should go through `compress(fileAt:to:)`.
    public static func compress(_ data: Data) throws -> Data {
        try portable { try LampDeflate.deflate(data) }
    }

    /// Unpacks `data` in memory. Throws for data that is damaged, truncated
    /// or empty; bytes after the stream's end are ignored. Anything that may
    /// unpack to more than a few megabytes should go to disk through
    /// `decompress(_:to:)`.
    public static func decompress(_ data: Data) throws -> Data {
        try portable { try LampDeflate.inflate(data) }
    }

    /// Unpacks what `input` reads, handing each chunk to `sink` as it is
    /// made, until the stream ends.
    private static func decode(
        _ input: Int32, from source: URL, maximumBytes: Int64,
        sink: (UnsafeMutablePointer<UInt8>, Int) throws -> Void
    ) throws {
        try portable {
            try LampDeflate.inflate(maximumBytes: maximumBytes, reading: { buffer in
                while true {
                    let count = read(input, buffer.baseAddress, buffer.count)
                    if count < 0, errno == EINTR { continue }
                    guard count >= 0 else { throw posixError(errno, source) }
                    return count
                }
            }, sink: { piece in
                try sink(UnsafeMutablePointer(mutating: piece.assumingMemoryBound(to: UInt8.self).baseAddress!), piece.count)
            })
        }
    }

    private static func openForWriting(_ url: URL) throws -> FileHandle {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        return try FileHandle(forWritingTo: url)
    }

    /// LampDeflate's failures as this type's own; any other error, from a
    /// read or a write, passes through.
    private static func portable<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch LampDeflate.Failure.invalidData {
            throw DecompressionError.invalidData
        } catch LampDeflate.Failure.tooLarge {
            throw DecompressionError.tooLarge
        }
    }
}
#endif
