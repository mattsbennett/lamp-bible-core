import Foundation
import Testing
@testable import LampCore

/// A video's tones (record 0072): its range read leniently and written only
/// where given, what a moving picture may show, and what the validator says.
struct LampPresentationVideoRangeTests {
    private static func block(_ json: String) throws -> LampPresentationBlock {
        try JSONDecoder().decode(LampPresentationBlock.self, from: Data(json.utf8))
    }

    private static let picture = #"{"id":"p","kind":"image","text":"","assetPath":"Assets/still.jpg","altText":"Sea","video":"Assets/sea.mp4""#

    @Test func aRangeIsReadLenientlyAndWrittenOnlyWhereGiven() throws {
        let read = try Self.block(Self.picture + #","videoRange":{"low":0.2,"high":0.6,"bytes":1234,"later":true}}"#)
        #expect(read.videoRange == .init(low: 0.2, high: 0.6, bytes: 1234))
        #expect(read.videoRange?.greys == 0.2...0.6)
        for shape in ["5", "\"dim\"", "[0.2,0.6]"] {
            let odd = try Self.block(Self.picture + #","videoRange":"# + shape + "}")
            #expect(odd.videoRange == nil && odd.$videoRange.isUnreadable, "\(shape)")
        }
        let fields = try Self.block(Self.picture + #","videoRange":{"low":"dark","high":true,"bytes":1.5}}"#)
        #expect(fields.videoRange?.unreadable == ["low", "high", "bytes"])
        #expect(fields.videoRange?.greys == nil)
        // A count past what 64 bits hold reads as unreadable, not a trap,
        // and the most they hold, or one written with a point, reads whole.
        for (given, read) in [("9223372036854775807", Int64.max), ("64.0", 64), ("0", 0)] as [(String, Int64)] {
            let size = try Self.block(Self.picture + #","videoRange":{"low":0.2,"high":0.6,"bytes":"# + given + "}}")
            #expect(size.videoRange?.bytes == read && size.videoRange?.unreadable == [], "\(given)")
        }
        for given in ["9223372036854775808", "9.3e18", "1e300", "-1", "true", "\"64\""] {
            let size = try Self.block(Self.picture + #","videoRange":{"low":0.2,"high":0.6,"bytes":"# + given + "}}")
            #expect(size.videoRange?.bytes == nil && size.videoRange?.unreadable == ["bytes"], "\(given)")
        }
        // No range, no key.
        let none = try Self.block(Self.picture + "}")
        #expect(!String(decoding: try JSONEncoder().encode(none), as: UTF8.self).contains("videoRange"))
        #expect(String(decoding: try JSONEncoder().encode(read), as: UTF8.self).contains(#""bytes":1234"#))
    }

    @Test func aMovingPicturesTonesFollowWhatItPlays() {
        let range = LampPresentationVideoRange(low: 0.2, high: 0.6, bytes: 100)
        var loop = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", video: "Assets/sea.mp4", videoRange: range)
        #expect(loop.movingFile == "Assets/sea.mp4")
        #expect(loop.movingTones == .range(0.2...0.6))
        #expect(loop.movingTones(fileBytes: 100) == .range(0.2...0.6))
        // A file of another size, or one not known, isn't the one measured.
        #expect(loop.movingTones(fileBytes: 101) == .any)
        #expect(loop.movingTones(fileBytes: nil) == .any)
        // A range without the size of the file it was measured from, or with
        // one no file has, is not trusted, with or without the file's size.
        for bytes in [nil, -1] as [Int64?] {
            var unsized = loop
            unsized.videoRange = .init(low: 0.2, high: 0.6, bytes: bytes)
            #expect(unsized.movingTones == .any, "\(String(describing: bytes))")
            #expect(unsized.movingTones(fileBytes: bytes ?? 100) == .any, "\(String(describing: bytes))")
        }
        loop.videoRange = nil
        #expect(loop.movingTones == .any)
        let file = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", clip: .init(source: "Assets/clip.mp4"), videoRange: range)
        #expect(file.movingFile == "Assets/clip.mp4" && file.movingTones == .range(0.2...0.6))
        let streamed = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", clip: .init(source: "https://youtu.be/dQw4w9WgXcQ"), videoRange: range)
        #expect(streamed.movingFile == nil && streamed.movingTones == .any)
        #expect(LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg").movingTones == nil)
        // A loop Lamp won't play, or a block that isn't a picture, plays
        // nothing a range could describe.
        for unplayed in [
            LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", video: "Assets/sea.gif", videoRange: range),
            LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", video: "../sea.mp4", videoRange: range),
            LampPresentationBlock(kind: .body, text: "Words", video: "Assets/sea.mp4", videoRange: range),
        ] {
            #expect(unplayed.movingFile == nil && unplayed.movingTones != .range(0.2...0.6), "\(unplayed.kind) \(unplayed.video ?? "")")
        }
    }

    /// On a device, what is drawn is judged (record 0072, amended): a file
    /// that isn't here plays nothing, so the words are judged on the still;
    /// one here of another size, or of a size that can't be read, against
    /// every grey; one of the size measured, against its range.
    @Test func aMovingPicturesTonesOnADeviceAreWhatItDraws() {
        let range = LampPresentationVideoRange(low: 0.2, high: 0.6, bytes: 100)
        let folder = URL(fileURLWithPath: "/deck")
        func tones(
            _ block: LampPresentationBlock, here: Set<String>, size: Int64? = 100, resolves: Bool = true
        ) -> LampPresentationMovingTones? {
            block.movingTones(
                locate: { resolves ? $0.assetPath.map { folder.appendingPathComponent($0) } : nil },
                exists: { here.contains($0.lastPathComponent) },
                size: { $0.lastPathComponent == "s.jpg" ? 7 : size }
            )
        }
        let loop = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", video: "Assets/sea.mp4", videoRange: range)
        let clip = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", clip: .init(source: "Assets/clip.mp4"), videoRange: range)
        for (block, file) in [(loop, "sea.mp4"), (clip, "clip.mp4")] {
            // Not here, or not found: the still alone is drawn, so judged
            // as a still, though the still itself is here.
            #expect(tones(block, here: ["s.jpg"]) == nil, "\(file)")
            #expect(tones(block, here: ["s.jpg", file], resolves: false) == nil, "\(file)")
            // Here: the range where the size is the one measured, the size
            // of the file it plays and not of the still.
            #expect(tones(block, here: ["s.jpg", file]) == .range(0.2...0.6), "\(file)")
            #expect(tones(block, here: [file], size: 101) == .any, "\(file)")
            #expect(tones(block, here: [file], size: nil) == .any, "\(file)")
        }
        // No range: every grey where the file is here, the still where not.
        var unranged = loop
        unranged.videoRange = nil
        #expect(tones(unranged, here: ["sea.mp4"]) == .any)
        #expect(tones(unranged, here: []) == nil)
        // A streamed clip plays without a file: every grey, as before.
        let streamed = LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg", clip: .init(source: "https://youtu.be/dQw4w9WgXcQ"), videoRange: range)
        #expect(tones(streamed, here: []) == .any)
        // A still is a still.
        #expect(tones(LampPresentationBlock(kind: .image, assetPath: "Assets/s.jpg"), here: ["s.jpg"]) == nil)
    }

    @Test func theValidatorWarnsOfARangeItCantUse() throws {
        func said(_ block: LampPresentationBlock) -> [LampPresentationDeckIssue] {
            LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [
                .init(layout: .image, blocks: [block]),
            ])).filter { $0.path == "slides[0].blocks[0].videoRange" }
        }
        func loop(_ range: LampPresentationVideoRange?) -> LampPresentationBlock {
            .init(kind: .image, assetPath: "Assets/s.jpg", altText: "Sea", video: "Assets/sea.mp4", videoRange: range)
        }
        #expect(said(loop(.init(low: 0.2, high: 0.6, bytes: 10))).isEmpty)
        #expect(said(loop(.init(low: 0.7, high: 0.6, bytes: 10))).count == 1)
        #expect(said(loop(.init(low: -0.1, high: 0.6, bytes: 10))).count == 1)
        #expect(said(loop(.init(low: 0.2, high: 1.2, bytes: 10))).count == 1)
        #expect(said(loop(.init(low: 0.2, high: 0.6, bytes: nil))).count == 1)
        // A count no file has, as the public initializer allows, without the
        // file's facts or with them: one warning, that it lacks one.
        #expect(said(loop(.init(low: 0.2, high: 0.6, bytes: -1))).first?.message.contains("lacks one") == true)
        let negative = LampPresentationDeckValidator.validate(
            LampPresentationDeck(title: "D", slides: [.init(layout: .image, blocks: [loop(.init(low: 0.2, high: 0.6, bytes: -1))])]),
            assetExists: { _ in true },
            videoFacts: { _ in .init(byteCount: 10, videoCodec: "hvc1") }
        ).filter { $0.path == "slides[0].blocks[0].videoRange" }
        #expect(negative.count == 1 && negative.first?.message.contains("lacks one") == true, "\(negative)")
        var still = loop(.init(low: 0.2, high: 0.6, bytes: 10))
        still.video = nil
        #expect(said(still).first?.message.contains("is unused") == true)
        still.video = "Assets/sea.gif"
        #expect(said(still).first?.message.contains("is unused") == true)
        var words = loop(.init(low: 0.2, high: 0.6, bytes: 10))
        words.kind = .body
        words.text = "Words"
        #expect(said(words).first?.message.contains("is unused") == true)
        let odd = try Self.block(Self.picture + #","videoRange":[1]}"#)
        #expect(said(odd).count == 1)
        #expect(LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [.init(layout: .image, blocks: [odd])]))
            .allSatisfy { $0.severity == .warning || !$0.path.contains("videoRange") })
        // A range measured from a file of another size.
        let stale = LampPresentationDeckValidator.validate(
            LampPresentationDeck(title: "D", slides: [.init(layout: .image, blocks: [loop(.init(low: 0.2, high: 0.6, bytes: 10))])]),
            assetExists: { _ in true },
            videoFacts: { _ in .init(byteCount: 11, videoCodec: "hvc1") }
        )
        #expect(stale.contains { $0.path == "slides[0].blocks[0].videoRange" && $0.message.contains("has changed since") })
        let fresh = LampPresentationDeckValidator.validate(
            LampPresentationDeck(title: "D", slides: [.init(layout: .image, blocks: [loop(.init(low: 0.2, high: 0.6, bytes: 10))])]),
            assetExists: { _ in true },
            videoFacts: { _ in .init(byteCount: 10, videoCodec: "hvc1") }
        )
        #expect(!fresh.contains { $0.path.hasSuffix("videoRange") })
    }

    /// Today's shipped phone reads a block with these shapes and nothing
    /// more; frozen here so the range can't stop a deck opening there.
    private struct ShippedBlock: Decodable {
        var id: String
        var kind: LampPresentationBlockKind
        var text: String
        var assetPath: String?
        var video: String?
        var placement: LampPresentationImagePlacement?
    }

    @Test func aPhoneThatKnowsNoRangeStillReadsThePicture() throws {
        let block = LampPresentationBlock(
            kind: .image, assetPath: "Assets/s.jpg", altText: "Sea", placement: .background, video: "Assets/sea.mp4",
            videoRange: .init(low: 0.2, high: 0.6, bytes: 10)
        )
        let data = try JSONEncoder().encode(block)
        let shipped = try JSONDecoder().decode(ShippedBlock.self, from: data)
        #expect(shipped.video == "Assets/sea.mp4" && shipped.placement == .background)
        #expect(try JSONDecoder().decode(LampPresentationBlock.self, from: data) == block)
    }

    /// The widening step, and a grey read back from its luminance.
    @Test func aMeasuredRangeIsWidenedAStep() {
        let grey = 0.4
        let luminance = LampPresentationColor(red: grey, green: grey, blue: grey).luminance
        #expect(abs(LampPresentationVideoRange.grey(ofLuminance: luminance) - grey) < 0.000_1)
        let range = LampPresentationVideoRange.measured(darkest: luminance, lightest: luminance, bytes: 5)
        #expect(abs((range.low ?? 0) - (grey - 1.0 / 18)) < 0.002)
        #expect(abs((range.high ?? 0) - (grey + 1.0 / 18)) < 0.002)
        #expect(LampPresentationVideoRange.measured(darkest: 0, lightest: 1, bytes: 5).greys == 0...1)
    }
}
