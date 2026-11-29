import Foundation
import Testing
@testable import LampCore

/// What a slide plays (record 0069), over every picture behind it and
/// beside its words, each movie's file here or not, on a slide laid out and
/// one arranged.
struct LampPresentationSlidePlaybackTests {
    enum Kind: String, CaseIterable, Sendable {
        case none, still, loop, fileClip, streamedClip, unplayableClip, unplayableLoop, chart
    }

    /// The picture in one place, `slot` naming its files apart from the
    /// other place's.
    static func block(_ kind: Kind, slot: String) -> LampPresentationBlock? {
        let placement: LampPresentationImagePlacement? = slot == "behind" ? .background : nil
        var picture = LampPresentationBlock(
            id: slot, kind: .image, assetPath: "Assets/\(slot).jpg", altText: slot, placement: placement
        )
        switch kind {
        case .none: return nil
        case .still: break
        case .loop: picture.video = "Assets/\(slot)-loop.mp4"
        case .fileClip: picture.clip = .init(source: "Assets/\(slot)-clip.mp4")
        case .streamedClip: picture.clip = .init(source: "https://youtu.be/dQw4w9WgXcQ")
        case .unplayableClip: picture.clip = .init(source: "https://example.com/not-a-clip")
        case .unplayableLoop: picture.video = "Assets/\(slot)-loop.webm"
        case .chart: return LampPresentationBlock(id: slot, kind: .chart)
        }
        return picture
    }

    struct Case: Sendable, CustomStringConvertible {
        var behind: Kind
        var beside: Kind
        var behindHere: Bool
        var besideHere: Bool
        var arranged: Bool
        var description: String {
            "behind \(behind)\(behindHere ? "" : " (missing)"), beside \(beside)\(besideHere ? "" : " (missing)")"
                + (arranged ? ", arranged" : "")
        }
    }

    static let cases: [Case] = Kind.allCases.filter { $0 != .chart }.flatMap { behind in
        Kind.allCases.flatMap { beside in
            [true, false].flatMap { behindHere in
                [true, false].flatMap { besideHere in
                    [false, true].map { Case(behind: behind, beside: beside, behindHere: behindHere, besideHere: besideHere, arranged: $0) }
                }
            }
        }
    }

    static func slide(_ c: Case) -> LampPresentationSlide {
        var blocks = [block(c.behind, slot: "behind"), block(c.beside, slot: "beside")].compactMap { $0 }
        blocks.append(.init(id: "words", kind: .body, text: "Words", frame: c.arranged ? "f" : nil))
        return LampPresentationSlide(
            layout: .titleAndBody, blocks: blocks,
            composition: c.arranged ? .init(frames: [.init(name: "f", x: 0.1, y: 0.1, width: 0.5, height: 0.5)]) : nil
        )
    }

    static func playback(_ c: Case) -> LampPresentationSlidePlayback {
        slide(c).playback(
            locate: { URL(fileURLWithPath: "/deck/\($0.assetPath ?? "")") },
            exists: { url in
                let name = url.lastPathComponent
                if name.hasPrefix("behind-") { return c.behindHere }
                if name.hasPrefix("beside-") { return c.besideHere }
                return true
            }
        )
    }

    /// What the rules say plays, written from them rather than from the
    /// code: the picture behind first, then the one beside unless arranged.
    /// A clip is the first Lamp can play, and nothing plays where its file
    /// is missing. A loop is the first on a picture with no clip in a
    /// format Lamp plays, and nothing loops where that one's file is
    /// missing; an unplayable format, or any clip, passes to the next.
    static func expected(_ c: Case) -> (clip: String?, streamed: Bool, loop: String?) {
        var places: [(slot: String, kind: Kind, here: Bool)] = [("behind", c.behind, c.behindHere)]
        if !c.arranged { places.append(("beside", c.beside, c.besideHere)) }
        var clip: String?
        var streamed = false
        for place in places {
            if place.kind == .fileClip { clip = place.here ? place.slot : nil; break }
            if place.kind == .streamedClip { clip = place.slot; streamed = true; break }
        }
        var loop: String?
        for place in places {
            if place.kind == .loop { loop = place.here ? place.slot : nil; break }
        }
        return (clip, streamed, loop)
    }

    @Test(arguments: cases)
    func aSlidePlaysWhatTheRulesSay(_ c: Case) {
        let played = Self.playback(c)
        let expected = Self.expected(c)
        #expect(played.clip?.blockID == expected.clip, "\(c)")
        #expect(played.loop?.blockID == expected.loop, "\(c)")
        if let clip = played.clip {
            switch clip.source {
            case .file(let url):
                #expect(!expected.streamed && url.path == "/deck/Assets/\(clip.blockID)-clip.mp4", "\(c)")
            case .streamed:
                #expect(expected.streamed, "\(c)")
            }
        }
        if let loop = played.loop {
            #expect(loop.url.path == "/deck/Assets/\(loop.blockID)-loop.mp4", "\(c)")
        }
    }

    /// The cross-picture rules, spelled out.
    @Test func aMissingLoopBehindStopsTheOneBesideButAnUnplayableOnePasses() {
        let missing = Case(behind: .loop, beside: .loop, behindHere: false, besideHere: true, arranged: false)
        #expect(Self.playback(missing).loop == nil)
        let webm = Case(behind: .unplayableLoop, beside: .loop, behindHere: true, besideHere: true, arranged: false)
        #expect(Self.playback(webm).loop?.blockID == "beside")
        // A clip behind, even one Lamp can't play, means no loop there.
        let stuck = Case(behind: .unplayableClip, beside: .loop, behindHere: true, besideHere: true, arranged: false)
        #expect(Self.playback(stuck).loop?.blockID == "beside")
        #expect(Self.playback(stuck).clip == nil)
        // A clip whose file is missing doesn't pass to the picture beside.
        let gone = Case(behind: .fileClip, beside: .streamedClip, behindHere: false, besideHere: true, arranged: false)
        #expect(Self.playback(gone).clip == nil)
        // An arranged slide plays nothing beside its words.
        let arranged = Case(behind: .none, beside: .loop, behindHere: true, besideHere: true, arranged: true)
        #expect(Self.playback(arranged) == .init())
    }

    /// Each movie is a look at the files: asked for one, the other's file
    /// isn't looked at (Codex: the canvas resolved both, twice, and probed
    /// the loop under Reduce Motion).
    @Test func onlyTheKindAskedForIsLookedFor() {
        let both = Case(behind: .fileClip, beside: .loop, behindHere: true, besideHere: true, arranged: false)
        func looks(_ kinds: LampPresentationSlidePlayback.Kinds) -> (count: Int, played: LampPresentationSlidePlayback) {
            var count = 0
            let played = Self.slide(both).playback(
                locate: { URL(fileURLWithPath: "/deck/\($0.assetPath ?? "")") },
                exists: { _ in count += 1; return true },
                kinds: kinds
            )
            return (count, played)
        }
        let clip = looks(.clip)
        #expect(clip.count == 1 && clip.played.clip?.blockID == "behind" && clip.played.loop == nil)
        let loop = looks(.loop)
        #expect(loop.count == 1 && loop.played.loop?.blockID == "beside" && loop.played.clip == nil)
        let all = looks(.all)
        #expect(all.count == 2 && all.played.clip != nil && all.played.loop != nil)
    }
}
