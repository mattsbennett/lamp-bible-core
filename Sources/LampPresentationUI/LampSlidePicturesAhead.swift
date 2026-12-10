#if canImport(SwiftUI)
import CoreGraphics
import Foundation
import LampCore
import SwiftUI

extension View {
    /// Draws the pictures of `slides` that this list's rows
    /// (`LampSlidePicture`) haven't asked for yet, while the list is still,
    /// so a slide scrolled to later shows its kept picture rather than being
    /// drawn as it comes on screen.
    ///
    /// A slide is drawn ahead at the size, scale and look a row on show asks
    /// with, one at a time, behind every row on screen, in the turns rows
    /// are drawn in. Nothing is drawn ahead while the list scrolls, as a
    /// draw in the middle of a scroll is a frame late; a draw waiting its
    /// turn as a scroll begins waits for it to end. Slides after the last
    /// on show go first. Each slide is drawn ahead at most once at the
    /// rows' layout, and the pass begun again when the rows change size; a
    /// slide queued as they do is skipped. A pass stops once as many of its
    /// slides are kept, found so or drawn, as three quarters of the shelf's
    /// room holds, each counted at a picture's bytes at the layout and an
    /// allowance for its slide, so a deck larger than the shelf doesn't
    /// draw pictures only to push out its own. A slide holding past the
    /// allowance is drawn as it comes on screen.
    ///
    /// Put it on the scroll view whose rows show `slides`.
    public func lampSlidePicturesDrawnAhead(_ slides: [LampPresentationSlide]) -> some View {
        modifier(LampSlidePicturesDrawnAhead(slides: slides))
    }
}

private struct LampSlidePicturesDrawnAhead: ViewModifier {
    let slides: [LampPresentationSlide]
    @Environment(\.lampSlidePictureShelf) private var shelf
    @State private var ahead = LampSlidePictures.Ahead()

    func body(content: Content) -> some View {
        content
            .environment(\.lampSlidePicturesAhead, ahead)
            .onScrollPhaseChange { _, phase in ahead.scrolling = phase != .idle }
            .task(id: slides) { await ahead.run(slides, on: shelf ?? .shared) }
    }
}

extension LampSlidePictures {
    /// A list's slides drawn ahead of its rows (`lampSlidePicturesDrawnAhead`).
    @MainActor
    final class Ahead {
        /// Whether the list is scrolling: nothing is drawn ahead while it is.
        var scrolling = false {
            didSet { if !scrolling { resumeIdle() } }
        }
        /// Whether it waits for the list to stop scrolling: for a test.
        private(set) var waitingForIdle = false
        /// Never on screen, so its reads and turns come after every row's
        /// that is.
        let waiter = Waiter()

        private struct Row {
            weak var waiter: Waiter?
            var request: Request
            var asked: Int
        }

        private var rows: [ObjectIdentifier: Row] = [:]
        private var asks = 0
        private var idle: [CheckedContinuation<Void, Never>] = []
        private var askWaits: [CheckedContinuation<Void, Never>] = []

        /// A row of the list asks for `request`'s picture.
        func asked(_ request: Request, by waiter: Waiter) {
            asks += 1
            rows[ObjectIdentifier(waiter)] = Row(waiter: waiter, request: request, asked: asks)
            let waits = askWaits
            askWaits = []
            for wait in waits { wait.resume() }
        }

        /// A row of the list has gone.
        func gone(_ waiter: Waiter) {
            rows[ObjectIdentifier(waiter)] = nil
        }

        /// What came of a slide drawn ahead.
        private enum Outcome {
            case drawn
            /// A scroll began as it waited its turn: drawn once it ends.
            case held
            /// It couldn't be drawn without reading on the main thread.
            case skipped
            case cancelled
        }

        /// What slides are drawn ahead at: a row's request but its slide.
        private struct Layout: Equatable {
            /// In points, exactly as asked: a list resized by a fraction of
            /// a pixel asks for another picture.
            var size: CGSize
            var scale: CGFloat
            var direction: LayoutDirection
            var legibilityWeight: LegibilityWeight?
            var dynamicTypeSize: DynamicTypeSize
            var style: LampPresentationSlideStyle
            var decks: [UInt8]

            init(_ request: Request) {
                size = request.size
                scale = request.scale
                direction = request.direction
                legibilityWeight = request.legibilityWeight
                dynamicTypeSize = request.dynamicTypeSize
                style = request.style
                decks = Array(request.store.decksDirectoryURL.path.utf8)
            }
        }

        /// Whether every slide has been drawn ahead or found kept at the
        /// rows' layout, or the pass has reached its count: for a test.
        private(set) var passDone = false

        /// What one slide drawn ahead at `request`'s layout counts as on
        /// the shelf: its picture's bytes, the same for every slide at one
        /// layout, and the most a slide drawn ahead may hold beside it.
        static func entryBytes(for request: Request) -> Int {
            LampSlidePictures.pictureBytes(of: request) + Shelf.slideCostAllowance
        }

        /// How many slides a pass at `request`'s layout keeps at most:
        /// three quarters of the shelf's room over `entryBytes(for:)`, so
        /// the bound is a count. None where the shelf sets no room.
        static func cap(for request: Request, on shelf: Shelf) -> Int? {
            shelf.aheadBytesAtMost.map { $0 / entryBytes(for: request) }
        }

        /// How many of a pass's counts the entry kept for `request` takes:
        /// one, or more for a slide that holds past the allowance, as one
        /// kept by its row may.
        private static func counts(of request: Request, on shelf: Shelf) -> Int {
            guard let entry = shelf.entry(LampSlidePictures.key(request)), entry.request == request else { return 1 }
            let each = entryBytes(for: request)
            return max(1, (Shelf.cost(of: entry) + each - 1) / each)
        }

        /// Draws ahead the pictures of `slides` no row has asked for, one at
        /// a time, at the layout the rows last asked with, after the last on
        /// show first. Each slide is drawn or found kept once at the layout,
        /// and each so counts toward the pass's cap; the pass stops when
        /// the count reaches it. Begun again whenever the rows ask at
        /// another layout, as a list resized does; runs until the task is
        /// cancelled.
        func run(_ slides: [LampPresentationSlide], on shelf: Shelf) async {
            guard !slides.isEmpty else { return }
            var index: [[UInt8]: Int] = [:]
            for (place, slide) in slides.enumerated() where index[Array(slide.id.utf8)] == nil {
                index[Array(slide.id.utf8)] = place
            }
            var layout: Layout?
            var tried = Set<[UInt8]>()
            var cap: Int?
            var counted = 0
            while !Task.isCancelled {
                await untilIdle()
                guard !Task.isCancelled else { return }
                let showing = rows.values.filter { $0.waiter != nil }
                guard let template = showing.max(by: { $0.asked < $1.asked })?.request,
                      template.isDrawable else {
                    await untilAsked()
                    continue
                }
                if layout != Layout(template) {
                    layout = Layout(template)
                    tried = []
                    cap = Self.cap(for: template, on: shelf)
                    counted = 0
                    passDone = false
                }
                if let cap, counted >= cap { passDone = true }
                let onShow = Set(showing.map { Array($0.request.slide.id.utf8) })
                // After the last slide on show, then from the deck's start.
                let start = (showing.compactMap { index[Array($0.request.slide.id.utf8)] }.max() ?? -1) + 1
                let next = passDone ? nil : (0..<slides.count).lazy
                    .map({ slides[(start + $0) % slides.count] })
                    .first(where: { !tried.contains(Array($0.id.utf8)) && !onShow.contains(Array($0.id.utf8)) })
                guard let slide = next else {
                    passDone = true
                    LampSlidePictures.changed?()
                    await untilAsked()
                    continue
                }
                tried.insert(Array(slide.id.utf8))
                var request = template
                request.slide = slide
                // Its files read off the main thread first, so the look at
                // whether it is kept asks the disk nothing.
                guard await LampSlidePictures.files(of: request, following: waiter.reads) != nil,
                      !Task.isCancelled else { return }
                if LampSlidePictures.kept(request, on: shelf) != nil {
                    counted += Self.counts(of: request, on: shelf)
                    continue
                }
                // A slide holding more than a slide drawn ahead may is drawn
                // as it comes on screen.
                guard Shelf.slideCost(of: request) <= Shelf.slideCostAllowance else { continue }
                switch await draw(request, on: shelf) {
                case .drawn:
                    counted += Self.counts(of: request, on: shelf)
                    // Its files read again, as a row's are after its draw: a
                    // file replaced as it was drawn leaves the picture kept
                    // stale, and this finds it so before a row shows it.
                    guard await LampSlidePictures.files(of: request, following: waiter.reads) != nil,
                          !Task.isCancelled else { return }
                case .held: tried.remove(Array(slide.id.utf8))
                case .skipped: break
                case .cancelled: return
                }
            }
        }

        /// `request`'s slide drawn in its turn, its pictures read off the
        /// main thread first; never drawn while the list scrolls, nor where
        /// a cache let its pictures go by its turn, as a row's may be.
        private func draw(_ request: Request, on shelf: Shelf) async -> Outcome {
            let canvas = LampSlidePictures.canvas(request)
            let ask = canvas.picturesToRead(size: request.size, scale: request.scale)
            let unit = LampSlidePictures.unit(of: request)
            await LampSlidePictureReads.read(following: waiter.reads) { cancelled in
                LampPresentationSlideCanvas.read(ask, cancelled: cancelled)
            }
            guard !Task.isCancelled else { return .cancelled }
            var heldByScroll = false
            let layout = Layout(request)
            let outcome = await LampSlidePictures.turns.draw(request, for: waiter, on: shelf, when: {
                heldByScroll = self.scrolling
                // Rows laid out again since it was queued: the pass begins
                // again at their layout, and this is skipped.
                return !heldByScroll && self.latestLayout == layout
                    && canvas.picturesRead(unit: unit, scale: request.scale)
            })
            switch outcome {
            case .drawn: return .drawn
            case .cancelled: return .cancelled
            case .notReady: return heldByScroll ? .held : .skipped
            }
        }

        /// The layout the rows last asked with.
        private var latestLayout: Layout? {
            rows.values.filter { $0.waiter != nil }.max(by: { $0.asked < $1.asked }).map { Layout($0.request) }
        }

        /// Returns once the list isn't scrolling, or the task is cancelled.
        private func untilIdle() async {
            while scrolling, !Task.isCancelled {
                waitingForIdle = true
                LampSlidePictures.changed?()
                await withTaskCancellationHandler {
                    await withCheckedContinuation { idle.append($0) }
                } onCancel: {
                    Task { @MainActor in self.resumeIdle() }
                }
                waitingForIdle = false
            }
        }

        private func resumeIdle() {
            let waits = idle
            idle = []
            for wait in waits { wait.resume() }
        }

        /// Returns once a row asks for a picture, or the task is cancelled.
        private func untilAsked() async {
            guard !Task.isCancelled else { return }
            await withTaskCancellationHandler {
                await withCheckedContinuation { askWaits.append($0) }
            } onCancel: {
                Task { @MainActor in
                    let waits = self.askWaits
                    self.askWaits = []
                    for wait in waits { wait.resume() }
                }
            }
        }
    }
}

extension EnvironmentValues {
    /// The list drawing its slides ahead that a row is in, if any.
    var lampSlidePicturesAhead: LampSlidePictures.Ahead? {
        get { self[LampSlidePicturesAheadKey.self] }
        set { self[LampSlidePicturesAheadKey.self] = newValue }
    }
}

private struct LampSlidePicturesAheadKey: EnvironmentKey {
    static let defaultValue: LampSlidePictures.Ahead? = nil
}
#endif
