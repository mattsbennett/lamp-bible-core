import CLampZlib
import Foundation

/// Raw DEFLATE through core's own zlib, at the settings Apple's
/// `COMPRESSION_ZLIB` uses: level 5, a 32 KiB window with no zlib header or
/// trailer, memLevel 8 and the default strategy. At those settings its bytes
/// are `NSData.compressed(using: .zlib)`'s, so a file published from a
/// device without Apple's Compression has the bytes, and the digest, a Mac
/// would give it.
///
/// `LampZlib` calls it where Compression is missing. The Mac's tests call it
/// beside Compression to hold the two to the same bytes.
public enum LampDeflate {
    /// Apple's level, and the only one offered: zlib's own default, 6,
    /// gives different bytes for most inputs, and at 0 the bytes depend on
    /// how the input is split.
    public static let level: Int32 = 5

    public enum Failure: Error, Equatable {
        /// The data is damaged, or ends before the stream does.
        case invalidData
        /// The unpacked bytes would pass the most the caller allows.
        case tooLarge
    }

    static let chunkSize = 1 << 20

    /// Packs `data` in memory. Empty data packs to the two bytes of an empty
    /// final block, as Apple's encoder writes.
    public static func deflate(_ data: Data) throws -> Data {
        var packed = Data()
        try deflate(data) { packed.append(contentsOf: $0) }
        return packed
    }

    /// Packs `data`, handing each piece of output to `sink`. The input is
    /// offered to zlib whole, as Apple's encoder takes it: zlib's bytes can
    /// depend on where its input runs out, so input handed over in pieces
    /// may pack differently (a first piece of 65,535 bytes did). A file is
    /// mapped and passed whole, not read in chunks.
    public static func deflate(_ data: Data, sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let stream = try Stream(deflating: true)
        let output = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 1)
        defer { output.deallocate() }
        try data.withUnsafeBytes { input in
            var offered = input
            while true {
                // zlib takes at most 4 GiB a call, so only input larger than
                // that reaches it in more than one piece.
                let finishing = offered.count <= Stream.limit
                let step = stream.step(offered, output, flush: finishing ? Z_FINISH : Z_NO_FLUSH)
                offered = UnsafeRawBufferPointer(rebasing: offered[step.consumed...])
                if step.produced > 0 {
                    try sink(UnsafeRawBufferPointer(rebasing: output[..<step.produced]))
                }
                if step.status == Z_STREAM_END { return }
                guard step.status == Z_OK || step.status == Z_BUF_ERROR, step.consumed > 0 || step.produced > 0
                else { throw Failure.invalidData }
            }
        }
    }

    /// Unpacks `data` in memory. Throws `invalidData` for data that is
    /// damaged, truncated or empty; bytes after the stream's end are ignored,
    /// as Apple's decoder ignores them.
    public static func inflate(_ data: Data) throws -> Data {
        var unpacked = Data()
        try inflate(data) { unpacked.append(contentsOf: $0) }
        return unpacked
    }

    /// Unpacks `data`, handing each piece of output to `sink`.
    public static func inflate(
        _ data: Data, maximumBytes: Int64 = .max, sink: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        var offset = data.startIndex
        try inflate(maximumBytes: maximumBytes, reading: { buffer in
            let count = min(buffer.count, data.endIndex - offset)
            buffer.copyBytes(from: data[offset..<offset + count])
            offset += count
            return count
        }, sink: sink)
    }

    /// Unpacks what `read` gives, a chunk at a time, handing each piece of
    /// output to `sink`, and stops reading at the stream's end. Throws
    /// `tooLarge` once the output would pass `maximumBytes`, and
    /// `invalidData` for damaged input or input that ends first.
    public static func inflate(
        maximumBytes: Int64 = .max,
        reading read: (UnsafeMutableRawBufferPointer) throws -> Int,
        sink: (UnsafeRawBufferPointer) throws -> Void
    ) throws {
        let stream = try Stream(deflating: false)
        let input = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 1)
        defer { input.deallocate() }
        let output = UnsafeMutableRawBufferPointer.allocate(byteCount: chunkSize, alignment: 1)
        defer { output.deallocate() }
        var produced: Int64 = 0
        while true {
            let count = try read(input)
            // A truncated module must not pass as a short one.
            guard count > 0 else { throw Failure.invalidData }
            var offered = UnsafeRawBufferPointer(rebasing: input[..<count])
            while true {
                let step = stream.step(offered, output, flush: Z_NO_FLUSH)
                offered = UnsafeRawBufferPointer(rebasing: offered[step.consumed...])
                if step.produced > 0 {
                    produced += Int64(step.produced)
                    guard produced <= maximumBytes else { throw Failure.tooLarge }
                    try sink(UnsafeRawBufferPointer(rebasing: output[..<step.produced]))
                }
                if step.status == Z_STREAM_END { return }
                guard step.status == Z_OK || step.status == Z_BUF_ERROR,
                      step.consumed > 0 || step.produced > 0 || offered.isEmpty
                else { throw Failure.invalidData }
                if offered.isEmpty, step.produced < output.count { break }
            }
        }
    }

    /// The first `count` unpacked bytes, or all of them if the stream holds
    /// fewer, without unpacking the rest. `data` is taken as all there is:
    /// if it ends before `count` bytes and before the stream does, throws
    /// `invalidData`. From a stream cut short it may give bytes Apple's
    /// decoder refuses, as Apple's will not decode the last symbol before a
    /// cut; they are the stream's true bytes, and for a SWORD block, which
    /// asks for its whole declared size, they are all of them.
    public static func inflatePrefix(_ data: Data, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        let stream = try Stream(deflating: false)
        var prefix = Data(count: count)
        let filled = try prefix.withUnsafeMutableBytes { output in
            try data.withUnsafeBytes { input in
                var offered = input
                var filled = 0
                while filled < count {
                    let step = stream.step(offered, UnsafeMutableRawBufferPointer(rebasing: output[filled...]), flush: Z_NO_FLUSH)
                    offered = UnsafeRawBufferPointer(rebasing: offered[step.consumed...])
                    filled += step.produced
                    if step.status == Z_STREAM_END { break }
                    guard step.status == Z_OK, step.consumed > 0 || step.produced > 0 else {
                        throw Failure.invalidData
                    }
                }
                return filled
            }
        }
        return prefix.prefix(filled)
    }

    /// As much of the unpacked start as `data`, which may be only the start
    /// of a packed body, yields, up to `count` bytes. Never throws: input
    /// that is short or stops making sense gives a shorter start. From a
    /// cut stream it may give more than Apple's decoder, which holds back
    /// the last bytes it has decoded; from a whole one, the same.
    public static func inflateStart(_ data: Data, upTo count: Int) -> Data {
        guard count > 0, !data.isEmpty, let stream = try? Stream(deflating: false) else { return Data() }
        var start = Data(count: count)
        let filled = start.withUnsafeMutableBytes { output in
            data.withUnsafeBytes { input in
                var offered = input
                var filled = 0
                while filled < count {
                    let step = stream.step(offered, UnsafeMutableRawBufferPointer(rebasing: output[filled...]), flush: Z_NO_FLUSH)
                    offered = UnsafeRawBufferPointer(rebasing: offered[step.consumed...])
                    filled += step.produced
                    guard step.status == Z_OK, step.produced > 0 else { break }
                }
                return filled
            }
        }
        return start.prefix(filled)
    }

    /// One zlib stream, at a fixed address: zlib keeps a pointer back to it
    /// and refuses a stream that has moved.
    private final class Stream {
        private let stream: UnsafeMutablePointer<z_stream>
        private let deflating: Bool
        private let started: Bool

        /// The most zlib takes or fills in one call. Clamped, as
        /// `Int(UInt32.max)` traps where `Int` is 32 bits.
        static let limit = Int(clamping: UInt32.max)

        /// A stream that packs at Apple's settings, or one that unpacks.
        init(deflating: Bool) throws {
            stream = .allocate(capacity: 1)
            stream.initialize(to: z_stream())
            self.deflating = deflating
            let size = Int32(MemoryLayout<z_stream>.size)
            started = deflating
                ? z_deflateInit2_(stream, LampDeflate.level, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, size) == Z_OK
                : z_inflateInit2_(stream, -MAX_WBITS, ZLIB_VERSION, size) == Z_OK
            guard started else { throw Failure.invalidData }
        }

        deinit {
            if started {
                _ = deflating ? z_deflateEnd(stream) : z_inflateEnd(stream)
            }
            stream.deinitialize(count: 1)
            stream.deallocate()
        }

        /// One call into zlib, offering `input` and filling `output`: zlib's
        /// status, and how much of each it used.
        func step(
            _ input: UnsafeRawBufferPointer, _ output: UnsafeMutableRawBufferPointer, flush: Int32
        ) -> (status: Int32, consumed: Int, produced: Int) {
            let offered = min(input.count, Self.limit)
            let room = min(output.count, Self.limit)
            stream.pointee.next_in = UnsafeMutablePointer(mutating: input.baseAddress?.assumingMemoryBound(to: UInt8.self))
            stream.pointee.avail_in = UInt32(offered)
            stream.pointee.next_out = output.baseAddress?.assumingMemoryBound(to: UInt8.self)
            stream.pointee.avail_out = UInt32(room)
            let status = deflating ? z_deflate(stream, flush) : z_inflate(stream, flush)
            let step = (status, offered - Int(stream.pointee.avail_in), room - Int(stream.pointee.avail_out))
            stream.pointee.next_in = nil
            stream.pointee.next_out = nil
            return step
        }
    }
}
