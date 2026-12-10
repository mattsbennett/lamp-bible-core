import Foundation

/// A picture's pixel size read from its file's header, for where there is no
/// ImageIO, and the answer ImageIO gives: the size as stored, before any
/// turn its metadata asks for; a HEIF's after its clean-aperture crop; a
/// GIF's canvas. The Mac's tests hold it to ImageIO's answers, file by
/// file.
///
/// It reads the formats a writing's pictures may be in
/// (`LampWritingImport.imageExtensions`): PNG, JPEG, GIF, HEIF, WebP, TIFF
/// (BigTIFF too) and BMP. Anything else, or a header it cannot follow, has
/// no size, as a file ImageIO cannot read has none. Every byte it reads is
/// checked against the bytes there are, and every offset against overflow,
/// so a malformed file has no size rather than stopping the import.
///
/// For a file ImageIO reads, it gives ImageIO's size or none, never
/// another. A malformed file ImageIO finds no picture in may still have a
/// size here, as one whose `ipma` table is cut short or whose clean
/// aperture lies outside its picture: no Apple device shows that picture,
/// and its size is only a hint.
///
/// A HEIF has a size here only where which picture ImageIO reports cannot
/// be in doubt: one shown picture, no essential property this does not
/// know, and no turn or mirror before its crop. Matching ImageIO's choice
/// among several pictures, feature by feature (alternative groups,
/// essential properties it skips a picture for, a malformed first picture
/// it passes over), did not converge in six rounds of review, so a HEIF
/// that needs that choice has no size. Where it gives no size for a file
/// ImageIO reads:
/// - a HEIF whose `meta` box is larger than 16 MB, which it does not read;
/// - a HEIF holding a picture sequence (`moov`), whose track ImageIO
///   reports first;
/// - a JPEG with more than 1 MB of fill bytes in all, or more than 4,096
///   segments before its frame;
/// - a HEIF with more than one shown picture, as a collection, a burst or
///   alternative renditions; one whose picture has an essential property
///   not in `knownProperties`, or a turn or mirror before its crop; one
///   with a shown item of a type neither in `imageTypes` nor known never
///   to be the picture (`neverShownTypes`); one whose picture has a short
///   or second `ispe` or `clap`, or two rows in one `ipma`;
/// - a GIF whose first frame is not its canvas exactly, or with more than
///   65,536 extension sub-blocks before it;
/// - a HEIF with any box in `meta` it cannot follow to its end, or with
///   more than 1,024 boxes at its top level: a structure read in part
///   could name another picture as the first; an `iinf` listing fewer
///   entries than it declares.
/// Which HEIF picture ImageIO reports first is learnt from ImageIO, one
/// fixture at a time (`PictureFixtures`), not from a specification of it.
enum LampPictureHeader {
    static func size(ofFileAt url: URL) -> (width: Int, height: Int)? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        let reader = Reader(file: file)
        guard let head = reader.bytes(at: 0, count: 64), head.count >= 12 else { return nil }
        let size: (width: Int, height: Int)?
        if head.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) {
            size = png(head)
        } else if head.starts(with: [0xFF, 0xD8]) {
            size = jpeg(reader)
        } else if head.starts(with: Array("GIF87a".utf8)) || head.starts(with: Array("GIF89a".utf8)) {
            size = gif(reader, head)
        } else if head.starts(with: Array("RIFF".utf8)), Array(head[8..<12]) == Array("WEBP".utf8) {
            size = webp(head)
        } else if head.starts(with: [0x49, 0x49, 0x2A, 0x00]) || head.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) {
            size = tiff(reader, littleEndian: head[0] == 0x49)
        } else if head.starts(with: [0x49, 0x49, 0x2B, 0x00]) || head.starts(with: [0x4D, 0x4D, 0x00, 0x2B]) {
            size = bigTIFF(reader, littleEndian: head[0] == 0x49)
        } else if head.starts(with: Array("BM".utf8)) {
            size = bmp(head)
        } else if Array(head[4..<8]) == Array("ftyp".utf8) {
            size = heif(reader)
        } else {
            size = nil
        }
        guard let size, size.width > 0, size.height > 0 else { return nil }
        return size
    }

    // MARK: - Formats

    /// The `IHDR` chunk, which must come first, but for the `CgBI` chunk
    /// Xcode puts before it in a PNG it optimizes for iOS.
    private static func png(_ head: [UInt8]) -> (width: Int, height: Int)? {
        var chunk = 8
        if head.count >= 16, Array(head[12..<16]) == Array("CgBI".utf8) {
            let length = Int(head.be32(8))
            guard length <= 16 else { return nil }
            chunk += 12 + length
        }
        guard head.count >= chunk + 16, Array(head[(chunk + 4)..<(chunk + 8)]) == Array("IHDR".utf8) else { return nil }
        return (Int(head.be32(chunk + 8)), Int(head.be32(chunk + 12)))
    }

    /// The first start-of-frame segment, walked to by each segment's length,
    /// so a thumbnail inside an `APP1` is stepped over whole.
    private static func jpeg(_ reader: Reader) -> (width: Int, height: Int)? {
        var offset: UInt64 = 2
        // Fill bytes to step over, over the whole file.
        var fill = 1 << 20
        var segments = 0
        while true {
            guard let marker = reader.exactly(at: offset, count: 2), marker[0] == 0xFF else { return nil }
            if marker[1] == 0xFF {
                // Fill, which may run long: stepped over a block at a time,
                // and not counted as a segment. Each run spends at least a
                // byte of the budget, so the runs are bounded too.
                guard let next = afterFill(reader, from: offset + 1, budget: &fill) else { return nil }
                offset = next
                continue
            }
            segments += 1
            guard segments <= 4096 else { return nil }
            switch marker[1] {
            case 0x01, 0xD0...0xD7:
                offset += 2
                continue
            case 0xD9, 0xDA:
                // The end, or the image data, before any frame.
                return nil
            default:
                break
            }
            guard let field = reader.exactly(at: offset + 2, count: 2) else { return nil }
            let length = field.be16(0)
            guard length >= 2 else { return nil }
            if isStartOfFrame(marker[1]) {
                guard let frame = reader.exactly(at: offset + 4, count: 5) else { return nil }
                return (Int(frame.be16(3)), Int(frame.be16(1)))
            }
            offset += 2 + UInt64(length)
        }
    }

    /// The canvas, where the first frame covers it exactly. ImageIO reports
    /// a lone frame in the canvas's corner that is smaller than it each way
    /// at the frame's size, and the canvas otherwise; rather than follow
    /// that, a GIF whose first frame is not its canvas has no size. The
    /// extensions before the frame are stepped over sub-block by sub-block,
    /// up to 65,536 of them.
    private static func gif(_ reader: Reader, _ head: [UInt8]) -> (width: Int, height: Int)? {
        let width = Int(head.le16(6)), height = Int(head.le16(8))
        let flags = head.byte(10)
        var offset: UInt64 = 13
        if flags & 0x80 != 0 { offset += 3 << (UInt64(flags & 7) + 1) }
        var subBlocks = 1 << 16
        while true {
            guard let introducer = reader.exactly(at: offset, count: 1) else { return nil }
            switch introducer[0] {
            case 0x2C:
                guard let frame = reader.exactly(at: offset + 1, count: 8) else { return nil }
                let covers = frame.le16(0) == 0 && frame.le16(2) == 0
                    && Int(frame.le16(4)) == width && Int(frame.le16(6)) == height
                return covers ? (width, height) : nil
            case 0x21:
                // The introducer, the label, then sub-blocks to an empty one.
                offset += 2
                while true {
                    subBlocks -= 1
                    guard subBlocks >= 0, let length = reader.exactly(at: offset, count: 1) else { return nil }
                    offset += 1 + UInt64(length[0])
                    if length[0] == 0 { break }
                }
            default:
                return nil
            }
        }
    }

    /// The offset of the last `0xFF` of a run of fill bytes starting at
    /// `start`, which comes before the marker's own byte, each fill byte
    /// spent from `budget`; nil once it is spent, or at the end of the file.
    /// A run costs at least one, so the reads stay bounded however short
    /// the runs.
    private static func afterFill(_ reader: Reader, from start: UInt64, budget: inout Int) -> UInt64? {
        var at = start
        while true {
            // A byte beyond what may be spent, to see the marker that ends
            // a run of exactly the budget.
            let wanted = min(4096, budget) + 1
            guard let block = reader.bytes(at: at, count: wanted), !block.isEmpty else { return nil }
            if let marker = block.firstIndex(where: { $0 != 0xFF }) {
                guard marker <= budget else { return nil }
                budget -= max(marker, 1)
                return at + UInt64(marker) - 1
            }
            guard block.count == wanted, budget > 0 else { return nil }
            budget -= wanted - 1
            at += UInt64(wanted - 1)
        }
    }

    /// `SOF0` to `SOF15`, less `DHT` (C4), `JPG` (C8) and `DAC` (CC), which
    /// share the range.
    private static func isStartOfFrame(_ marker: UInt8) -> Bool {
        (0xC0...0xCF).contains(marker) && ![0xC4, 0xC8, 0xCC].contains(marker)
    }

    /// The first chunk: lossy (`VP8 `), lossless (`VP8L`) or extended
    /// (`VP8X`), whose canvas is the picture's size.
    /// Each is read only as far as its size ends, as a lossless picture
    /// may be shorter than 30 bytes in all.
    private static func webp(_ head: [UInt8]) -> (width: Int, height: Int)? {
        guard head.count >= 16 else { return nil }
        switch String(decoding: head[12..<16], as: UTF8.self) {
        case "VP8 ":
            guard head.count >= 30, Array(head[23..<26]) == [0x9D, 0x01, 0x2A] else { return nil }
            return (Int(head.le16(26) & 0x3FFF), Int(head.le16(28) & 0x3FFF))
        case "VP8L":
            guard head.count >= 25, head[20] == 0x2F else { return nil }
            let bits = head.le32(21)
            return (Int(bits & 0x3FFF) + 1, Int((bits >> 14) & 0x3FFF) + 1)
        case "VP8X":
            guard head.count >= 30 else { return nil }
            return (Int(head.le24(24)) + 1, Int(head.le24(27)) + 1)
        default:
            return nil
        }
    }

    /// The first directory's `ImageWidth` (256) and `ImageLength` (257).
    private static func tiff(_ reader: Reader, littleEndian: Bool) -> (width: Int, height: Int)? {
        guard let head = reader.exactly(at: 4, count: 4) else { return nil }
        let directory = UInt64(littleEndian ? head.le32(0) : head.be32(0))
        guard let countField = reader.exactly(at: directory, count: 2) else { return nil }
        let count = Int(littleEndian ? countField.le16(0) : countField.be16(0))
        guard count > 0, count <= 4096, let entries = reader.exactly(at: directory + 2, count: count * 12) else {
            return nil
        }
        var width: Int?
        var height: Int?
        for index in 0..<count {
            let at = index * 12
            let tag = littleEndian ? entries.le16(at) : entries.be16(at)
            guard tag == 256 || tag == 257 else { continue }
            let value: Int
            switch littleEndian ? entries.le16(at + 2) : entries.be16(at + 2) {
            case 3: value = Int(littleEndian ? entries.le16(at + 8) : entries.be16(at + 8))
            case 4: value = Int(littleEndian ? entries.le32(at + 8) : entries.be32(at + 8))
            default: return nil
            }
            if tag == 256 { width = value } else { height = value }
        }
        guard let width, let height else { return nil }
        return (width, height)
    }

    /// The same of a BigTIFF, whose offsets and counts are 64-bit and whose
    /// entries are 20 bytes.
    private static func bigTIFF(_ reader: Reader, littleEndian: Bool) -> (width: Int, height: Int)? {
        guard let head = reader.exactly(at: 4, count: 12),
              (littleEndian ? head.le16(0) : head.be16(0)) == 8 else { return nil }
        let directory = littleEndian ? head.le64(4) : head.be64(4)
        guard let countField = reader.exactly(at: directory, count: 8) else { return nil }
        let count = littleEndian ? countField.le64(0) : countField.be64(0)
        guard count > 0, count <= 4096, directory <= UInt64.max - 8,
              let entries = reader.exactly(at: directory + 8, count: Int(count) * 20) else { return nil }
        var width: Int?
        var height: Int?
        for index in 0..<Int(count) {
            let at = index * 20
            let tag = littleEndian ? entries.le16(at) : entries.be16(at)
            guard tag == 256 || tag == 257 else { continue }
            let value: UInt64
            switch littleEndian ? entries.le16(at + 2) : entries.be16(at + 2) {
            case 3: value = UInt64(littleEndian ? entries.le16(at + 12) : entries.be16(at + 12))
            case 4: value = UInt64(littleEndian ? entries.le32(at + 12) : entries.be32(at + 12))
            case 16: value = littleEndian ? entries.le64(at + 12) : entries.be64(at + 12)
            default: return nil
            }
            guard value <= UInt64(Int32.max) else { return nil }
            if tag == 256 { width = Int(value) } else { height = Int(value) }
        }
        guard let width, let height else { return nil }
        return (width, height)
    }

    /// `BITMAPCOREHEADER`'s 16-bit size, or a later header's 32-bit one
    /// (OS/2's of 16 bytes or more, Windows' of 40 or more), whose height is
    /// negative for rows stored top down.
    private static func bmp(_ head: [UInt8]) -> (width: Int, height: Int)? {
        guard head.count >= 26 else { return nil }
        let header = head.le32(14)
        if header == 12 { return (Int(head.le16(18)), Int(head.le16(20))) }
        guard header >= 16 else { return nil }
        let width = Int(Int32(bitPattern: head.le32(18)))
        let height = Int(Int32(bitPattern: head.le32(22)))
        return (width, abs(height))
    }

    /// The size of the image ImageIO reports first: its `ispe` property,
    /// cut to its `clap` where it has one, rounded as ImageIO rounds it.
    /// Its `irot` and `imir` are not applied, as ImageIO applies neither to
    /// the size it reports.
    private static func heif(_ reader: Reader) -> (width: Int, height: Int)? {
        // ImageIO reports a picture sequence's track before its still
        // pictures, and the track is not read here: no size, never the
        // still's. Found by Codex.
        guard let top = topLevel(in: reader), !top.sequence, let meta = top.meta, meta.count >= 4 else { return nil }
        guard let children = boxes(in: meta, from: 4, to: meta.count),
              let iinf = children.first(where: { $0.type == "iinf" }),
              let iprp = children.first(where: { $0.type == "iprp" }),
              let item = onlyShownImage(in: meta, iinf: iinf.body, iref: children.first(where: { $0.type == "iref" })?.body)
        else { return nil }
        guard let properties = boxes(in: meta, from: iprp.body.lowerBound, to: iprp.body.upperBound),
              let ipco = properties.first(where: { $0.type == "ipco" }),
              let held = boxes(in: meta, from: ipco.body.lowerBound, to: ipco.body.upperBound) else { return nil }
        // A file may spread its associations over more than one `ipma`.
        var associated: [(index: Int, essential: Bool)] = []
        for ipma in properties where ipma.type == "ipma" {
            guard let indices = associations(of: item, in: meta, ipma: ipma.body) else { return nil }
            associated += indices
        }
        var size: (width: Int, height: Int)?
        var crop: (width: Int, height: Int)?
        var transformed = false
        for (index, essential) in associated {
            guard index >= 1 && index <= held.count else {
                // Index 0 is "no property"; past the list is a broken table.
                if index == 0 && !essential { continue }
                return nil
            }
            let property = held[index - 1]
            let at = property.body.lowerBound
            // ImageIO passes over a picture with an essential property it
            // cannot apply; which it would show instead is not followed.
            if essential && !knownProperties.contains(property.type) { return nil }
            switch property.type {
            case "irot", "imir":
                transformed = true
            case "clap" where transformed:
                // A crop after a turn is in the turned picture's terms.
                return nil
            case "ispe":
                // Short or a second: ImageIO's reading of either is not
                // followed.
                guard property.body.count >= 12, size == nil else { return nil }
                size = (Int(meta.be32(at + 4)), Int(meta.be32(at + 8)))
            case "clap":
                // Shorter than its eight numbers, ImageIO passes over it
                // where it is not essential; that is not followed either.
                guard property.body.count >= 32, crop == nil,
                      let width = rounded(meta.be32(at), over: meta.be32(at + 4)),
                      let height = rounded(meta.be32(at + 8), over: meta.be32(at + 12)) else { return nil }
                crop = (width, height)
            default:
                break
            }
        }
        guard let size else { return nil }
        return crop ?? size
    }

    /// `numerator / denominator` to the nearest whole number, a half up, as
    /// ImageIO rounds a clean aperture of 73/2 to 37 and of 70/3 to 23.
    private static func rounded(_ numerator: UInt32, over denominator: UInt32) -> Int? {
        guard denominator > 0 else { return nil }
        return Int((2 * UInt64(numerator) + UInt64(denominator)) / (2 * UInt64(denominator)))
    }

    /// The properties whose meaning for the size is known: those it reads
    /// (`ispe`, `clap`), the transforms after a crop that ImageIO does not
    /// apply to it (`irot`, `imir`), and those that leave the size alone.
    private static let knownProperties: Set<String> = [
        "ispe", "clap", "irot", "imir", "colr", "pixi", "hvcC", "av1C", "vvcC", "clli", "mdcv", "cclv",
        "amve", "auxC", "rloc", "lsel", "a1op", "a1lx", "jpgC", "j2kH",
    ]

    /// The item types that are pictures.
    private static let imageTypes: Set<String> = ["hvc1", "av01", "grid", "iovl", "iden", "jpeg", "j2k1", "vvc1", "unci"]

    /// The item types that are never the picture ImageIO reports: metadata,
    /// and a gain map (`tmap`), the HDR alternative an iPhone photo carries
    /// beside its grid, which ImageIO passes over whichever its item ID.
    /// Any other shown item not in `imageTypes` may be one ImageIO reports
    /// (it does an `avc1`), so it leaves the file with no size.
    private static let neverShownTypes: Set<String> = ["Exif", "mime", "uri ", "tmap"]

    /// The one shown picture: not hidden, and not a thumbnail or auxiliary
    /// image of another (`thmb`, `auxl`), nor of a type never shown, of the
    /// entries `iinf` declares. nil where there is more than one, as ImageIO's choice among them is
    /// not followed: it reports the lowest item ID in a plain collection,
    /// but not in an alternative group, nor past a picture it skips; and a
    /// grid's tile not marked hidden is one of them.
    private static func onlyShownImage(in bytes: [UInt8], iinf: Range<Int>, iref: Range<Int>?) -> UInt32? {
        var unshown = Set<UInt32>()
        if let iref {
            guard iref.count >= 4 else { return nil }
            let wide = bytes.byte(iref.lowerBound) >= 1
            guard let references = boxes(in: bytes, from: iref.lowerBound + 4, to: iref.upperBound) else { return nil }
            for reference in references {
                let at = reference.body.lowerBound
                let idSize = wide ? 4 : 2
                guard reference.body.count >= idSize + 2 else { return nil }
                let from = wide ? bytes.be32(at) : UInt32(bytes.be16(at))
                let count = Int(bytes.be16(at + idSize))
                guard reference.body.count == idSize + 2 + count * idSize else { return nil }
                if reference.type == "thmb" || reference.type == "auxl" { unshown.insert(from) }
            }
        }
        guard iinf.count >= 6 else { return nil }
        var shown: [UInt32] = []
        let wideCount = bytes.byte(iinf.lowerBound) != 0
        let declared = wideCount ? Int(bytes.be32(iinf.lowerBound + 4)) : Int(bytes.be16(iinf.lowerBound + 4))
        let start = iinf.lowerBound + (wideCount ? 8 : 6)
        // Only the entries it declares, as ImageIO reads only those.
        guard let entries = boxes(in: bytes, from: start, to: iinf.upperBound), entries.count >= declared else {
            return nil
        }
        for entry in entries.prefix(declared) where entry.type == "infe" {
            let at = entry.body.lowerBound
            // An entry before version 2 names no type, so whether it is a
            // picture cannot be told.
            let version = bytes.byte(at)
            guard version >= 2 else { return nil }
            let hidden = bytes.byte(at + 3) & 1 == 1
            let id = version == 2 ? UInt32(bytes.be16(at + 4)) : bytes.be32(at + 4)
            let typeAt = at + (version == 2 ? 8 : 10)
            guard typeAt + 4 <= entry.body.upperBound else { return nil }
            let type = String(decoding: bytes[typeAt..<(typeAt + 4)], as: UTF8.self)
            if !hidden, !unshown.contains(id), !neverShownTypes.contains(type) {
                guard imageTypes.contains(type) else { return nil }
                shown.append(id)
            }
        }
        return shown.count == 1 ? shown[0] : nil
    }

    /// The property indices, counted from 1, that an `ipma` associates
    /// with `item`, in its order, each with whether it is essential: none
    /// where it names no such item, nil where it cannot be read.
    private static func associations(of item: UInt32, in bytes: [UInt8], ipma: Range<Int>) -> [(index: Int, essential: Bool)]? {
        guard ipma.count >= 8 else { return nil }
        let version = bytes.byte(ipma.lowerBound)
        let wide = bytes.byte(ipma.lowerBound + 3) & 1 == 1
        var at = ipma.lowerBound + 4
        let entries = bytes.be32(at)
        at += 4
        guard entries <= 1 << 16 else { return nil }
        var found: [(index: Int, essential: Bool)]?
        for _ in 0..<entries {
            let idSize = version < 1 ? 2 : 4
            guard at + idSize + 1 <= ipma.upperBound else { return nil }
            let id = version < 1 ? UInt32(bytes.be16(at)) : bytes.be32(at)
            at += idSize
            let count = Int(bytes.byte(at))
            at += 1
            let width = wide ? 2 : 1
            guard at + count * width <= ipma.upperBound else { return nil }
            let indices = (0..<count).map { step -> (index: Int, essential: Bool) in
                let position = at + step * width
                return wide
                    ? (Int(bytes.be16(position) & 0x7FFF), bytes.byte(position) & 0x80 != 0)
                    : (Int(bytes.byte(position) & 0x7F), bytes.byte(position) & 0x80 != 0)
            }
            at += count * width
            if id == item {
                // A second row for the item: ImageIO reads both, which is
                // not followed. Found by Codex.
                guard found == nil else { return nil }
                found = indices
            }
        }
        return found ?? []
    }

    /// The body of the file's first top-level `meta` box, read whole if it
    /// is no larger than 16 MB, and whether the file holds a picture
    /// sequence (`moov`) as well. nil where a box's size cannot be followed.
    private static func topLevel(in reader: Reader) -> (meta: [UInt8]?, sequence: Bool)? {
        var meta: [UInt8]?
        var sequence = false
        var offset: UInt64 = 0
        for count in 0..<1024 {
            guard offset <= UInt64.max - 16 else { return nil }
            // The end of the file is the end of its boxes.
            guard let header = reader.exactly(at: offset, count: 8) else { break }
            var size = UInt64(header.be32(0))
            var headerSize: UInt64 = 8
            if size == 1 {
                guard let large = reader.exactly(at: offset + 8, count: 8) else { return nil }
                size = (UInt64(large.be32(0)) << 32) | UInt64(large.be32(4))
                headerSize = 16
            }
            let name = String(decoding: header[4..<8], as: UTF8.self)
            if name == "moov" { sequence = true }
            if name == "meta", meta == nil {
                if size == 0 {
                    // To the end of the file: read whole, or not at all.
                    guard let body = reader.bytes(at: offset + headerSize, count: (16 << 20) + 1),
                          body.count <= 16 << 20 else { return nil }
                    meta = body
                } else {
                    guard size >= headerSize, size - headerSize <= 16 << 20,
                          let body = reader.exactly(at: offset + headerSize, count: Int(size - headerSize))
                    else { return nil }
                    meta = body
                }
            }
            // A box of size 0 runs to the end of the file, so it is the last.
            if size == 0 { break }
            guard size >= headerSize else { return nil }
            let (next, overflow) = offset.addingReportingOverflow(size)
            guard !overflow else { return nil }
            offset = next
            // More boxes than are read, before the end of the file: one not
            // reached could be a sequence.
            if count == 1023, reader.exactly(at: offset, count: 1) != nil { return nil }
        }
        return (meta, sequence)
    }

    /// The boxes laid end to end in `bytes[start..<end]`, each by its type
    /// and the range of its body.
    /// nil unless the boxes fill the range exactly: one cut short, or bytes
    /// left over, is a structure read in part.
    private static func boxes(in bytes: [UInt8], from start: Int, to end: Int) -> [(type: String, body: Range<Int>)]? {
        guard start <= end, end <= bytes.count else { return nil }
        var found: [(type: String, body: Range<Int>)] = []
        var at = start
        while at < end {
            guard at + 8 <= end else { return nil }
            var size = Int(bytes.be32(at))
            var header = 8
            if size == 1 {
                guard at + 16 <= end else { return nil }
                let large = (UInt64(bytes.be32(at + 8)) << 32) | UInt64(bytes.be32(at + 12))
                guard large <= UInt64(end - at) else { return nil }
                size = Int(large)
                header = 16
            } else if size == 0 {
                size = end - at
            }
            guard size >= header, at + size <= end else { return nil }
            found.append((String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self), (at + header)..<(at + size)))
            at += size
        }
        return found
    }

    // MARK: - Reading

    /// A file read at offsets, as far as it goes.
    private struct Reader {
        let file: FileHandle

        /// Up to `count` bytes at `offset`: fewer at the end of the file.
        /// Never past `Int64.max`, where Linux's `FileHandle` traps rather
        /// than failing the seek. Found by the corruption test, on Linux.
        func bytes(at offset: UInt64, count: Int) -> [UInt8]? {
            guard count >= 0, offset <= UInt64(Int64.max), (try? file.seek(toOffset: offset)) != nil,
                  let data = try? file.read(upToCount: count) else { return nil }
            return [UInt8](data)
        }

        /// Exactly `count` bytes at `offset`, or nil.
        func exactly(at offset: UInt64, count: Int) -> [UInt8]? {
            guard let bytes = bytes(at: offset, count: count), bytes.count == count else { return nil }
            return bytes
        }
    }
}

/// Numbers read from bytes, each byte past the end read as 0, so no read
/// can fall outside them: a value that runs off the end reads as 0 or
/// short, which no check above takes for a size.
private extension Array where Element == UInt8 {
    func byte(_ at: Int) -> UInt8 { at >= 0 && at < count ? self[at] : 0 }
    func be16(_ at: Int) -> UInt16 { UInt16(byte(at)) << 8 | UInt16(byte(at + 1)) }
    func be32(_ at: Int) -> UInt32 { UInt32(be16(at)) << 16 | UInt32(be16(at + 2)) }
    func be64(_ at: Int) -> UInt64 { UInt64(be32(at)) << 32 | UInt64(be32(at + 4)) }
    func le16(_ at: Int) -> UInt16 { UInt16(byte(at)) | UInt16(byte(at + 1)) << 8 }
    func le24(_ at: Int) -> UInt32 { UInt32(le16(at)) | UInt32(byte(at + 2)) << 16 }
    func le32(_ at: Int) -> UInt32 { UInt32(le16(at)) | UInt32(le16(at + 2)) << 16 }
    func le64(_ at: Int) -> UInt64 { UInt64(le32(at)) | UInt64(le32(at + 4)) << 32 }
}

/// The MIME type a writing's media is stored with, by its file's extension,
/// for where there is no `UTType`: the type `UTType(filenameExtension:)`
/// prefers on Apple, which the Mac's tests check for every extension a
/// writing's media may have. A reference carries it, and syncs, so the two
/// must not differ.
enum LampMediaMIMEType {
    /// nil for an extension `UTType` gives no MIME type, as it gives none
    /// for `caf`.
    static func of(extension pathExtension: String) -> String? {
        table[pathExtension.lowercased()]
    }

    static let table: [String: String] = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif",
        "heic": "image/heic", "heif": "image/heif", "webp": "image/webp", "tif": "image/tiff",
        "tiff": "image/tiff", "bmp": "image/bmp",
        "m4a": "audio/x-m4a", "mp3": "audio/mpeg", "wav": "audio/vnd.wave", "aac": "audio/aac",
        "aif": "audio/aiff", "aiff": "audio/aiff", "flac": "audio/flac",
    ]
}
