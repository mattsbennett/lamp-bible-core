/// The reflected CRC-32 used by zip.
struct LampCRC32 {
    private static let table: [UInt32] = (0..<256).map { byte in
        var word = UInt32(byte)
        for _ in 0..<8 {
            word = (word >> 1) ^ (word & 1 == 0 ? 0 : 0xEDB8_8320)
        }
        return word
    }

    private var state = UInt32.max
    var value: UInt32 { ~state }

    mutating func update(_ bytes: UnsafeRawBufferPointer) {
        guard let input = bytes.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
        var word = state
        Self.table.withUnsafeBufferPointer { buffer in
            // The UInt8 index always fits the 256-entry table.
            let table = buffer.baseAddress!
            for i in 0..<bytes.count {
                let index = UInt8(truncatingIfNeeded: word) ^ input[i]
                word = table[Int(index)] ^ (word >> 8)
            }
        }
        state = word
    }
}
