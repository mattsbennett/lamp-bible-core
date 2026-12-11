#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import LampCore
import Observation
import os
import SwiftUI

/// A slide in a list, shown as the picture its canvas drew and kept
/// (`LampSlidePictures`), from the shelf in the environment
/// (`lampSlidePictureShelf`).
///
/// The row is the slide's shape from the start and shows the slide's
/// ground until its picture arrives, so nothing moves as pictures come in.
/// A slide that changes keeps its last picture on show while the new one
/// is drawn. A reader hears what the canvas would say.
public struct LampSlidePicture: View {
    let slide: LampPresentationSlide
    let style: LampPresentationSlideStyle
    let store: LampPresentationDeckStore
    @Environment(\.lampSlidePictureShelf) private var shelf
    @Environment(\.lampSlidePicturesAhead) private var ahead
    @Environment(\.lampSlidePictureChangePause) private var changePause
    @Environment(\.displayScale) private var scale
    @Environment(\.layoutDirection) private var direction
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(slide: LampPresentationSlide, style: LampPresentationSlideStyle, store: LampPresentationDeckStore) {
        self.slide = slide
        self.style = style
        self.store = store
    }

    public init(slide: LampPresentationSlide, deck: LampPresentationDeck, store: LampPresentationDeckStore) {
        self.init(slide: slide, style: .init(deck: deck), store: store)
    }

    public var body: some View {
        ground
            .aspectRatio(style.aspectRatio.ratio, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    LampSlidePictureShown(
                        request: .init(
                            slide: slide, style: style, store: store, size: proxy.size, scale: scale,
                            direction: direction, legibilityWeight: legibilityWeight, dynamicTypeSize: dynamicTypeSize
                        ),
                        shelf: shelf ?? .shared,
                        ahead: ahead,
                        changePause: changePause
                    )
                }
            }
    }

    /// The slide's own ground where it sets one, else its theme's, as the
    /// canvas draws it.
    private var ground: Color {
        slide.backgroundColor.flatMap { Color(lampDeckHex: $0) }
            ?? Color(lampDeckHex: slide.drawnTheme(over: style.theme).backgroundColor) ?? .black
    }
}

/// A slide's picture at its size: kept, drawn straight from the shelf;
/// otherwise the last one shown here, until this one is drawn.
private struct LampSlidePictureShown: View {
    let request: LampSlidePictures.Request
    let shelf: LampSlidePictures.Shelf
    /// The list drawing its slides ahead, where it does: told what this
    /// row asks for.
    let ahead: LampSlidePictures.Ahead?
    /// Waited out before a slide whose earlier picture is on show is drawn
    /// again, where it is set (`lampSlidePictureChangePause`).
    let changePause: (@Sendable () async -> Bool)?
    @State private var shown: LampSlidePictures.Picture?
    @State private var waiter = LampSlidePictures.Waiter()

    /// What the picture is drawn for, how many times the files it was
    /// drawn from have been found replaced, and how many a sweep found one
    /// elsewhere: asked again at any.
    private struct Asked: Equatable {
        var request: LampSlidePictures.Request
        var changes: Int
        var moved: Int
        /// Whether a changed slide waits out a pause: a row whose pause is
        /// taken away draws at once what it waited for.
        var pauses: Bool
    }

    /// Whether two slides are one slide, by their ids' bytes.
    private func sameSlide(_ one: LampPresentationSlide?, _ other: LampPresentationSlide) -> Bool {
        one.map { Array($0.id.utf8) == Array(other.id.utf8) } ?? false
    }

    /// Shows `picture`, drawn for this row's request, and tells the shelf's
    /// sweep what it was drawn from.
    private func show(_ picture: LampSlidePictures.Picture) {
        shown = picture
        waiter.showing = .init(request: request, files: picture.drawnFrom)
    }

    var body: some View {
        let kept = LampSlidePictures.kept(request, on: shelf)
        // The last picture stays on show while its slide's new one is
        // drawn, but not another slide's: a row given another slide, as a
        // deck's cover is when its first slide goes, shows its ground. Read
        // whatever is kept, so the row is drawn again when it changes.
        let last = shown
        let picture = kept ?? (sameSlide(waiter.showing?.request.slide, request.slide) ? last : nil)
        // Drawn again where a file it was drawn from is found replaced: the
        // files of the picture on show, kept or since let go by the shelf
        // (Codex, round 3).
        let changes = (picture?.watched ?? [])
            .reduce(0) { $0 &+ LampPresentationAssetChanges.shared.change(of: $1).generation }
        ZStack {
            if let picture {
                Image(decorative: picture.image, scale: request.scale)
                    .resizable()
                    .frame(width: request.size.width, height: request.size.height)
            }
        }
        .frame(width: request.size.width, height: request.size.height)
        .accessibilityElement()
        .accessibilityLabel(picture?.label ?? LampSlidePictures.canvas(request).accessibilityDescription)
        .onScrollVisibilityChange(threshold: 0.01) { waiter.visible = $0 }
        // A list may keep a row's state long after it scrolls away: the
        // picture it last showed goes with it, so what rows hold stays
        // within the shelf's bound (Codex, round 1).
        .onDisappear {
            shown = nil
            waiter.showing = nil
            shelf.unmount(waiter)
            ahead?.gone(waiter)
        }
        .task(id: Asked(request: request, changes: changes, moved: waiter.moved, pauses: changePause != nil)) {
            // Gone before its first turn: nothing to note as on show.
            guard !Task.isCancelled else { return }
            shelf.mount(waiter)
            ahead?.asked(request, by: waiter)
            if let kept {
                if shown?.image !== kept.image { show(kept) }
                // Its files found and read again off the main thread, as a
                // slide drawn live read them at each look: a file replaced,
                // or a path that leads elsewhere now, while the row was away
                // is drawn again now.
                guard await !LampSlidePictures.isStillKept(request, on: shelf, following: waiter.reads),
                      !Task.isCancelled else { return }
            }
            // The slide changed while its last picture is on show, as one
            // being typed into does: drawn again once the changes pause.
            if let changePause, let showing = waiter.showing, shown != nil,
               sameSlide(showing.request.slide, request.slide), showing.request != request {
                guard await changePause(), !Task.isCancelled else { return }
            }
            guard let drawn = await LampSlidePictures.picture(request, on: shelf, for: waiter, drawn: { drawn in
                if !Task.isCancelled { show(drawn) }
            }), !Task.isCancelled else { return }
            show(drawn)
        }
    }
}

extension LampSlidePictures {
    /// A row waiting for its picture, whether it is on screen, and the
    /// picture it shows.
    @MainActor
    @Observable
    final class Waiter {
        @ObservationIgnored var visible = false {
            didSet { reads.isVisible = visible }
        }
        /// Where its reads stand in the line, moved as it comes on screen.
        @ObservationIgnored let reads = LampSlidePictureReads.Priority()
        /// The picture on show, as the shelf's sweep looks at it again.
        @ObservationIgnored var showing: Showing?
        /// How many times a sweep found a file the picture on show was
        /// drawn from found elsewhere now: the row asks again at each.
        var moved = 0
        /// Where a sweep last found the files, told as `moved`.
        @ObservationIgnored var movedTo: [URL?]?

        /// A picture on show: what it was drawn for, and from.
        struct Showing {
            var request: Request
            var files: [Label]
        }
    }

    /// The most a slide is drawn for one asking, where its files keep
    /// changing as it is drawn.
    static let drawsAtMost = 3

    /// The picture for `request` as a list asks for it: the one kept,
    /// else drawn in its turn. Off the main thread first, the files the
    /// slide draws from are found and their revisions read, and the
    /// pictures it draws are read at its size, so the draw on the main
    /// thread reads nothing; then it is drawn, and kept where nothing it
    /// drew from changed as it was drawn (`drawNow`), when its turn comes,
    /// one slide a turn of the run loop, slides on screen before those
    /// ahead. Its files are read again after, to bring their revisions up
    /// to date: where one changed, the picture kept no longer stands, and
    /// it is drawn again, up to `drawsAtMost` times, the last drawn handed
    /// back unkept. Nil where the asking task is cancelled first, as a row
    /// scrolled past cancels its own. Each picture drawn is handed to
    /// `drawn` as it is drawn, for the row to show while its files are read
    /// again.
    static func picture(
        _ request: Request, on shelf: Shelf, for waiter: Waiter, drawn shows: (Picture) -> Void = { _ in }
    ) async -> Picture? {
        guard request.isDrawable else { return nil }
        if let kept = kept(request, on: shelf) { return kept }
        var unkept: Picture?
        for _ in 0..<drawsAtMost {
            guard await files(of: request, following: waiter.reads) != nil else { return nil }
            if let kept = kept(request, on: shelf) { return kept }
            if let drawn = await drawInTurn(request, on: shelf, for: waiter) {
                unkept = drawn
                shows(drawn)
            }
            guard !Task.isCancelled, await files(of: request, following: waiter.reads) != nil else { return nil }
            if let kept = kept(request, on: shelf) { return kept }
        }
        return unkept
    }

    /// `request`'s slide drawn in its turn, its pictures read off the main
    /// thread first. Where a cache has let them go by the time its turn
    /// comes, as one short of memory may, they are read there again rather
    /// than on the main thread; drawn anyway after that, so a picture that
    /// can't be kept doesn't keep a slide waiting (Codex, round 1).
    private static func drawInTurn(_ request: Request, on shelf: Shelf, for waiter: Waiter) async -> Picture? {
        let canvas = canvas(request)
        // What the canvas will read, found by its own resolver, which the
        // read of the files has warmed.
        let ask = canvas.picturesToRead(size: request.size, scale: request.scale)
        let unit = unit(of: request)
        for attempt in 0..<2 {
            await LampSlidePictureReads.read(following: waiter.reads) { cancelled in
                LampPresentationSlideCanvas.read(ask, cancelled: cancelled)
            }
            guard !Task.isCancelled else { return nil }
            let forced = attempt == 1
            switch await turns.draw(request, for: waiter, on: shelf, when: {
                forced || canvas.picturesRead(unit: unit, scale: request.scale)
            }) {
            case .drawn(let picture): return picture
            case .cancelled: return nil
            case .notReady: continue
            }
        }
        return nil
    }

    /// The canvas's unit at `request`'s size: what its pictures are read at.
    static func unit(of request: Request) -> CGFloat {
        min(
            request.size.width / (request.style.aspectRatio == .widescreen ? 1_600 : 1_200),
            request.size.height / 900
        )
    }

    /// Whether `request`'s kept picture is still what its slide draws: its
    /// files found and their revisions read again off the main thread, the
    /// ones that led nowhere included. Where one is found elsewhere now, or
    /// its stamp no longer stands, the picture is let go.
    /// Cancelled first, it is taken as kept: the row asking has gone.
    static func isStillKept(
        _ request: Request, on shelf: Shelf, following priority: LampSlidePictureReads.Priority? = nil
    ) async -> Bool {
        let key = key(request)
        guard let entry = shelf.entry(key), entry.request == request else { return false }
        guard let now = await files(of: request, following: priority) else { return true }
        let samePlaces = now.count == entry.labels.count
            && zip(now, entry.labels).allSatisfy { samePlace($0.url, $1.url) }
        guard samePlaces else {
            if shelf.entry(key) === entry { shelf.drop(key) }
            return false
        }
        return kept(request, on: shelf) != nil
    }

    static let turns = Turns()

    /// Told whenever a slide joins or leaves the line, is drawn, or a
    /// picture is kept or let go: for a test to wait on, never a clock.
    static var changed: (() -> Void)?

    static let signposter = OSSignposter(subsystem: "LampPresentationUI", category: "Slide pictures")

    /// Whose turn it is to be drawn: one slide a turn of the run loop, so a
    /// list bringing many on screen at once still gets its frames out
    /// between them, and slides on screen before those laid out ahead.
    @MainActor
    final class Turns {
        private struct Waiting {
            var id: Int
            var waiter: Waiter
            var turn: CheckedContinuation<Bool, Never>
        }

        private var waiting: [Waiting] = []
        private var nextID = 0
        private var scheduled = false
        /// Whether a slide given its turn hasn't finished it yet.
        private var drawing = false
        /// Whether turns are held, for a test to line slides up before any
        /// is drawn.
        var held = false {
            didSet { if !held { schedule() } }
        }
        /// How many slides are waiting, for a test.
        var waitingCount: Int { waiting.count }
        /// Each slide drawn, in turn, for a test.
        var drawnInTurn: ((Request) -> Void)?

        /// What came of a slide's turn.
        enum Outcome {
            case drawn(Picture?)
            /// Its pictures weren't read by its turn: given back undrawn.
            case notReady
            /// The asking task was cancelled first: dropped from the line,
            /// and never drawn.
            case cancelled
        }

        /// Draws `request` in its turn, where `ready` then says what it
        /// draws from is read.
        func draw(
            _ request: Request, for waiter: Waiter, on shelf: Shelf, when ready: () -> Bool
        ) async -> Outcome {
            guard !Task.isCancelled else { return .cancelled }
            let id = nextID
            nextID += 1
            let given = await withTaskCancellationHandler {
                await withCheckedContinuation { (turn: CheckedContinuation<Bool, Never>) in
                    waiting.append(Waiting(id: id, waiter: waiter, turn: turn))
                    schedule()
                    LampSlidePictures.changed?()
                }
            } onCancel: {
                Task { @MainActor in self.drop(id) }
            }
            guard given else { return .cancelled }
            // The turn ends when this draw has, whether it drew or not.
            defer {
                drawing = false
                schedule()
                LampSlidePictures.changed?()
            }
            guard !Task.isCancelled else { return .cancelled }
            guard ready() else { return .notReady }
            let state = signposter.beginInterval("Draw", id: signposter.makeSignpostID())
            // Labelled, drawn and kept in this one stretch.
            let drawn = drawNow(request, on: shelf)
            signposter.endInterval("Draw", state)
            guard let drawn else { return .notReady }
            drawnInTurn?(request)
            return .drawn(drawn)
        }

        private func drop(_ id: Int) {
            guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
            waiting.remove(at: index).turn.resume(returning: false)
            LampSlidePictures.changed?()
        }

        /// Gives the next turn, a turn of the run loop from now: a block on
        /// the main queue runs after whatever the queue held as it began.
        private func schedule() {
            guard !scheduled, !drawing, !held, !waiting.isEmpty else { return }
            scheduled = true
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.giveTurn() }
            }
        }

        private func giveTurn() {
            scheduled = false
            guard !drawing, !held, !waiting.isEmpty else { return }
            let index = waiting.firstIndex(where: \.waiter.visible) ?? 0
            drawing = true
            waiting.remove(at: index).turn.resume(returning: true)
        }
    }
}

extension EnvironmentValues {
    /// Waited out before a slide whose earlier picture is on show is drawn
    /// again; false, or cancelled, and it isn't. Nil, the default, draws
    /// it at once. For a list beside an editor, such as the Mac's Slide
    /// Studio strip, so a slide being typed into is drawn once the typing
    /// pauses rather than at every keystroke.
    public var lampSlidePictureChangePause: (@Sendable () async -> Bool)? {
        get { self[LampSlidePictureChangePauseKey.self] }
        set { self[LampSlidePictureChangePauseKey.self] = newValue }
    }

    /// The shelf slide pictures are kept on (`LampSlidePictures.Shelf`):
    /// nil for the shared one. A test sets its own.
    public var lampSlidePictureShelf: LampSlidePictures.Shelf? {
        get { self[LampSlidePictureShelfKey.self] }
        set { self[LampSlidePictureShelfKey.self] = newValue }
    }
}

private struct LampSlidePictureChangePauseKey: EnvironmentKey {
    static let defaultValue: (@Sendable () async -> Bool)? = nil
}

private struct LampSlidePictureShelfKey: EnvironmentKey {
    static let defaultValue: LampSlidePictures.Shelf? = nil
}
#endif
