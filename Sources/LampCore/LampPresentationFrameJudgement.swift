#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// What a frame's words over the picture behind a slide are judged with,
/// everything but the picture itself (record 0111): where they fall at
/// each moment, what a video may show, and the look asked. The canvas
/// judges a frame by `LampPresentationBackdrop.judge(_:theme:)` with it,
/// and reports it, so a tool can judge the same words over the picture
/// washed otherwise without drawing the slide again.
public struct LampPresentationFrameAsk: Equatable, Sendable {
    /// The frame's name; `-` for the words of a slide its layout draws.
    public var name: String
    /// Each block's region, as a fraction of the slide, at each moment: all
    /// of them at the first, then all at the next.
    public var regions: [CGRect]
    public var moments: Int
    /// What a video behind may show; nil for a still.
    public var tones: LampPresentationMovingTones?
    /// The look asked: the frame's, with the slide's own words' colour where
    /// the frame names no ink (record 0065).
    public var asked: LampPresentationBackdrop.Preference?
    /// The frame's own ask, without the slide's colour; nil for a slide its
    /// layout draws.
    public var own: LampPresentationBackdrop.Preference?
    /// A slide its layout draws, judged at its bands (record 0071).
    public var laidOut: Bool

    public init(
        name: String, regions: [CGRect], moments: Int, tones: LampPresentationMovingTones?,
        asked: LampPresentationBackdrop.Preference?, own: LampPresentationBackdrop.Preference?, laidOut: Bool
    ) {
        self.name = name
        self.regions = regions
        self.moments = moments
        self.tones = tones
        self.asked = asked
        self.own = own
        self.laidOut = laidOut
    }

    /// Whether a wash can lift its cover: an `auto` backing with no floor.
    /// A shade, a plate or a floor lays one whatever the picture shows.
    public var washable: Bool {
        let form = own?.form ?? asked?.form ?? .auto
        let floor = own?.floor ?? asked?.floor ?? 0
        return form == .auto && floor <= 0
    }
}

/// How a frame's words are set over the picture, decided once
/// (`LampPresentationBackdrop.judge(_:theme:)`).
public struct LampPresentationFrameJudgement: Equatable, Sendable {
    public var treatment: LampPresentationBackdrop.Treatment
    /// The slide's own words' colour the frame took, naming no ink of its
    /// own; nil otherwise.
    public var inheritedInk: String?
    /// Whether the ink asked, or the one inherited, was turned down.
    public var inkOverruled: Bool
    /// Whether the words are drawn with no cover at all, in their own ink:
    /// the ink the frame names and Lamp can read where it names one, else
    /// the slide's own words' colour or the deck's foreground. Never
    /// Lamp's other ink, which reads only by turning the slide's look over
    /// (record 0111). Read from the cover drawn, not the one a reveal shows
    /// yet.
    public var uncovered: Bool
}

extension LampPresentationBackdrop {
    /// How `ask`'s words are set over this picture in `theme`, the slide's
    /// reading theme: its treatment, asked again without the slide's ink
    /// where that turned down a backing the frame named (Codex, round 4 on
    /// record 0071), and whether it is uncovered in its own ink.
    public func judge(_ ask: LampPresentationFrameAsk, theme: LampPresentationTheme) -> LampPresentationFrameJudgement {
        func solved(_ preferred: Preference?) -> Treatment {
            treatment(
                for: ask.regions, theme: theme, moments: ask.moments, tones: ask.tones, preferred: preferred,
                laidOut: ask.laidOut
            )
        }
        let inheritedInk = ask.own != nil && ask.own?.ink == nil ? ask.asked?.ink : nil
        var chosen = solved(ask.asked)
        if inheritedInk != nil, chosen.colorOverruled {
            let alone = solved(ask.own)
            if !alone.colorOverruled { chosen = alone }
        }
        let refused = inheritedInk.map { !Self.sameHex($0, chosen.text) } ?? false
        let own = ask.own?.ink.map { [$0] } ?? [ask.asked?.ink, theme.foregroundColor].compactMap { $0 }
        return LampPresentationFrameJudgement(
            treatment: chosen,
            inheritedInk: inheritedInk,
            inkOverruled: inheritedInk == nil ? chosen.inkOverruled : refused,
            uncovered: chosen.drawnOpacity == 0 && own.contains { Self.sameHex($0, chosen.text) }
        )
    }
}

/// One frame's words as a slide judged them (record 0111): what with, where
/// they were judged over the picture, and whether they were drawn with no
/// cover in their own ink. A canvas reports these as it draws.
public struct LampPresentationJudgedAsk: Equatable, Sendable {
    public var name: String
    /// Nil where the words weren't judged over the picture, as where it
    /// couldn't be read.
    public var ask: LampPresentationFrameAsk?
    /// Whether a wash can lift its cover (`LampPresentationFrameAsk.washable`).
    public var washable: Bool
    public var uncovered: Bool

    public init(name: String, ask: LampPresentationFrameAsk?, washable: Bool, uncovered: Bool) {
        self.name = name
        self.ask = ask
        self.washable = washable
        self.uncovered = uncovered
    }
}

/// How a slide's words were judged over its picture behind (record 0111):
/// each frame's, or its layout's, or not at all. Never an empty list for a
/// picture that couldn't be read: a list with no frame a wash could clear
/// is a slide judged and found to need no wash.
public enum LampPresentationSlideJudgement: Equatable, Sendable {
    case judged([LampPresentationJudgedAsk])
    /// The picture, or a frame's words over it, couldn't be judged.
    case unreadable
}

/// A picture behind a slide as read, unwashed, and how a wash lays over it
/// (record 0111): so a tool can judge it at any wash as the canvas does.
public struct LampPresentationWashReading: Equatable, Sendable {
    /// The picture read, unwashed.
    public var picture: LampPresentationBackdrop
    /// The deck theme's ground, what a wash lays.
    public var ground: LampPresentationColor
    /// False where there is no still and only a played file's greys are
    /// washed: the ground drawn before its first frame isn't.
    public var washesCells: Bool
    /// False for a clip streamed over the picture, which plays unwashed.
    public var washesGreys: Bool
    /// What the picture was read from, as it stood: two readings of one
    /// picture under one identity read the same file at the same revision,
    /// so a tool can tell a file replaced between them (Codex, round 4 on
    /// item 5). Empty where it isn't known.
    public var identity: String

    public init(
        picture: LampPresentationBackdrop, ground: LampPresentationColor, washesCells: Bool, washesGreys: Bool,
        identity: String = ""
    ) {
        self.picture = picture
        self.ground = ground
        self.washesCells = washesCells
        self.washesGreys = washesGreys
        self.identity = identity
    }

    /// The picture as judged under a wash of `amount`; under none, or one
    /// outside 0 to 1, as read.
    public func backdrop(washed amount: Double) -> LampPresentationBackdrop {
        backdrop(washed: amount, cells: nil)
    }

    /// As `backdrop(washed:)`, washing only the cells at `indices`.
    public func backdrop(washed amount: Double, cells indices: Set<Int>?) -> LampPresentationBackdrop {
        guard amount.isFinite, amount > 0, amount <= 1 else { return picture }
        guard washesCells else {
            var greysOnly = picture
            greysOnly.wash = washesGreys ? .init(ground: ground, amount: amount) : nil
            return greysOnly
        }
        var washed = picture.washed(toward: ground, by: amount, cells: indices)
        if !washesGreys { washed.wash = nil }
        return washed
    }

    /// The hundredths from 0 to 100 at which every one of `asks` is
    /// uncovered in its own ink, judged in `theme` over this picture washed
    /// (record 0111). Only the cells under their words, at every moment,
    /// are washed, since the judge reads no other; the hundredths are
    /// judged side by side, each on its own, since judging, not washing, is
    /// most of the time (a slide its layout draws took 1.4 s judged one at
    /// a time). With no ask, every hundredth, unjudged: nothing a wash
    /// could clear is on the slide.
    public func passingWashes(_ asks: [LampPresentationFrameAsk], theme: LampPresentationTheme) -> [Int] {
        guard !asks.isEmpty else { return Array(0...100) }
        let cells = picture.cellIndices(under: asks.flatMap(\.regions))
        let passes = Passes()
        DispatchQueue.concurrentPerform(iterations: 101) { hundredths in
            let washed = backdrop(washed: Double(hundredths) / 100, cells: cells)
            if asks.allSatisfy({ washed.judge($0, theme: theme).uncovered }) { passes.insert(hundredths) }
        }
        return passes.sorted
    }

    /// The hundredths found passing, from any thread.
    private final class Passes: @unchecked Sendable {
        private let lock = NSLock()
        private var found = Set<Int>()
        func insert(_ hundredths: Int) {
            lock.lock()
            found.insert(hundredths)
            lock.unlock()
        }
        var sorted: [Int] {
            lock.lock()
            defer { lock.unlock() }
            return found.sorted()
        }
    }
}
