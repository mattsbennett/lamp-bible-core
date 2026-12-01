import Foundation
import LampModuleKit

/// One book's front-matter sections as an outline: what a reader lists,
/// titles its entry by, shows above and below a section, and steps through.
/// The one copy of these rules for both apps (0108).
///
/// Built from `LampCommentaryReader.frontMatterSections`, in its order. A
/// section id is compared by its bytes (`LampExactID`), as SQLite and the
/// compiler compare it, so two ids differing only in their Unicode form are
/// two sections; of an id given twice, the first is the one found.
public struct LampCommentaryFrontMatterContents: Equatable, Sendable {
    /// Every section, nested ones included, in the reader's order.
    public let sections: [LampCommentaryFrontMatterSection]
    /// Each section's place in `sections`, by its id's bytes; the first of
    /// an id given twice.
    private let indexByID: [LampExactID: Int]

    public init(sections: [LampCommentaryFrontMatterSection]) {
        self.sections = sections
        var indexByID: [LampExactID: Int] = [:]
        for (index, section) in sections.enumerated() where indexByID[LampExactID(section.sectionID)] == nil {
            indexByID[LampExactID(section.sectionID)] = index
        }
        self.indexByID = indexByID
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.sections == rhs.sections
    }

    /// The sections at the top: under none, or under one not among these
    /// sections, by its id's bytes, whether the module lacks it or it is
    /// filed elsewhere. Such a section keeps its stored `depth`: indent by
    /// `ancestors(of:).count`, which follows this outline.
    public var topSections: [LampCommentaryFrontMatterSection] {
        sections.filter { section in section.parentSectionID.map { self.section($0) == nil } ?? true }
    }

    /// What a reader's entry into the front matter reads: nil with no
    /// sections, the only top-level section's title, or "Front Matter"
    /// where there are several.
    public var entryTitle: String? {
        guard !sections.isEmpty else { return nil }
        let tops = topSections
        return tops.count == 1 ? tops[0].title : "Front Matter"
    }

    /// The section the entry opens: the only top-level one's id; nil where
    /// there are none or several, which open as a list.
    public var entrySectionID: String? {
        let tops = topSections
        return tops.count == 1 ? tops[0].sectionID : nil
    }

    /// The section of this id, by its bytes.
    public func section(_ sectionID: String) -> LampCommentaryFrontMatterSection? {
        indexByID[LampExactID(sectionID)].map { sections[$0] }
    }

    /// The sections `sectionID` sits under, outermost first. A parent chain
    /// that comes back on itself ends before the section it would repeat,
    /// and one naming a section not here ends there.
    public func ancestors(of sectionID: String) -> [LampCommentaryFrontMatterSection] {
        indexByID[LampExactID(sectionID)].map(ancestors(ofIndex:)) ?? []
    }

    /// The sections above the one at `index`, outermost first, by its own
    /// parent: a second section of an id the first holds sits where its own
    /// parent puts it. Each parent is found by its id, the first of an id;
    /// the walk ends at a row it has already passed, so two rows of one id
    /// are not taken for a loop.
    private func ancestors(ofIndex index: Int) -> [LampCommentaryFrontMatterSection] {
        var chain: [LampCommentaryFrontMatterSection] = []
        var seen: Set<Int> = [index]
        var parent = sections[index].parentSectionID
        while let id = parent, let found = indexByID[LampExactID(id)], seen.insert(found).inserted {
            chain.append(sections[found])
            parent = sections[found].parentSectionID
        }
        return chain.reversed()
    }

    /// Every section under `sectionID`, nested ones too, in the reader's
    /// order; with nil, all of them.
    public func below(_ sectionID: String?) -> [LampCommentaryFrontMatterSection] {
        guard let sectionID else { return sections }
        let parent = LampExactID(sectionID)
        return sections.indices.filter { index in
            ancestors(ofIndex: index).contains { LampExactID($0.sectionID) == parent }
        }.map { sections[$0] }
    }

    /// The sections before and after `sectionID` in the reader's order;
    /// both nil where there is no such section.
    public func neighbours(
        of sectionID: String
    ) -> (previous: LampCommentaryFrontMatterSection?, next: LampCommentaryFrontMatterSection?) {
        guard let index = indexByID[LampExactID(sectionID)] else { return (nil, nil) }
        return (
            index > sections.startIndex ? sections[index - 1] : nil,
            index + 1 < sections.endIndex ? sections[index + 1] : nil
        )
    }
}
