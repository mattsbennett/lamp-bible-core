import Foundation
import Testing
@testable import LampCore

/// Type tokens (record 0066): how each layer falls back to the one before,
/// what Lamp draws of a value, and what the validator says of the rest.
struct LampPresentationTypeTests {
    @Test func eachLayerFallsBackToTheOneBefore() {
        let deck = LampPresentationTypeTokens(
            heading: .init(weight: "semibold", textCase: "uppercase", tracking: 0.1),
            body: .init(weight: "medium", leading: 0.3),
            scale: 2
        )
        let slide = LampPresentationTypeTokens(heading: .init(tracking: 0.05), citation: .init(weight: "semibold"))
        let frame = LampPresentationTypeTokens(heading: .init(textCase: "none", tracking: 9), body: .init(weight: "bold"), scale: 1.2)
        let type = LampPresentationResolvedType(deck, slide, frame)
        #expect(type.heading == .init(weight: .semibold, textCase: .none, tracking: 0.25))
        // A weight a passage isn't set in leaves the slide's or deck's.
        #expect(type.body == .init(weight: .medium, leading: 0.3))
        #expect(type.citation.weight == .semibold)
        #expect(type.scale == 1.2)
        // Without the frame, the slide's laid over the deck's.
        let plain = LampPresentationResolvedType(deck, slide)
        #expect(plain.heading == .init(weight: .semibold, textCase: .uppercase, tracking: 0.05))
        #expect(plain.scale == 2)
    }

    @Test func noTypeIsLampsOwnAndAnEmptyTypeIsTooAndAnUnknownValueReadsAsTheDefault() {
        #expect(LampPresentationResolvedType() == .standard)
        #expect(LampPresentationResolvedType(nil) == .standard)
        #expect(LampPresentationResolvedType(LampPresentationTypeTokens()) == .standard)
        #expect(LampPresentationResolvedType(.init(heading: .init(), body: .init(), citation: .init())) == .standard)
        #expect(LampPresentationResolvedType.standard.body.leading == 0.12)
        #expect(LampPresentationResolvedType.standard.scale == LampPresentationComposition.headingScale)
        #expect(LampPresentationResolvedType.standard.heading.weight == nil)
        let unknown = LampPresentationResolvedType(.init(
            heading: .init(weight: "black", textCase: "title", tracking: .nan),
            body: .init(weight: "thin", leading: .infinity),
            scale: .nan
        ))
        #expect(unknown == .standard)
        // Out of range, clamped.
        let clamped = LampPresentationResolvedType(.init(
            heading: .init(tracking: -1), body: .init(leading: 2), citation: .init(tracking: 1), scale: 9
        ))
        #expect(clamped.heading.tracking == -0.02 && clamped.citation.tracking == 0.25)
        #expect(clamped.body.leading == 0.5 && clamped.scale == 3.5)
        #expect(LampPresentationResolvedType(.init(scale: 0.2)).scale == 1)
    }

    /// Case is for headings, labels and citations only: never a passage,
    /// where uppercase would erase LORD and Lord.
    @Test func aPassageIsNeverSetInCapitals() {
        for textCase in LampPresentationTypeCase.allCases {
            let type = LampPresentationResolvedType(.init(
                heading: .init(textCase: textCase.rawValue), body: .init(textCase: textCase.rawValue),
                label: .init(textCase: textCase.rawValue), citation: .init(textCase: textCase.rawValue)
            ))
            #expect(type.body.textCase == .none)
            #expect(type.heading.textCase == textCase && type.citation.textCase == textCase)
            #expect(type.label.textCase == textCase)
        }
        for kind in [LampPresentationBlockKind.scripture, .quotation, .body] {
            #expect(LampPresentationTypeRole(kind) == .body)
        }
        // A subtitle and a caption are labels, the author's words about a
        // passage (record 0104).
        for kind in [LampPresentationBlockKind.subtitle, .caption] {
            #expect(LampPresentationTypeRole(kind) == .label)
        }
        #expect(LampPresentationTypeCase.uppercase.shown("the LORD is my shepherd") == "THE LORD IS MY SHEPHERD")
        #expect(LampPresentationTypeCase.smallCaps.shown("Lord") == "Lord")
    }

    /// A label is set as the body is until the type gives it its own: the
    /// body's weight and leading, which are all the body draws, and never a
    /// case or spacing the body was given and doesn't draw. What a label
    /// gives stands over the body's, layer by layer (record 0104).
    @Test func aLabelIsSetAsTheBodyIsUntilTheTypeGivesItItsOwn() {
        let deck = LampPresentationTypeTokens(body: .init(weight: "medium", textCase: "uppercase", tracking: 0.1, leading: 0.3))
        let inherited = LampPresentationResolvedType(deck)
        #expect(inherited.label == .init(weight: .medium, leading: 0.3))
        #expect(inherited.label == inherited.body)
        // No type at all: the label is Lamp's own body, as subtitles and
        // captions were set before.
        #expect(LampPresentationResolvedType.standard.label == LampPresentationResolvedType.standard.body)

        let slide = LampPresentationTypeTokens(label: .init(textCase: "small-caps", tracking: 0.08))
        let frame = LampPresentationTypeTokens(label: .init(weight: "semibold", tracking: 9, leading: 0.05))
        let laid = LampPresentationResolvedType(deck, slide, frame)
        #expect(laid.label == .init(weight: .semibold, textCase: .smallCaps, tracking: 0.25, leading: 0.05))
        // The body keeps its own, untouched by the label's.
        #expect(laid.body == .init(weight: .medium, leading: 0.3))
        // A weight a label isn't set in falls back to the body's.
        let heavy = LampPresentationResolvedType(deck, .init(label: .init(weight: "bold")))
        #expect(heavy.label.weight == .medium)
        #expect(LampPresentationTypeWeight.semibold.emphasis(as: .label) == .bold)
    }

    /// Emphasis is drawn a step heavier than the words around it at every
    /// weight a passage or citation may be given, written or not, so it
    /// never rests on colour alone.
    @Test func emphasisIsHeavierThanThePassageAtEveryWeight() {
        for role in [LampPresentationTypeRole.body, .label, .citation] {
            for written in LampPresentationTypeWeight.allCases.map(\.rawValue) + ["unknown"] {
                var tokens = LampPresentationTypeTokens()
                tokens[role] = .init(weight: written)
                let drawn = LampPresentationResolvedType(tokens)[role].weight ?? (role == .citation ? .medium : .regular)
                #expect(drawn.emphasis(as: role) > drawn, "\(role) at \(written)")
            }
        }
        // A passage or citation goes no heavier than semibold, so its
        // emphasis is bold, as it always was; in a heading too.
        for weight in ["bold", "heavy"] {
            #expect(LampPresentationResolvedType(.init(body: .init(weight: weight), citation: .init(weight: weight))).body.weight == nil)
            #expect(LampPresentationResolvedType(.init(citation: .init(weight: weight))).citation.weight == nil)
        }
        for weight in LampPresentationTypeRole.body.weights {
            #expect(weight.emphasis(as: .body) == .bold && weight.emphasis(as: .citation) == .bold)
        }
        #expect(LampPresentationTypeWeight.regular.emphasis(as: .body) == .bold)
        #expect(LampPresentationTypeWeight.heavy.emphasis(as: .heading) == .bold)
    }

    @Test func decodingIsLenientAndRemembersWhatItCouldNotRead() throws {
        let json = #"{"heading":{"weight":5,"case":"uppercase","tracking":true,"later":1},"body":"plain","citation":{"leading":"x"},"label":{"case":"small-caps","tracking":"x"},"scale":"big","newer":[1]}"#
        let tokens = try JSONDecoder().decode(LampPresentationTypeTokens.self, from: Data(json.utf8))
        #expect(tokens.unreadable == ["body", "scale"])
        #expect(tokens.label?.textCase == "small-caps" && tokens.label?.unreadable == ["tracking"])
        // Written back, so a re-save keeps it.
        let resaved = try JSONDecoder().decode(
            LampPresentationTypeTokens.self, from: JSONEncoder().encode(LampPresentationTypeTokens(label: .init(textCase: "uppercase")))
        )
        #expect(resaved.label?.textCase == "uppercase")
        #expect(tokens.heading?.unreadable == ["weight", "tracking"])
        #expect(tokens.heading?.textCase == "uppercase")
        #expect(tokens.citation?.unreadable == ["leading"])
        let written = String(decoding: try JSONEncoder().encode(tokens), as: UTF8.self)
        #expect(!written.contains("unreadable") && written.contains(#""case":"uppercase""#))
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(LampPresentationTypeTokens.self, from: Data("[1]".utf8))
        }
    }

    @Test func theValidatorWarnsOfTypeItDrawsOtherwiseAndNeverErrs() throws {
        var theme = LampPresentationTheme.lampDark
        theme.type = .init(
            heading: .init(weight: "black", textCase: "title", tracking: 0.4),
            body: .init(weight: "bold", textCase: "uppercase", tracking: 0.1, leading: 0.8),
            // A label takes a case, spacing and leading; not a bold weight.
            label: .init(weight: "bold", textCase: "small-caps", tracking: 0.1, leading: 0.9),
            citation: .init(weight: "medium", textCase: "small-caps", leading: 0.2),
            scale: 4
        )
        let slide = LampPresentationSlide(
            layout: .titleAndBody,
            blocks: [.init(kind: .title, text: "Heading", frame: "f")],
            composition: .init(frames: [.init(name: "f", x: 0, y: 0, width: 0.5, height: 0.5, type: .init(scale: 0.5))]),
            theme: .init(type: .init(heading: .init(weight: "heavy"), citation: .init(tracking: -0.5)))
        )
        let issues = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", theme: theme, slides: [slide]))
        #expect(issues.allSatisfy { $0.severity == .warning })
        #expect(Set(issues.map(\.path)) == [
            "theme.type.heading.weight", "theme.type.heading.case", "theme.type.heading.tracking",
            "theme.type.body.weight", "theme.type.body.case", "theme.type.body.tracking", "theme.type.body.leading",
            "theme.type.label.weight", "theme.type.label.leading",
            "theme.type.citation.leading", "theme.type.scale",
            "slides[0].theme.type.citation.tracking",
            "slides[0].composition.frames[0].type.scale",
        ])
        let body = issues.first { $0.path == "theme.type.body.case" }
        #expect(body?.message.contains("LORD") == true && body?.message.contains("label") == true)
        #expect(issues.first { $0.path == "theme.type.scale" }?.message.contains("from 1 to 3.5; this is set at 3.5") == true)

        // A frame's type that isn't an object reads as none, said so.
        let json = #"{"id":"s","layout":"title","speakerNotes":"","isHidden":false,"blocks":[{"id":"b","kind":"title","text":"Hi"}],"composition":{"frames":[{"name":"f","x":0,"y":0,"width":1,"height":1,"type":"bold"}]}}"#
        let read = try JSONDecoder().decode(LampPresentationSlide.self, from: Data(json.utf8))
        #expect(read.composition?.frames[0].type == nil)
        #expect(read.composition?.frames[0].unreadable == ["type"])
        let said = LampPresentationDeckValidator.validate(LampPresentationDeck(title: "D", slides: [read])).map(\.path)
        #expect(said == ["slides[0].composition.frames[0].type"])
    }

    @Test func switchingToOneOfLampsThemesKeepsTheDecksType() {
        var current = LampPresentationTheme.lampDark
        current.type = .init(heading: .init(textCase: "uppercase"))
        #expect(LampPresentationTheme.parchment.applied(over: current).type == current.type)
    }
}
