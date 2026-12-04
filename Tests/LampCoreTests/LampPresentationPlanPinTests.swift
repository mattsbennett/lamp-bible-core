import Foundation
import Testing
@testable import LampCore

/// What the shared plan getters answer, held line for line: `plan`,
/// `composedPlan`, `layoutReading`, `attribution`, `revealPlan`,
/// `layoutProjection` and `playedClip`, for the validator pin's decks, the stack test's
/// worst slide, and every layout in each of its forms and one it hasn't,
/// arranged and not. Written
/// from the getters before their Debug frames were cut down (record 0145),
/// so that work could be shown to change no answer. A change to a rule
/// changes this file on purpose; anything else that changes it is a
/// regression.
///
/// Sets and dictionaries are written sorted, so the text doesn't depend on
/// a process's hashing, and a field at nothing, empty or false is left out.
/// A block is written as its ID and kind, and a hash of all of it where it
/// isn't the slide's own block of that ID unchanged; a slide as its layout,
/// variant and blocks, with a hash of all of it. On a mismatch the answer
/// is written to the temporary directory, to diff.
struct LampPresentationPlanPinTests {
    static let expectationURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/LampPresentationPlanPin.txt")

    @Test func theGettersAnswersArePinned() throws {
        let actual = try Self.slides().map { name, slide in
            Self.answers(of: slide, named: name)
        }.joined(separator: "\n\n") + "\n"
        let expected = (try? String(contentsOf: Self.expectationURL, encoding: .utf8)) ?? ""
        let actualURL = FileManager.default.temporaryDirectory.appendingPathComponent("LampPresentationPlanPin.actual.txt")
        if actual != expected {
            try? actual.write(to: actualURL, atomically: true, encoding: .utf8)
        }
        let actualLines = actual.split(separator: "\n", omittingEmptySubsequences: false)
        let expectedLines = expected.split(separator: "\n", omittingEmptySubsequences: false)
        let first = Array(zip(actualLines, expectedLines)).firstIndex { $0 != $1 } ?? min(actualLines.count, expectedLines.count)
        #expect(
            actual == expected,
            "the getters' answers are at \(actualURL.path); first difference at line \(first + 1): expected \(first < expectedLines.count ? String(expectedLines[first]) : "nothing"), got \(first < actualLines.count ? String(actualLines[first]) : "nothing")"
        )
    }

    /// The slides reach what the pin is for: arranged and laid-out slides,
    /// a held picture and a refused one, a reveal in steps, and passages
    /// paired with citations.
    @Test func thePinnedSlidesReachTheGettersBranches() throws {
        let slides = try Self.slides().map(\.1)
        let composed = slides.compactMap(\.composedPlan)
        #expect(composed.count > 40 && slides.count - composed.count > 40, "\(composed.count) of \(slides.count)")
        #expect(composed.contains { $0.heldPicture != nil })
        #expect(composed.contains { !$0.refusals.isEmpty })
        #expect(slides.contains { !$0.revealPlan.units.isEmpty })
        #expect(slides.contains { $0.composedPlan?.heldPicture != nil && $0.playedClip != nil })
        #expect(slides.contains { $0.composedPlan == nil && $0.playedClip != nil })
        #expect(slides.contains { $0.attribution.groups.contains { $0.citation != nil && !$0.quotations.isEmpty } })
        #expect(slides.contains { $0.composedPlan != nil && $0.layoutReading.layout != $0.layout })
        #expect(Set(slides.map(\.layout)) == Set(LampPresentationSlideLayout.allCases))
    }

    // MARK: - The answers

    static func answers(of slide: LampPresentationSlide, named name: String) -> String {
        let own = Dictionary(slide.blocks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func render(_ value: Any) -> String { Self.render(value, own: own) }
        return [
            "# \(name)",
            "plan \(render(slide.plan))",
            "composedPlan \(render(slide.composedPlan as Any))",
            "layoutReading \(render(slide.layoutReading))",
            "attribution \(render(slide.attribution))",
            "revealPlan \(render(slide.revealPlan))",
            "layoutProjection \(render(slide.layoutProjection))",
            "playedClip \(render(slide.playedClip as Any))",
        ].joined(separator: "\n")
    }

    /// `value` as one line of text that depends only on its contents, a
    /// block the slide's `own` unchanged by its ID and kind alone.
    static func render(_ value: Any, own: [String: LampPresentationBlock]) -> String {
        func render(_ value: Any) -> String { Self.render(value, own: own) }
        if let block = value as? LampPresentationBlock {
            return own[block.id] == block
                ? "<\(block.id) \(block.kind.rawValue)>" : "<\(block.id) \(block.kind.rawValue) #\(hash(block))>"
        }
        if let frame = value as? LampPresentationFrame {
            return "<frame \(frame.name ?? "nil") #\(hash(frame))>"
        }
        if let slide = value as? LampPresentationSlide {
            // Its hash holds its blocks whole.
            let blocks = slide.blocks.map { "\($0.id) \($0.kind.rawValue)" }.joined(separator: ", ")
            return "<slide \(slide.layout.rawValue) \(slide.variant?.rawValue ?? "nil") [\(blocks)] "
                + "composition \(slide.composition == nil ? "nil" : "set") #\(hash(slide))>"
        }
        if let string = value as? String { return string.debugDescription }
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .optional:
            return mirror.children.first.map { render($0.value) } ?? "nil"
        case .collection:
            return "[" + mirror.children.map { render($0.value) }.joined(separator: ", ") + "]"
        case .set:
            return "{" + mirror.children.map { render($0.value) }.sorted().joined(separator: ", ") + "}"
        case .dictionary:
            return "[" + mirror.children.map { child -> String in
                let pair = Mirror(reflecting: child.value).children.map(\.value)
                return "\(render(pair[0])): \(render(pair[1]))"
            }.sorted().joined(separator: ", ") + "]"
        case .enum:
            guard let payload = mirror.children.first else { return ".\(value)" }
            return ".\(payload.label ?? "?")(\(render(payload.value)))"
        case .struct, .class, .tuple:
            // A field left at nothing, empty or false is left out: any
            // change to it still changes the text.
            let fields = mirror.children.compactMap { child -> String? in
                let rendered = render(child.value)
                return ["nil", "[]", "{}", "false"].contains(rendered) ? nil : "\(child.label ?? "_"): \(rendered)"
            }
            return "{" + fields.joined(separator: ", ") + "}"
        default:
            return "\(value)"
        }
    }

    /// FNV-1a of `value` encoded with its keys sorted.
    static func hash<Value: Encodable>(_ value: Value) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(value)) ?? Data()
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in data {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16)
    }

    // MARK: - The slides

    static func slides() throws -> [(String, LampPresentationSlide)] {
        var slides: [(String, LampPresentationSlide)] = []
        for (deckIndex, deck) in try LampPresentationDeckValidatorPinTests.decks().enumerated() {
            for (slideIndex, slide) in deck.slides.enumerated() {
                slides.append(("pin deck \(deckIndex) slide \(slideIndex) \(slide.id)", slide))
            }
        }
        #if DEBUG
        slides.append(("worst", LampPresentationDeckValidatorStackTests.worstSlide))
        #endif
        for layout in LampPresentationSlideLayout.allCases {
            // None, each the layout has a form of, and one it hasn't, which
            // draws it plain.
            let forms = LampPresentationSlideVariant.allCases.filter { $0 != .none && $0.layouts.contains(layout) }
            let variants: [LampPresentationSlideVariant?] = [nil] + forms + [forms.contains(.word) ? .comparison : .word]
            for variant in variants {
                for (setName, blocks) in blockSets {
                    let name = "\(layout.rawValue) \(variant?.rawValue ?? "nil") \(setName)"
                    let laidOut = LampPresentationSlide(
                        id: name, layout: layout, blocks: blocks, reveal: setName == "rich" ? .stepwise : nil,
                        revealsEmphasis: true, variant: variant
                    )
                    slides.append((name, laidOut))
                    for (arrangement, composition, frames) in arrangements {
                        var arranged = laidOut
                        arranged.id = "\(name) \(arrangement)"
                        arranged.reveal = .stepwise
                        arranged.composition = composition
                        for index in arranged.blocks.indices {
                            arranged.blocks[index].frame = frames[arranged.blocks[index].id]
                        }
                        slides.append((arranged.id, arranged))
                    }
                }
            }
        }
        return slides
    }

    static func block(
        _ id: String, _ kind: LampPresentationBlockKind, _ text: String = "",
        _ change: (inout LampPresentationBlock) -> Void = { _ in }
    ) -> LampPresentationBlock {
        var block = LampPresentationBlock(id: id, kind: kind, text: text)
        change(&block)
        return block
    }

    /// Blocks in a stored order that pairs passages with citations, with a
    /// picture beside, a chart, two captions, two pictures behind and words
    /// a layout leaves out.
    static let blockSets: [(String, [LampPresentationBlock])] = {
        let chart = LampPresentationChart(
            source: .init(strongs: "G26", translationID: "BSB"), by: .book,
            values: [.init(label: "John", value: 7), .init(label: "Romans", value: 9)]
        )
        let picture = block("img", .image) { $0.assetPath = "Assets/img.jpg"; $0.altText = "img" }
        let behind = block("bg", .image) { $0.assetPath = "Assets/bg.jpg"; $0.altText = "bg"; $0.placement = .background }
        let behind2 = block("bg2", .image) { $0.assetPath = "Assets/bg2.jpg"; $0.altText = "bg2"; $0.placement = .background }
        let rich = [
            block("t", .title, "Heading"),
            block("st", .subtitle, "Under it"),
            block("gloss", .body, "A gloss") { $0.emphasis = [.init(text: "gloss")] },
            block("q1", .quotation, "Blessed are the poor in spirit"),
            block("c1", .citation, "Matthew 5:3"),
            block("s1", .scripture, "In the beginning"),
            block("s2", .scripture, "was the Word"),
            block("c2", .citation, "John 1:1"),
            block("t2", .title, "A second heading"),
            block("list", .body, "One\nTwo\nThree") { $0.listStyle = .unordered },
            block("blank", .body, "   "),
            picture,
            block("cap", .caption, "A caption"),
            block("chart", .chart, "Love by book") { $0.chart = chart },
            behind,
            behind2,
            block("cap2", .caption, "A second caption, naming no frame"),
            block("c3", .citation, "A citation alone"),
        ]
        let sparse = [
            block("t", .title, "Heading"),
            block("q1", .quotation, "Blessed are you who are poor"),
            block("c1", .citation, "Luke 6:20"),
            behind,
            block("cap", .caption, "Photograph, a credit"),
        ]
        // Its picture plays a clip on a click.
        let pictured = [
            block("st", .subtitle, "Beside a picture"),
            block("img", .image) { $0.assetPath = "Assets/img.jpg"; $0.altText = "img"; $0.clip = .init(source: "Assets/img.mp4") },
            block("cap", .caption, "A caption"),
            block("c1", .citation, "A citation before any passage"),
            block("gloss", .body, "Words"),
            block("chart", .chart, "Love by book") { $0.chart = chart },
        ]
        return [("rich", rich), ("sparse", sparse), ("pictured", pictured)]
    }()

    /// Frames, and the frame each block names: two of words with the
    /// picture held beside them, the same with a rule on the picture's
    /// frame reaching the words', the picture's frame over the words', and
    /// the picture in a frame the slide doesn't draw.
    static let arrangements: [(String, LampPresentationComposition, [String: String])] = {
        let words = ["t": "a", "st": "a", "q1": "a", "c1": "b", "s1": "b", "c3": "a", "gloss": "b"]
        func merged(_ more: [String: String]) -> [String: String] { words.merging(more) { _, new in new } }
        return [
            (
                "held",
                LampPresentationComposition(frames: [
                    .init(name: "a", x: 0.05, y: 0.1, width: 0.28, height: 0.8),
                    .init(name: "b", x: 0.35, y: 0.1, width: 0.28, height: 0.8),
                    .init(name: "pic", x: 0.65, y: 0.1, width: 0.32, height: 0.8),
                ]),
                merged(["img": "pic", "chart": "pic", "cap": "pic"])
            ),
            (
                "ruled",
                LampPresentationComposition(frames: [
                    .init(name: "a", x: 0.05, y: 0.1, width: 0.28, height: 0.8),
                    .init(name: "b", x: 0.35, y: 0.1, width: 0.28, height: 0.8),
                    .init(name: "pic", x: 0.65, y: 0.1, width: 0.32, height: 0.8, rule: .init(weight: 8)),
                ]),
                merged(["img": "pic", "cap": "pic"])
            ),
            (
                "overlapping",
                LampPresentationComposition(frames: [
                    .init(name: "a", x: 0.05, y: 0.1, width: 0.5, height: 0.8),
                    .init(name: "b", x: 0.6, y: 0.1, width: 0.35, height: 0.4),
                    .init(name: "pic", x: 0.4, y: 0.5, width: 0.5, height: 0.4),
                ]),
                merged(["img": "pic", "cap": "b"])
            ),
            (
                "undrawn",
                LampPresentationComposition(frames: [
                    .init(name: "a", x: 0.05, y: 0.1, width: 0.4, height: 0.8),
                    .init(name: "b", x: 0.5, y: 0.1, width: 0.4, height: 0.8),
                ]),
                merged(["img": "nowhere", "list": "c"])
            ),
        ]
    }()
}
