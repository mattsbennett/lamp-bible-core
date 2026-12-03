import Foundation
import Testing
@testable import LampCore

/// A slide's `design` (the slide design layer plan's item 8): a page's
/// still, the page and settings it was drawn with, and what drew it, read
/// leniently as a frame is, and written back as read.
struct LampPresentationSlideDesignTests {
    static let design = LampPresentationSlideDesign(
        page: "Assets/steps.html",
        settings: ["steps": .number(3), "across": .bool(true), "ground": .text("lit")],
        still: "Assets/steps-3f9a.png",
        drawn: .init(with: "a1b2c3", frames: [
            .init(name: "head", x: 0.07, y: 0.1, width: 0.86, height: 0.12, size: 40),
            .init(name: "n0", x: 0.07, y: 0.3, width: 0.25, height: 0.1, ink: "accent"),
        ])
    )

    static func slide(_ design: LampPresentationSlideDesign?) -> LampPresentationSlide {
        LampPresentationSlide(layout: .titleAndBody, blocks: [.init(id: "t", kind: .title, text: "Steps")], design: design)
    }

    /// The slide's JSON with `design` set to `fragment`, written as is.
    static func json(design fragment: String) -> Data {
        Data(#"{"id":"s","layout":"title-and-body","blocks":[],"speakerNotes":"","isHidden":false,"design":\#(fragment)}"#.utf8)
    }

    /// A drawn design, one with a still, with no page or no `drawn.with` is
    /// warned of at each: drawn as stored, it can never be checked against
    /// what drew it (record 0140). One with both, or with no still, isn't.
    @Test func aDrawnDesignWithNoPageOrFingerprintIsWarnedOf() {
        func paths(_ design: LampPresentationSlideDesign) -> Set<String> {
            let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [Self.slide(design)])
            return Set(LampPresentationDeckValidator.validate(deck).filter { $0.severity == .warning }.map(\.path))
        }
        var bare = Self.design
        bare.page = nil
        bare.drawn = nil
        let found = paths(bare)
        #expect(found.isSuperset(of: ["slides[0].design.page", "slides[0].design.drawn.with"]), "\(found)")
        let messages = LampPresentationDeckValidator.validate(
            LampPresentationDeck(title: "D", theme: .lampDark, slides: [Self.slide(bare)])
        ).filter { $0.path.hasPrefix("slides[0].design.") }.map(\.message)
        #expect(messages.contains { $0.contains("names no page") } && messages.contains { $0.contains("no drawn.with") })

        var noWith = Self.design
        noWith.drawn?.with = nil
        #expect(paths(noWith).contains("slides[0].design.drawn.with") && !paths(noWith).contains("slides[0].design.page"))
        #expect(!paths(Self.design).contains("slides[0].design.page") && !paths(Self.design).contains("slides[0].design.drawn.with"))
        // A still Lamp can't draw, set in code: warned of as such alone.
        var unsafe = bare
        unsafe.still = "../x.png"
        #expect(paths(unsafe).contains("slides[0].design.still"))
        #expect(!paths(unsafe).contains("slides[0].design.page") && !paths(unsafe).contains("slides[0].design.drawn.with"))
        var undrawn = bare
        undrawn.still = nil
        #expect(!paths(undrawn).contains("slides[0].design.page") && !paths(undrawn).contains("slides[0].design.drawn.with"))
    }

    @Test func aDesignIsWrittenAndReadBackAsItWas() throws {
        let deck = LampPresentationDeck(title: "D", theme: .lampDark, slides: [Self.slide(Self.design)])
        let data = try LampPresentationDeckStore.encodedUnvalidated(deck)
        let read = try LampPresentationDeckStore.decode(data)
        #expect(read == deck)
        #expect(read.slides[0].design == Self.design)
        #expect(read.slides[0].design?.drawnStill == "Assets/steps-3f9a.png")
        #expect(read.slides[0].design?.unreadable.isEmpty == true && !read.slides[0].$design.isUnreadable)
        // None is written as no key, as every other optional is.
        let plain = try JSONEncoder().encode(Self.slide(nil))
        #expect(!String(decoding: plain, as: UTF8.self).contains("design"))
    }

    /// A key Lamp doesn't know is ignored, and lost when Lamp next writes
    /// the deck.
    @Test func anUnknownKeyIsIgnoredAndNotWrittenBack() throws {
        let data = Self.json(design: #"{"still":"Assets/a.png","later":{"x":1},"drawn":{"with":"w","after":2}}"#)
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: data)
        #expect(slide.design == .init(still: "Assets/a.png", drawn: .init(with: "w")))
        let written = String(decoding: try JSONEncoder().encode(slide), as: UTF8.self)
        #expect(!written.contains("later") && !written.contains("after"))
    }

    /// A design that isn't an object reads as none, remembered as
    /// unreadable; the slide still opens.
    @Test(arguments: [#""a design""#, "3", "true", #"["Assets/a.png"]"#])
    func aDesignThatIsntAnObjectReadsAsNone(_ fragment: String) throws {
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: Self.json(design: fragment))
        #expect(slide.design == nil)
        #expect(slide.$design.isUnreadable)
        #expect(!String(decoding: try JSONEncoder().encode(slide), as: UTF8.self).contains("design"))
    }

    /// Each field given as something Lamp can't read, or a path that isn't
    /// safe, reads as absent and is remembered by its path; what can be
    /// read beside it is kept.
    @Test(arguments: [
        (#"{"page":3,"still":"Assets/a.png"}"#, ["page"]),
        (#"{"page":"../page.html","still":"Assets/a.png"}"#, ["page"]),
        (#"{"still":"/Users/x/a.png"}"#, ["still"]),
        (#"{"still":"Assets/../../a.png"}"#, ["still"]),
        (#"{"still":"Assets/.hidden.png"}"#, ["still"]),
        (#"{"still":4}"#, ["still"]),
        (#"{"still":"Assets/a.png","settings":"steps=3"}"#, ["settings"]),
        (#"{"still":"Assets/a.png","settings":{"steps":3,"list":[1,2]}}"#, ["settings.list"]),
        (#"{"still":"Assets/a.png","settings":{"steps":3,"none":null}}"#, ["settings.none"]),
        (#"{"still":"Assets/a.png","settings":{"steps":3,"long":"\#(String(repeating: "x", count: 201))"}}"#, ["settings.long"]),
        (#"{"still":"Assets/a.png","drawn":"w"}"#, ["drawn"]),
        (#"{"still":"Assets/a.png","drawn":{"with":7}}"#, ["drawn.with"]),
        (#"{"still":"Assets/a.png","drawn":{"with":"w","frames":{"name":"f"}}}"#, ["drawn.frames"]),
    ] as [(String, [String])])
    func aFieldLampCantReadReadsAsAbsent(_ fragment: String, _ unreadable: [String]) throws {
        let slide = try JSONDecoder().decode(LampPresentationSlide.self, from: Self.json(design: fragment))
        let design = try #require(slide.design, "\(fragment)")
        #expect(!slide.$design.isUnreadable)
        #expect(design.unreadable == Set(unreadable), "\(fragment): \(design.unreadable)")
        for path in unreadable {
            switch path {
            case "page": #expect(design.page == nil)
            case "still": #expect(design.still == nil && design.drawnStill == nil)
            case "settings": #expect(design.settings == nil)
            case "drawn": #expect(design.drawn == nil)
            case "drawn.with": #expect(design.drawn?.with == nil)
            case "drawn.frames": #expect(design.drawn?.frames == nil && design.drawn?.with == "w")
            default:
                // One setting: dropped, and the others kept.
                #expect(design.settings == ["steps": .number(3)], "\(fragment)")
            }
        }
        if !unreadable.contains("still") { #expect(design.drawnStill == "Assets/a.png") }
        // Never written back.
        #expect(!String(decoding: try JSONEncoder().encode(slide), as: UTF8.self).contains("unreadable"))
    }

    /// A setting holds true or false, a number or text up to 200
    /// characters, each read as itself: a true is not the number 1.
    @Test func aSettingIsReadAsItsOwnKind() throws {
        let fragment = #"{"settings":{"on":true,"count":1,"name":"\#(String(repeating: "x", count: 200))"}}"#
        let design = try #require(try JSONDecoder().decode(LampPresentationSlide.self, from: Self.json(design: fragment)).design)
        #expect(design.settings == ["on": .bool(true), "count": .number(1), "name": .text(String(repeating: "x", count: 200))])
        #expect(design.unreadable.isEmpty)
    }

    /// The design's frames are read as a composition's: one that isn't an
    /// object takes its place, and one with a field Lamp can't read keeps
    /// it as unreadable, as a frame does.
    @Test func theDrawnFramesAreReadAsACompositionsAre() throws {
        let fragment = #"{"still":"Assets/a.png","drawn":{"frames":[{"name":"a","x":0.1,"y":0.1,"width":0.5,"height":0.5,"align":7},3]}}"#
        let design = try #require(try JSONDecoder().decode(LampPresentationSlide.self, from: Self.json(design: fragment)).design)
        let frames = try #require(design.drawn?.frames)
        #expect(frames.count == 2)
        #expect(frames[0].name == "a" && frames[0].unreadable == ["align"])
        #expect(frames[1] == LampPresentationFrame())
        #expect(design.unreadable.isEmpty)
    }

    /// A still given in code that isn't safe is never drawn.
    @Test func anUnsafeStillIsNotDrawn() {
        #expect(LampPresentationSlideDesign(still: "../a.png").drawnStill == nil)
        #expect(LampPresentationSlideDesign(still: "Assets/a.png").drawnStill == "Assets/a.png")
        #expect(LampPresentationSlideDesign(page: "Assets/a.html").drawnStill == nil)
    }
}
