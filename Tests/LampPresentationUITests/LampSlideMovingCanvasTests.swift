#if canImport(AppKit) && canImport(SwiftUI)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import LampCore
@testable import LampPresentationUI

/// A slide over a picture, scrolled in a live list.
@MainActor
struct LampSlideMovingCanvasTests {
    /// Where the slide was last laid out in its window, as SwiftUI tells it.
    private final class Seen {
        var top: CGFloat?
    }

    private struct Scrolled: View {
        let canvas: LampPresentationSlideCanvas
        let seen: Seen

        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 40)
                    canvas.frame(width: 320, height: 180)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { seen.top = $0 }
                    Color.clear.frame(height: 2000)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Lets SwiftUI run until `done`, giving up after ten seconds: as
    /// long as a machine busy with every other suite may take.
    private func settle(_ view: NSView, until done: () -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while !done() && Date() < deadline
    }

    /// Lets SwiftUI run until `count` stays as it is for `turns` turns of
    /// the run loop in a row: until whatever it had still to do is done.
    ///
    /// A slide's words are judged twice as it first appears, the second a
    /// run loop turn after the first. Counted from the first alone, as a
    /// busy machine can leave it, the second fell among the moves and was
    /// taken for a judgement the move made.
    private func settleQuietly(_ view: NSView, turns: Int = 10, counting count: () -> Int) {
        let deadline = Date().addingTimeInterval(10)
        var last = count()
        var quiet = 0
        repeat {
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            let now = count()
            quiet = now == last ? quiet + 1 : 0
            last = now
        } while quiet < turns && Date() < deadline
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for subview in view.subviews {
            if let scroll = scrollView(in: subview) { return scroll }
        }
        return nil
    }

    @Test("A slide over a picture judges its words once, not again each time it moves")
    func movingSlideIsJudgedOnce() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("lamp-moving-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let context = try #require(CGContext(
            data: nil, width: 600, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.85, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))

        let slide = LampPresentationSlide(layout: .title, blocks: [
            .init(kind: .image, assetPath: "Assets/picture.png", altText: "A picture", placement: .background),
            .init(kind: .title, text: "Living Hope"),
            .init(kind: .subtitle, text: "1 Peter 1:3–9"),
        ])
        let deck = LampPresentationDeck(title: "Moving", slides: [slide])
        var judged = 0
        let canvas = LampPresentationSlideCanvas(
            slide: slide,
            style: .init(deck: deck),
            compact: true,
            assetURL: { _ in url },
            reportsBackdrop: { _ in judged += 1 }
        )
        // Scrolled as a reader scrolls a list, which moves the slide in its
        // window and runs no view's body.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        let seen = Seen()
        let view = NSHostingView(rootView: Scrolled(canvas: canvas, seen: seen))
        window.contentView = view
        settle(view) { judged > 0 && seen.top != nil }
        settleQuietly(view) { judged }
        let scroll = try #require(scrollView(in: view), "no scroll view to scroll")
        let first = judged
        #expect(first > 0, "the words were never judged")

        // By fractions of a point as well as whole ones, as a scroll moves,
        // each step waited on until SwiftUI has laid the slide out where it
        // moved to.
        for step in 1...24 {
            let before = seen.top
            scroll.contentView.scroll(to: NSPoint(x: 0, y: CGFloat(step) * 7.37))
            scroll.reflectScrolledClipView(scroll.contentView)
            settle(view) { seen.top != before }
            #expect(seen.top != before, "step \(step) never reached the slide")
        }
        #expect(scroll.contentView.bounds.minY > 100, "the list never scrolled")
        // And whatever the last move had still to do.
        settleQuietly(view) { judged }
        #expect(judged == first, "judged again \(judged - first) times as it moved")
    }
}
#endif
