import Foundation
#if canImport(ImageIO)
import ImageIO
#endif
import Testing
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
@testable import LampCore

/// A picture's size from its header, and a media file's MIME type from its
/// extension, as ImageIO and `UTType` give them on Apple.
struct LampPictureHeaderTests {
    private func written(_ data: Data, as name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-picture-header-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Every format a writing's picture may be in has a fixture: the
    /// extensions not listed are other names for one that is.
    @Test func everyPictureFormatHasAFixture() {
        let named = Set(PictureFixtures.all.map(\.pathExtension))
        #expect(LampWritingImport.imageExtensions.subtracting(["jpeg", "tif", "heif"]) == named)
    }

    /// Each fixture reads at the size ImageIO reported for it.
    @Test func eachPictureReadsAtItsSize() throws {
        for fixture in PictureFixtures.all {
            let url = try written(fixture.data, as: fixture.name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            let size = LampPictureHeader.size(ofFileAt: url)
            #expect(size?.width == fixture.width && size?.height == fixture.height, "\(fixture.name): \(String(describing: size))")
        }
    }

    /// A JPEG may put any number of fill bytes before a marker, and its size
    /// is still read: here 10,000 before its first segment.
    @Test func aJPEGsFillIsSteppedOver() throws {
        let jpeg = try #require(PictureFixtures.all.first { $0.name == "p.jpg" }).data
        let filled = jpeg.prefix(2) + Data(repeating: 0xFF, count: 10_000) + jpeg.dropFirst(2)
        let url = try written(filled, as: "filled.jpg")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let size = LampPictureHeader.size(ofFileAt: url)
        #expect(size?.width == 37 && size?.height == 23)
        #if canImport(ImageIO)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 37)
        #endif
    }

    /// A HEIF whose size the reader would not report as ImageIO does has
    /// none: one with a picture sequence beside its still, and one whose
    /// `meta` runs to the end of the file past 16 MB, which is not read in
    /// part. Found by Codex.
    @Test func aHEIFItWouldMisreadHasNoSize() throws {
        let heic = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p.heic" }).data)
        let sequence = heic + [0, 0, 0, 8] + Array("moov".utf8)
        // p.heic's own meta, sized to run to the end, with 16 MB of padding
        // after its boxes.
        var at = 0
        var metaBody: [UInt8] = []
        while at + 8 <= heic.count {
            let size = Int(heic[at]) << 24 | Int(heic[at + 1]) << 16 | Int(heic[at + 2]) << 8 | Int(heic[at + 3])
            if Array(heic[(at + 4)..<(at + 8)]) == Array("meta".utf8) { metaBody = Array(heic[(at + 8)..<(at + size)]) }
            at += max(size, 8)
        }
        try #require(!metaBody.isEmpty)
        let ftyp = Array(heic.prefix(Int(heic[3])))
        let padded = ftyp + [0, 0, 0, 0] + Array("meta".utf8) + metaBody + [UInt8](repeating: 0, count: (16 << 20) + 8)
        let unpadded = ftyp + [0, 0, 0, 0] + Array("meta".utf8) + metaBody
        // The thumbnail pair whose iref, last in a meta that runs to the end,
        // is cut short by a byte: read in part, it would name the thumbnail
        // as the picture. ImageIO finds no picture in it at all.
        // Padded to exactly as many boxes as the scan reads, ending there,
        // a still HEIF is read: ImageIO reads it too. One box more and it
        // is not, as what follows could be a sequence.
        // ftyp, meta and an mdat of 64-bit size.
        let topBoxes = 3
        let free: [UInt8] = [0, 0, 0, 8] + Array("free".utf8)
        let atBound = heic + Array(repeating: free, count: 1_024 - topBoxes).flatMap { $0 }
        let pastBound = atBound + free
        // A sequence after more boxes than the scan reads.
        let farSequence = heic + Array(repeating: [0, 0, 0, 8] + Array("free".utf8), count: 1_100).flatMap { $0 }
            + [0, 0, 0, 8] + Array("moov".utf8)
        let thumbLast = [UInt8](try #require(PictureFixtures.all.first { $0.name == "thumb-last.heic" }).data)
        let cut = Array(thumbLast.dropLast())
        for (name, bytes, expected) in [
            ("sequence.heic", sequence, nil), ("padded.heic", padded, nil), ("unpadded.heic", unpadded, 37),
            ("thumb-last-cut.heic", cut, nil), ("far-sequence.heic", farSequence, nil),
            ("at-bound.heic", atBound, 37), ("past-bound.heic", pastBound, nil),
        ] as [(String, [UInt8], Int?)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(name)")
        }
        #if canImport(ImageIO)
        let url = try written(Data(cut), as: "thumb-last-cut.heic")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 0)
        #endif
    }

    /// The fill a JPEG's size is read past is 1 MB in all, however it is
    /// split between segments: 800 KB in two runs is read, 1.2 MB in two is
    /// not, though each run is under 1 MB. Found by Codex.
    @Test func aJPEGsFillIsBoundedInAll() throws {
        let jpeg = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p.jpg" }).data)
        // After the start marker, then after the first segment.
        let second = 4 + (Int(jpeg[4]) << 8 | Int(jpeg[5]))
        func filled(_ run: Int) -> [UInt8] {
            Array(jpeg[0..<2]) + [UInt8](repeating: 0xFF, count: run) + Array(jpeg[2..<second])
                + [UInt8](repeating: 0xFF, count: run) + Array(jpeg[second...])
        }
        // One run of exactly the budget is read, and one byte more is not.
        let exact = Array(jpeg[0..<2]) + [UInt8](repeating: 0xFF, count: 1 << 20) + Array(jpeg[2...])
        let over = Array(jpeg[0..<2]) + [UInt8](repeating: 0xFF, count: (1 << 20) + 1) + Array(jpeg[2...])
        for (name, bytes, expected) in [("exact.jpg", exact, 37), ("over.jpg", over, nil)] as [(String, [UInt8], Int?)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(name)")
        }
        for (run, expected) in [(400_000, 37), (600_000, nil)] as [(Int, Int?)] {
            let url = try written(Data(filled(run)), as: "fill-\(run).jpg")
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(run)")
        }
        // What is spent is fill bytes, not reads: 1,000 runs of one byte,
        // each before an empty comment, are 1,000 bytes. Found by Codex.
        let comments = Array(repeating: [0xFF, 0xFF, 0xFE, 0x00, 0x02] as [UInt8], count: 1_000).flatMap { $0 }
        let fewer = Array(jpeg[0..<2]) + comments + Array(jpeg[2...])
        let fewerURL = try written(Data(fewer), as: "fewer-runs.jpg")
        defer { try? FileManager.default.removeItem(at: fewerURL.deletingLastPathComponent()) }
        #expect(LampPictureHeader.size(ofFileAt: fewerURL)?.width == 37)
        #if canImport(ImageIO)
        let source = try #require(CGImageSourceCreateWithURL(fewerURL as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 37)
        #endif
    }

    /// A HEIF whose picture has an essential property the reader does not
    /// know, or a turn before its crop, has no size: ImageIO finds no
    /// picture in either. Made from the turned fixture, whose associations
    /// are colr, clli, ispe, pixi, hvcC, clap, irot.
    @Test func aHEIFWithAPropertyItCannotApplyHasNoSize() throws {
        let turned = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p-rotated.heic" }).data)
        func replacing(_ old: [UInt8], with new: [UInt8], in bytes: [UInt8]) throws -> [UInt8] {
            let at = try #require(bytes.indices.first { bytes[$0...].starts(with: old) })
            return Array(bytes[..<at]) + new + Array(bytes[(at + old.count)...])
        }
        // clli renamed to a type nobody knows, and marked essential.
        let unknown = try replacing([0x81, 0x02, 0x03, 0x06, 0x87, 0x84, 0x85], with: [0x81, 0x82, 0x03, 0x06, 0x87, 0x84, 0x85],
                                    in: try replacing(Array("clli".utf8), with: Array("zzzz".utf8), in: turned))
        // irot before clap.
        let turnFirst = try replacing([0x87, 0x84, 0x85], with: [0x87, 0x85, 0x84], in: turned)
        for (name, bytes) in [("unknown-essential.heic", unknown), ("turn-before-crop.heic", turnFirst)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url) == nil, "\(name)")
            #if canImport(ImageIO)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            #expect(CGImageSourceGetCount(source) == 0, "\(name)")
            #endif
        }
    }

    /// A GIF has its canvas's size only where its first frame is the canvas:
    /// a lone frame in the corner smaller than the canvas, which ImageIO
    /// reports at the frame's size, has none. Extensions before the frame
    /// are stepped over, up to 65,536 sub-blocks. Found by Codex.
    @Test func aGIFHasItsCanvasOnlyWhereItsFrameIsTheCanvas() throws {
        let gif = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p-frame.gif" }).data)
        let at = try #require(gif.firstIndex(of: 0x2C))
        let head = Array(gif[..<at]), image = Array(gif[(at + 9)...].dropLast())
        func frame(_ left: UInt8, _ top: UInt8, _ width: UInt8, _ height: UInt8) -> [UInt8] {
            [0x2C, left, 0, top, 0, width, 0, height, 0] + image
        }
        let loop: [UInt8] = [0x21, 0xFF, 0x0B] + Array("NETSCAPE2.0".utf8) + [0x03, 0x01, 0x00, 0x00, 0x00]
        let control: [UInt8] = [0x21, 0xF9, 0x04, 0x00, 0x0A, 0x00, 0x00, 0x00]
        func comment(_ subBlocks: Int) -> [UInt8] {
            [0x21, 0xFE] + Array(repeating: [0x01, 0x41] as [UInt8], count: subBlocks - 1).flatMap { $0 } + [0x00]
        }
        for (name, bytes, expected, imageIO) in [
            ("corner.gif", head + frame(0, 0, 10, 5) + [0x3B], nil, 10),
            ("whole.gif", head + frame(0, 0, 37, 23) + [0x3B], 37, 37),
            ("animated.gif", head + loop + control + frame(0, 0, 37, 23) + control + frame(3, 4, 10, 5) + [0x3B], 37, 37),
            ("at-bound.gif", head + loop + comment(65_536 - 3) + frame(0, 0, 37, 23) + [0x3B], 37, 37),
            ("past-bound.gif", head + loop + comment(65_536 - 2) + frame(0, 0, 37, 23) + [0x3B], nil, 37),
        ] as [(String, [UInt8], Int?, Int)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(name)")
            #if canImport(ImageIO)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == imageIO, "\(name)")
            #endif
        }
    }

    /// A HEIF's shown items of other types than pictures: metadata and a
    /// gain map are passed over, as ImageIO passes them, and any other
    /// leaves no size, as ImageIO may report it (an `avc1`) or not. Made
    /// from the fixture whose first picture, 37 by 23, is hidden, and whose
    /// second is 50 by 30. Found by Codex.
    @Test func aHEIFsOtherShownItemsAreKnownOrLeaveNoSize() throws {
        let heic = [UInt8](try #require(PictureFixtures.all.first { $0.name == "two-hidden.heic" }).data)
        let entries = heic.indices.filter { heic[$0...].starts(with: Array("infe".utf8)) }
        try #require(entries.count == 2)
        // Each entry's body follows its type: version and flags, then a
        // 16-bit ID and protection index, then the item type.
        func variant(firstShown: Bool, first: String? = nil, second: String? = nil) -> [UInt8] {
            var bytes = heic
            if firstShown { bytes[entries[0] + 7] &= ~1 }
            for (entry, type) in [(entries[0], first), (entries[1], second)] {
                if let type { bytes.replaceSubrange((entry + 12)..<(entry + 16), with: Array(type.utf8)) }
            }
            return bytes
        }
        for (name, bytes, expected, imageIO) in [
            ("avc1-first.heic", variant(firstShown: true, first: "avc1"), nil, 37),
            ("unknown-first.heic", variant(firstShown: true, first: "zzzz"), nil, 50),
            ("hidden-avc1.heic", variant(firstShown: false, first: "avc1"), 50, 50),
            ("exif-first.heic", variant(firstShown: true, first: "Exif"), 50, 50),
            ("gain-map-first.heic", variant(firstShown: true, first: "tmap"), 50, 50),
            ("gain-map-second.heic", variant(firstShown: true, second: "tmap"), 37, 37),
        ] as [(String, [UInt8], Int?, Int)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(name)")
            #if canImport(ImageIO)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == imageIO, "\(name)")
            #endif
        }
    }

    /// `bytes` with the body of the box at `path`, named from the top level
    /// down, replaced by `change` of it, and every box around it resized.
    /// `meta`'s children follow its version and flags.
    private func editing(_ bytes: [UInt8], _ path: ArraySlice<String>, _ change: ([UInt8]) throws -> [UInt8]) throws -> [UInt8] {
        guard let type = path.first else { return try change(bytes) }
        var at = 0
        while at + 8 <= bytes.count {
            let size = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            // Only a box of 32-bit size is edited; a 64-bit one runs on.
            let end = size == 1 ? bytes.count : at + size
            if String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self) == type {
                try #require(size >= 8)
                let start = at + 8 + (type == "meta" ? 4 : 0)
                let inner = try editing(Array(bytes[start..<end]), path.dropFirst(), change)
                let resized = start - at + inner.count
                let header = [UInt8(resized >> 24 & 0xFF), UInt8(resized >> 16 & 0xFF), UInt8(resized >> 8 & 0xFF), UInt8(resized & 0xFF)]
                    + Array(bytes[(at + 4)..<start])
                return Array(bytes[..<at]) + header + inner + Array(bytes[end...])
            }
            at = end
        }
        Issue.record("no \(type) box")
        return bytes
    }

    /// The types of the boxes in `bytes`, in order.
    private func types(in bytes: [UInt8]) -> [String] {
        var at = 0
        var found: [String] = []
        while at + 8 <= bytes.count {
            let size = Int(bytes[at]) << 24 | Int(bytes[at + 1]) << 16 | Int(bytes[at + 2]) << 8 | Int(bytes[at + 3])
            found.append(String(decoding: bytes[(at + 4)..<(at + 8)], as: UTF8.self))
            at += max(size, 8)
        }
        return found
    }

    /// A HEIF whose picture's properties ImageIO reads past the reader's
    /// rules has no size: a crop shorter than its eight numbers and not
    /// essential, which ImageIO passes over to report 38 by 24, and the
    /// picture's associations split over two rows of one `ipma`, which
    /// ImageIO reads both of to report 37 by 23. Made from `p.heic`, one
    /// picture stored at 38 by 24 and cut to 37 by 23. Found by Codex.
    @Test func aHEIFsPropertiesReadInAnotherWayLeaveNoSize() throws {
        let heic = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p.heic" }).data)
        var properties: [String] = []
        _ = try editing(heic, ["meta", "iprp", "ipco"]) { properties = types(in: $0); return $0 }
        let clap = try #require(properties.firstIndex(of: "clap")) + 1
        // The crop cut to 16 of its 32 bytes, and its association made
        // optional.
        var short = try editing(heic, ["meta", "iprp", "ipco"]) { ipco in
            var at = 0
            var out: [UInt8] = []
            while at + 8 <= ipco.count {
                let size = Int(ipco[at]) << 24 | Int(ipco[at + 1]) << 16 | Int(ipco[at + 2]) << 8 | Int(ipco[at + 3])
                let box = Array(ipco[at..<(at + size)])
                out += String(decoding: box[4..<8], as: UTF8.self) == "clap" ? [0, 0, 0, 24] + Array(box[4..<24]) : box
                at += size
            }
            return out
        }
        short = try editing(short, ["meta", "iprp", "ipma"]) { ipma in
            // The one row's indices follow its header, count and ID.
            Array(ipma[0..<11]) + ipma[11...].map { $0 == UInt8(0x80 | clap) ? UInt8(clap) : $0 }
        }
        // The one row, version 0 with 8-bit indices, split in two: all but
        // the crop, then the crop.
        let split = try editing(heic, ["meta", "iprp", "ipma"]) { ipma in
            try #require(ipma[0] == 0 && ipma[3] & 1 == 0 && Array(ipma[4..<8]) == [0, 0, 0, 1])
            let id = Array(ipma[8..<10])
            let indices = Array(ipma[11..<(11 + Int(ipma[10]))])
            let rest = indices.filter { Int($0 & 0x7F) != clap }, crop = indices.filter { Int($0 & 0x7F) == clap }
            try #require(crop.count == 1)
            return Array(ipma[0..<4]) + [0, 0, 0, 2] + id + [UInt8(rest.count)] + rest + id + [1] + crop
        }
        for (name, bytes, imageIO) in [("short-crop.heic", short, 38), ("split-rows.heic", split, 37)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url) == nil, "\(name)")
            #if canImport(ImageIO)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
            let read = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], "\(name)")
            #expect(read[kCGImagePropertyPixelWidth] as? Int == imageIO, "\(name)")
            #endif
        }
    }

    /// Fill is not counted as a segment: 2,100 comments each after a byte
    /// of fill are read, and 4,100 comments without fill are past the
    /// 4,096 segments read. This is the reader's own limit: ImageIO stops
    /// before 2,000 segments, so it reads neither. Found by Codex.
    @Test func aJPEGsFillIsNotCountedAsSegments() throws {
        let jpeg = [UInt8](try #require(PictureFixtures.all.first { $0.name == "p.jpg" }).data)
        let filled = Array(jpeg[0..<2]) + Array(repeating: [0xFF, 0xFF, 0xFE, 0x00, 0x02] as [UInt8], count: 2_100).flatMap { $0 }
            + Array(jpeg[2...])
        let many = Array(jpeg[0..<2]) + Array(repeating: [0xFF, 0xFE, 0x00, 0x02] as [UInt8], count: 4_100).flatMap { $0 }
            + Array(jpeg[2...])
        for (name, bytes, expected) in [("filled.jpg", filled, 37), ("many.jpg", many, nil)] as [(String, [UInt8], Int?)] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url)?.width == expected, "\(name)")
        }
    }

    /// A file cut short anywhere reads at its size or not at all, never at
    /// another size; and bytes that are no picture read at none.
    @Test func aPictureCutShortHasItsSizeOrNone() throws {
        for fixture in PictureFixtures.all {
            let data = fixture.data
            let folder = try written(Data(), as: "empty").deletingLastPathComponent()
            defer { try? FileManager.default.removeItem(at: folder) }
            for length in Array(0..<min(data.count, 400)) + stride(from: 400, to: data.count, by: 97) {
                let url = folder.appendingPathComponent("\(length)-\(fixture.name)")
                try data.prefix(length).write(to: url)
                if let size = LampPictureHeader.size(ofFileAt: url) {
                    #expect(size.width == fixture.width && size.height == fixture.height, "\(fixture.name) cut at \(length)")
                }
            }
        }
        for garbage in [Data(), Data("not a picture at all, only words".utf8), Data(repeating: 0xFF, count: 64)] {
            let url = try written(garbage, as: "garbage.png")
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url) == nil)
        }
        #expect(LampPictureHeader.size(ofFileAt: URL(fileURLWithPath: "/nonexistent/picture.png")) == nil)
    }

    /// A file with any of its bytes changed, sizes and offsets among them,
    /// is read without stopping the process: each of these once crashed it
    /// or could have. Found by Codex.
    @Test func aMalformedPictureNeverStopsTheRead() throws {
        var generator = SplitMix(seed: 0x1A3B)
        let words: [UInt32] = [0, 1, 8, 16, 0x7FFF_FFFF, 0xFFFF_FFFF, 0xFFFF_FFF0]
        let folder = try written(Data(), as: "empty").deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        for fixture in PictureFixtures.all {
            let original = [UInt8](fixture.data)
            for round in 0..<300 {
                var bytes = original
                for _ in 0..<(1 + Int(generator.next() % 4)) {
                    let at = Int(generator.next() % UInt64(bytes.count))
                    if generator.next() % 2 == 0 {
                        bytes[at] = UInt8(truncatingIfNeeded: generator.next())
                    } else {
                        let word = generator.next() % 3 == 0
                            ? UInt32(truncatingIfNeeded: generator.next())
                            : words[Int(generator.next() % UInt64(words.count))]
                        for (offset, byte) in withUnsafeBytes(of: word.bigEndian, Array.init).enumerated()
                        where at + offset < bytes.count {
                            bytes[at + offset] = byte
                        }
                    }
                }
                let url = folder.appendingPathComponent("\(round)-\(fixture.name)")
                try Data(bytes).write(to: url)
                _ = LampPictureHeader.size(ofFileAt: url)
                try FileManager.default.removeItem(at: url)
            }
        }
        // A HEIF whose next box claims more bytes than any file holds; one
        // whose boxes are all empty; and one whose last box is an empty
        // `infe`, whose version would be read past the end.
        let ftyp: [UInt8] = [0, 0, 0, 16] + Array("ftypheic".utf8) + [0, 0, 0, 0]
        let huge = ftyp + [0, 0, 0, 1] + Array("free".utf8) + [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xF0]
        let empty = ftyp + [0, 0, 0, 12] + Array("meta".utf8) + [0, 0, 0, 0]
            + [0, 0, 0, 8] + Array("pitm".utf8) + [0, 0, 0, 8] + Array("iinf".utf8)
        let iinf: [UInt8] = [0, 0, 0, 22] + Array("iinf".utf8) + [0, 0, 0, 0, 0, 1] + [0, 0, 0, 8] + Array("infe".utf8)
        let lastInfe = ftyp + [0, 0, 0, 42] + Array("meta".utf8) + [0, 0, 0, 0]
            + [0, 0, 0, 8] + Array("iprp".utf8) + iinf
        // A box whose size puts the next past `Int64.max`, where Linux's
        // FileHandle traps on the seek: found there by the corruption above.
        let pastSeek = ftyp + [0, 0, 0, 1] + Array("free".utf8) + [0x80, 0, 0, 0, 0, 0, 0, 0]
        for (name, bytes) in [
            ("huge.heic", huge), ("empty.heic", empty), ("last-infe.heic", lastInfe), ("past-seek.heic", pastSeek),
        ] {
            let url = try written(Data(bytes), as: name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            #expect(LampPictureHeader.size(ofFileAt: url) == nil, "\(name)")
        }
    }

    #if canImport(ImageIO)
    /// Wherever the header reader gives a size, it is the size ImageIO on
    /// this Mac reads now; and each fixture recorded with a size has one.
    @Test func theHeaderReadsAsImageIODoes() throws {
        for fixture in PictureFixtures.all {
            let url = try written(fixture.data, as: fixture.name)
            defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil), "\(fixture.name)")
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            let width = try #require(properties[kCGImagePropertyPixelWidth] as? Int, "\(fixture.name)")
            let height = try #require(properties[kCGImagePropertyPixelHeight] as? Int, "\(fixture.name)")
            if let size = LampPictureHeader.size(ofFileAt: url) {
                #expect(size.width == width && size.height == height, "\(fixture.name)")
            }
            if fixture.width != nil {
                #expect(fixture.width == width && fixture.height == height, "\(fixture.name) as recorded")
            }
        }
    }
    #endif

    #if canImport(UniformTypeIdentifiers)
    /// Every extension a writing's media may have, in any case, has the MIME
    /// type `UTType` prefers for it, or none where it has none.
    @Test func aMediaFilesTypeIsUTTypesOwn() {
        let extensions = LampWritingImport.imageExtensions.union(LampWritingImport.audioExtensions)
        #expect(Set(LampMediaMIMEType.table.keys).isSubset(of: extensions))
        for pathExtension in extensions.flatMap({ [$0, $0.uppercased(), $0.prefix(1).uppercased() + $0.dropFirst()] }) {
            #expect(
                LampMediaMIMEType.of(extension: pathExtension)
                    == UTType(filenameExtension: pathExtension)?.preferredMIMEType,
                "\(pathExtension)"
            )
        }
    }
    #endif
}

/// A small deterministic generator, so a failure names the same bytes each
/// run.
private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
