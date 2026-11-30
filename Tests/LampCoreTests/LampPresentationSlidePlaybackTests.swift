import Foundation
import Testing
@testable import LampCore

/// What a slide plays (record 0069), over every picture behind it and
/// beside its words, each movie's file here or not, on a slide laid out, one
/// arranged with the picture beside its words naming no frame, and one whose
/// frame holds that picture (0069, amended at the composition plan's item
/// 8, step 3); agreeing with the validator's "plays one" warnings.
struct LampPresentationSlidePlaybackTests {
    enum Kind: String, CaseIterable, Sendable {
        case none, still, loop, fileClip, streamedClip, unplayableClip, unplayableLoop, chart
        /// A loop and a clip from a file on one picture, which plays the
        /// clip and never the loop.
        case loopAndClip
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
        case .loopAndClip:
            picture.video = "Assets/\(slot)-loop.mp4"
            picture.clip = .init(source: "Assets/\(slot)-clip.mp4")
        }
        return picture
    }

    struct Case: Sendable, CustomStringConvertible {
        var behind: Kind
        var beside: Kind
        var behindHere: Bool
        var besideHere: Bool
        var arranged: Bool
        /// Arranged, with the picture beside the words in a frame of its
        /// own, listed before the one behind.
        var held = false
        var description: String {
            "behind \(behind)\(behindHere ? "" : " (missing)"), beside \(beside)\(besideHere ? "" : " (missing)")"
                + (held ? ", held" : arranged ? ", arranged" : "")
        }
    }

    static let cases: [Case] = Kind.allCases.filter { $0 != .chart }.flatMap { behind in
        Kind.allCases.flatMap { beside in
            [true, false].flatMap { behindHere in
                [true, false].flatMap { besideHere in
                    [false, true].map { Case(behind: behind, beside: beside, behindHere: behindHere, besideHere: besideHere, arranged: $0) }
                        + [Case(behind: behind, beside: beside, behindHere: behindHere, besideHere: besideHere,
                                arranged: true, held: true)]
                }
            }
        }
    }

    static func slide(_ c: Case) -> LampPresentationSlide {
        var beside = block(c.beside, slot: "beside")
        if c.held { beside?.frame = "p" }
        let behind = block(c.behind, slot: "behind")
        // Held, the one beside comes first, so the one behind is chosen
        // for being behind, not for coming first.
        var blocks = (c.held ? [beside, behind] : [behind, beside]).compactMap { $0 }
        blocks.append(.init(id: "words", kind: .body, text: "Words", frame: c.arranged ? "f" : nil))
        var frames: [LampPresentationFrame] = [.init(name: "f", x: 0.1, y: 0.1, width: 0.5, height: 0.5)]
        if c.held { frames.append(.init(name: "p", x: 0.65, y: 0.1, width: 0.3, height: 0.5)) }
        return LampPresentationSlide(
            layout: .titleAndBody, blocks: blocks, composition: c.arranged ? .init(frames: frames) : nil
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
    /// code: the picture behind first, then the one beside unless arranged
    /// with it in no frame.
    /// A clip is the first Lamp can play, and nothing plays where its file
    /// is missing. A loop is the first on a picture with no clip in a
    /// format Lamp plays, and nothing loops where that one's file is
    /// missing; an unplayable format, or any clip, passes to the next.
    static func expected(_ c: Case) -> (clip: String?, streamed: Bool, loop: String?) {
        var places: [(slot: String, kind: Kind, here: Bool)] = [("behind", c.behind, c.behindHere)]
        if !c.arranged || c.held { places.append(("beside", c.beside, c.besideHere)) }
        var clip: String?
        var streamed = false
        for place in places {
            if place.kind == .fileClip || place.kind == .loopAndClip { clip = place.here ? place.slot : nil; break }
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
        let slide = Self.slide(c)
        if c.held, c.beside != .none {
            #expect(slide.composedPlan?.heldPicture?.id == "beside", "\(c)")
        }
        // The clip is chosen blind to the files, so a reveal counts alike
        // wherever it is drawn: the first place's that Lamp can play.
        #expect(slide.playedClip?.id == Self.expected(Case(
            behind: c.behind, beside: c.beside, behindHere: true, besideHere: true, arranged: c.arranged, held: c.held
        )).clip, "\(c)")
        // The validator warns "plays one" at every picture the slide draws
        // with a video or clip it can play that isn't the one played, and
        // so never at the one played: with every file here, those the
        // playback passes over.
        guard c.behindHere, c.besideHere else { return }
        let issues = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [slide]))
        func warned(_ field: String) -> Set<String> {
            Set(issues.filter { $0.message.hasPrefix("A slide plays one") && $0.path.hasSuffix(".\(field)") }.compactMap { issue in
                slide.blocks.indices.first { issue.path == "slides[0].blocks[\($0)].\(field)" }.map { slide.blocks[$0].id }
            })
        }
        let drawn = slide.blocks.filter { $0.kind == .image && slide.draws($0) }
        // A picture with a clip never loops (record 0069), so is no
        // candidate (Codex, round 1 on step 3).
        let loops = drawn.filter { $0.clip == nil && $0.video.map(LampPresentationVideo.isPlayable) == true }
        let clips = drawn.filter { $0.clip.map { $0.origin != .unplayable } == true }
        #expect(warned("video") == Set(loops.map(\.id)).subtracting([played.loop?.blockID].compactMap { $0 }), "\(c)")
        #expect(warned("clip") == Set(clips.map(\.id)).subtracting([slide.playedClip?.id].compactMap { $0 }), "\(c)")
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
        // An arranged slide plays nothing beside its words that no frame
        // holds...
        let arranged = Case(behind: .none, beside: .loop, behindHere: true, besideHere: true, arranged: true)
        #expect(Self.playback(arranged) == .init())
        // ...and plays the one a frame holds, where it is drawn: behind
        // first, as on a laid-out slide.
        let held = Case(behind: .none, beside: .loop, behindHere: true, besideHere: true, arranged: true, held: true)
        #expect(Self.playback(held).loop?.blockID == "beside")
        let both = Case(behind: .loop, beside: .loop, behindHere: true, besideHere: true, arranged: true, held: true)
        #expect(Self.playback(both).loop?.blockID == "behind")
        let heldClip = Case(behind: .still, beside: .fileClip, behindHere: true, besideHere: true, arranged: true, held: true)
        #expect(Self.playback(heldClip).clip?.blockID == "beside" && Self.slide(heldClip).playedClip?.id == "beside")
        let clips = Case(behind: .streamedClip, beside: .fileClip, behindHere: true, besideHere: true, arranged: true, held: true)
        #expect(Self.playback(clips).clip?.blockID == "behind")
        // A picture behind with a loop and a clip plays the clip; the held
        // loop plays, and is not said to be shown still (Codex, round 1 on
        // step 3); laid out alike.
        for held in [false, true] {
            let mixed = Case(behind: .loopAndClip, beside: .loop, behindHere: true, besideHere: true, arranged: held, held: held)
            #expect(Self.playback(mixed).clip?.blockID == "behind" && Self.playback(mixed).loop?.blockID == "beside")
            #expect(!LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [Self.slide(mixed)]))
                .contains { $0.message.hasPrefix("A slide plays one video") }, "held \(held)")
        }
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
