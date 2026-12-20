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
        var word = state
        for byte in bytes {
            let index = UInt8(truncatingIfNeeded: word) ^ byte
            word = Self.table[Int(index)] ^ (word >> 8)
        }
        state = word
    }
}
