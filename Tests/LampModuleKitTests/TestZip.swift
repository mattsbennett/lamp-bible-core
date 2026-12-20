import Foundation
import LampModuleKit

/// CRCs are left at zero. For a valid bundle member use an empty body.
func makeZip(
    _ entries: [(path: String, data: Data, deflate: Bool)],
    firstExtra: Data = Data(), firstComment: Data = Data()
) -> Data {
    var archive = Data()
    var directory = Data()
    func append16(_ value: Int, to data: inout Data) {
        data.append(contentsOf: [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)])
    }
    func append32(_ value: Int, to data: inout Data) {
        append16(value & 0xFFFF, to: &data)
        append16(value >> 16 & 0xFFFF, to: &data)
    }
    for entry in entries {
        let stored = entry.deflate ? (try! LampZlib.compress(entry.data)) as Data : entry.data
        let name = Data(entry.path.utf8)
        let offset = archive.count
        let extra = offset == 0 ? firstExtra : Data()
        let comment = offset == 0 ? firstComment : Data()
        append32(0x0403_4B50, to: &archive)
        append16(entry.deflate ? 20 : 10, to: &archive)
        append16(0x0800, to: &archive)
        append16(entry.deflate ? 8 : 0, to: &archive)
        append32(0x0021_0000, to: &archive)
        append32(0, to: &archive)
        append32(stored.count, to: &archive)
        append32(entry.data.count, to: &archive)
        append16(name.count, to: &archive)
        append16(extra.count, to: &archive)
        archive.append(name)
        archive.append(extra)
        archive.append(stored)

        append32(0x0201_4B50, to: &directory)
        append16(20, to: &directory)
        append16(entry.deflate ? 20 : 10, to: &directory)
        append16(0x0800, to: &directory)
        append16(entry.deflate ? 8 : 0, to: &directory)
        append32(0x0021_0000, to: &directory)
        append32(0, to: &directory)
        append32(stored.count, to: &directory)
        append32(entry.data.count, to: &directory)
        append16(name.count, to: &directory)
        append16(extra.count, to: &directory)
        append16(comment.count, to: &directory)
        append16(0, to: &directory)
        append16(0, to: &directory)
        append32(0, to: &directory)
        append32(offset, to: &directory)
        directory.append(name)
        directory.append(extra)
        directory.append(comment)
    }
    let directoryOffset = archive.count
    archive.append(directory)
    append32(0x0605_4B50, to: &archive)
    append16(0, to: &archive)
    append16(0, to: &archive)
    append16(entries.count, to: &archive)
    append16(entries.count, to: &archive)
    append32(directory.count, to: &archive)
    append32(directoryOffset, to: &archive)
    append16(0, to: &archive)
    return archive
}
