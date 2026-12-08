#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import LampCore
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
                        shelf: shelf ?? .shared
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
    @State private var shown: LampSlidePictures.Picture?
    @State private var waiter = LampSlidePictures.Waiter()

    /// What the picture is drawn for, and how many times the files it was
    /// drawn from have been found replaced: asked again at either.
    private struct Asked: Equatable {
        var request: LampSlidePictures.Request
        var changes: Int
    }

    var body: some View {
        let kept = LampSlidePictures.kept(request, on: shelf)
        let picture = kept ?? shown
        // Drawn again where a file it was drawn from is found replaced.
        let changes = LampSlidePictures.keptFiles(request, on: shelf)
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
        .onDisappear { shown = nil }
        .task(id: Asked(request: request, changes: changes)) {
            if let kept {
                if shown?.image !== kept.image { shown = kept }
                // Its files found and read again off the main thread, as a
                // slide drawn live read them at each look: a file replaced,
                // or a path that leads elsewhere now, while the row was away
                // is drawn again now.
                guard await !LampSlidePictures.isStillKept(request, on: shelf), !Task.isCancelled else { return }
            }
            guard let drawn = await LampSlidePictures.picture(request, on: shelf, for: waiter),
                  !Task.isCancelled else { return }
            shown = drawn
        }
    }
}

extension LampSlidePictures {
    /// A row waiting for its picture, and whether it is on screen.
    @MainActor
    final class Waiter {
        var visible = false
    }

    /// The most a slide is drawn for one asking, where its files keep
    /// changing as it is drawn.
    static let drawsAtMost = 3

    /// The picture for `request` as a list asks for it: the one kept,
    /// else drawn in its turn. Off the main thread first, the files the
    /// slide draws from are found and their revisions read, and the
    /// pictures it draws are read at its size, so the draw on the main
    /// thread reads nothing; then it is drawn when its turn comes, one
    /// slide a turn of the run loop, slides on screen before those ahead.
    /// Nil where the asking task is cancelled first, as a row scrolled
    /// past cancels its own.
    ///
    /// Where a file is replaced while the slide is drawn, it is drawn
    /// again, up to `drawsAtMost` times, and the last drawn is handed back
    /// unkept: the row showing it watches only what is kept (Codex,
    /// round 1).
    static func picture(_ request: Request, on shelf: Shelf, for waiter: Waiter) async -> Picture? {
        guard request.isDrawable else { return nil }
        if let kept = kept(request, on: shelf) { return kept }
        let key = key(request)
        var unkept: Picture?
        for _ in 0..<drawsAtMost {
            guard let before = await readFiles(of: request, for: waiter) else { return nil }
            if let entry = shelf.entry(key), entry.request == request, entry.files == before {
                return Picture(image: entry.image, label: entry.label)
            }
            guard let drawn = await drawInTurn(request, on: shelf, for: waiter) else { return nil }
            let after = await files(of: request)
            // Asked for afresh, as a slide edited in the meantime is: the
            // newer asking keeps what it draws, and this leaves it be.
            guard !Task.isCancelled else { return nil }
            if after == before {
                shelf.keep(Entry(request: request, image: drawn.image, label: drawn.label, files: before), key)
                return drawn
            }
            if shelf.entry(key)?.request == request { shelf.drop(key) }
            unkept = drawn
        }
        return unkept
    }

    /// The files `request`'s slide draws from, found and read off the main
    /// thread in the slides' line for reading; nil where the asking task is
    /// cancelled first.
    private static func readFiles(of request: Request, for waiter: Waiter) async -> [File]? {
        let slide = request.slide
        let store = request.store
        let box = FilesRead()
        await LampSlidePictureReads.read(visible: waiter.visible) { cancelled in
            guard !cancelled() else { return }
            box.files = readFiles(of: slide, in: store)
        }
        guard !Task.isCancelled else { return nil }
        return box.files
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
        let unit = min(
            request.size.width / (request.style.aspectRatio == .widescreen ? 1_600 : 1_200),
            request.size.height / 900
        )
        for attempt in 0..<2 {
            await LampSlidePictureReads.read(visible: waiter.visible) { cancelled in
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

    /// Whether `request`'s kept picture is still what its slide draws: its
    /// files found and their revisions read again off the main thread, the
    /// ones that led nowhere included. Where they differ, the picture is let
    /// go and the slides drawing a replaced file are told.
    static func isStillKept(_ request: Request, on shelf: Shelf) async -> Bool {
        let key = key(request)
        guard let entry = shelf.entry(key), entry.request == request else { return false }
        let now = await files(of: request)
        guard now != entry.files else { return true }
        if shelf.entry(key) === entry { shelf.drop(key) }
        return false
    }

    private final class FilesRead: @unchecked Sendable {
        var files: [File]?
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
            let drawn = render(request)
            signposter.endInterval("Draw", state)
            shelf.drawn += 1
            shelf.betweenDrawAndCheck?()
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
    /// The shelf slide pictures are kept on (`LampSlidePictures.Shelf`):
    /// nil for the shared one. A test sets its own.
    public var lampSlidePictureShelf: LampSlidePictures.Shelf? {
        get { self[LampSlidePictureShelfKey.self] }
        set { self[LampSlidePictureShelfKey.self] = newValue }
    }
}

private struct LampSlidePictureShelfKey: EnvironmentKey {
    static let defaultValue: LampSlidePictures.Shelf? = nil
}
#endif
