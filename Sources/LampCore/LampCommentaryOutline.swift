import Foundation
import LampModuleKit

/// Commentary pages arranged so a unit can be shown or served with the
/// headings above it, and folded into the rows a panel draws.
///
/// A module says where a unit sits in two ways. A unit with units under it
/// contains them, and its title belongs to each. A titled unit with no text
/// and nothing under it heads the units after it at its own level instead:
/// that is how NIC files the sub-headings inside a pericope.
///
/// One copy, for the agent and both apps' panels: the agent's was private,
/// and the phone (`ToolPanelView.commentaryItems`) and the Mac
/// (`CommentaryPiece.pieces`) each folded headings their own way, with three
/// meanings of "title only" between them.
///
/// Units are keyed by their ids' bytes (`LampExactID`), as SQLite holds
/// them: keyed by `String`, a parent whose id differed from a unit's only
/// in its Unicode form was taken for that unit.
public struct LampCommentaryOutline: Sendable {
    private var units: [LampExactID: LampCommentaryUnit] = [:]
    private var ancestors: [LampExactID: LampCommentaryAncestor] = [:]
    private var children: [LampExactID: [LampCommentaryUnit]] = [:]
    /// The parent each unit or ancestor held here names, by id
    /// (`LampCommentaryUnit.id`), as `node(_:)` reads it: a unit's own where
    /// the outline holds the unit, its ancestor's otherwise.
    private var parentLinks: [LampExactID: LampExactID] = [:]
    /// How many links in `parentLinks` name each parent.
    private var childCounts: [LampExactID: Int] = [:]

    public init() {}

    public init(_ page: LampCommentaryPage) {
        add(page)
    }

    /// Whether the unit has a body of its own: an introduction, a
    /// translation, a comment, footnotes, or blocks. Some commentaries keep
    /// their whole comment in a unit's notes, as the Mac's `hasBody` has it;
    /// a 2.3 body of an uncaptioned picture is blocks with no plain text. A
    /// unit with only those, read as title only, was a heading, or folded
    /// into a trail, and its body was hidden (found by Codex).
    public static func hasText(_ unit: LampCommentaryUnit) -> Bool {
        hasProse(unit) || isPresent(unit.footnotes, stored: unit.footnotesJSON) || unit.hasBlocks
    }

    /// Whether the unit has an introduction, a translation or a comment:
    /// its text less its notes, which is what a reader serving text serves.
    /// A unit's notes may not be its own: a container carries its whole
    /// source scope's, which in NIC runs to hundreds gathered from across a
    /// volume, and a 2.2 verse with no words of its own its chapter's or
    /// passage's.
    public static func hasProse(_ unit: LampCommentaryUnit) -> Bool {
        isPresent(unit.introduction, stored: unit.introductionJSON)
            || isPresent(unit.translation, stored: unit.translationJSON)
            || isPresent(unit.commentary, stored: unit.commentaryJSON)
    }

    /// Whether a text has words: its plain form, or where a unit built by
    /// hand gives only the stored column, that column's words, as the
    /// reader takes them. Read by the plain form alone, a titled unit given
    /// only `commentaryJSON` drew a body by its parts and folded away as
    /// title only.
    private static func isPresent(_ text: String?, stored json: String?) -> Bool {
        if let text { return isPresent(text) }
        guard let json else { return false }
        return isPresent(LampModuleText.plainText(fromJSONString: json, decodingEncodedSpans: true))
    }

    private static func isPresent(_ text: String?) -> Bool {
        !(text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// A titled unit with no text and nothing under it anywhere in its
    /// module, which heads the units after it at its own level. Its children
    /// are asked of the module, not the page: a 2.3 unit is filed by its own
    /// verse, and judged by the page, a passage whose only child is filed a
    /// chapter later was read as a heading over unrelated notes (found by
    /// Codex).
    public static func isHeading(_ unit: LampCommentaryUnit) -> Bool {
        !hasText(unit) && title(of: unit) != nil && !unit.hasChildren
    }

    /// The static `isHeading`, and no unit or ancestor this outline holds
    /// names the unit as its parent. A unit built by hand has no children by
    /// default, so trusting the flag alone took a titled parent for a
    /// heading over the units after it once its child was added.
    public func isHeading(_ unit: LampCommentaryUnit) -> Bool {
        Self.isHeading(unit) && childCounts[LampExactID(unit.id), default: 0] == 0
    }

    public mutating func add(_ page: LampCommentaryPage) {
        for unit in page.units { add(unit) }
        for ancestor in page.ancestors where ancestors[LampExactID(ancestor.id)] == nil {
            ancestors[LampExactID(ancestor.id)] = ancestor
            // A unit held under this id is what the outline reads it by.
            if units[LampExactID(ancestor.id)] == nil { link(ancestor.id, moduleID: ancestor.moduleID, to: ancestor.parentID) }
        }
    }

    /// Makes `parentID` the one parent `id` is linked to, in place of any
    /// before: seen first as an ancestor under one parent and then, from a
    /// refreshed page, as a unit under another, it kept both links, and the
    /// first parent read as containing it and was no heading.
    private mutating func link(_ id: String, moduleID: String, to parentID: String?) {
        if let old = parentLinks.removeValue(forKey: LampExactID(id)) {
            childCounts[old, default: 0] -= 1
            if childCounts[old] == 0 { childCounts[old] = nil }
        }
        guard let parentID else { return }
        let parent = LampExactID("\(moduleID):\(parentID)")
        parentLinks[LampExactID(id)] = parent
        childCounts[parent, default: 0] += 1
    }

    /// Adds a unit the outline does not hold. One whose id it holds is left
    /// out, as an ancestor is: replaced in `units` alone, a unit re-added
    /// under another parent was read under that parent while the indexes of
    /// children and parents kept the first.
    public mutating func add(_ unit: LampCommentaryUnit) {
        guard units[LampExactID(unit.id)] == nil else { return }
        units[LampExactID(unit.id)] = unit
        children[Self.level(unit.moduleID, book: unit.bookNumber, under: unit.parentID), default: []].append(unit)
        link(unit.id, moduleID: unit.moduleID, to: unit.parentID)
    }

    /// The titles above `unit`, outermost first: each unit it sits in, and
    /// the heading before it at each level. The units it sits in are found
    /// among the pages added and their ancestors, so a section in an earlier
    /// chapter is named; a heading is found only among the pages' units.
    public func sections(above unit: LampCommentaryUnit) -> [String] {
        var titles: [String] = []
        var visited = Set<LampExactID>()
        var node = Node(unit)
        while visited.insert(LampExactID(node.id)).inserted {
            if let heading = heading(before: node) { titles.append(heading) }
            guard let parent = parent(of: node) else { break }
            if let title = Self.title(parent.title) { titles.append(title) }
            node = parent
        }
        return titles.reversed()
    }

    /// A panel's rows: each unit, but a title-only unit followed by another
    /// that it is an ancestor of by `parent_id`, with no titled unit between
    /// them missing from `units`, folds into that unit's trail instead of
    /// taking a row of its own. Folding any two adjacent
    /// title-only units, as both apps did, made two sibling sections at one
    /// verse one outline trail, the first read as the second's parent (found
    /// by Codex, step 4).
    ///
    /// `units` are in the order they are drawn: the fold joins a unit to the
    /// one drawn after it, and an ancestor opens the first row drawn under it.
    ///
    /// Each row opens with the titles of its ancestors that `units` does not
    /// hold and no earlier row opened with (`Row.opening`), so a page, or a
    /// range of chapters, names each section it starts inside once, where
    /// its first unit under that section is drawn.
    public func rows(of units: [LampCommentaryUnit]) -> [Row] {
        var listed: [LampExactID: Node] = [:]
        for unit in units { listed[LampExactID(unit.id)] = Node(unit) }
        func listedParent(of node: Node) -> Node? {
            node.parentID.flatMap { id -> Node? in
                let key = LampExactID("\(node.moduleID):\(id)")
                return listed[key] ?? self.node(key)
            }
        }
        /// Whether `candidate` is an ancestor of `unit` with no titled unit
        /// between them that `units` lacks. Such a unit opens `unit`'s row,
        /// and the opening is drawn before the trail: folded past it, a
        /// section read with `includingEarlierPassages` was drawn below the
        /// subsection inside it.
        func foldsInto(_ candidate: LampCommentaryUnit, _ unit: LampCommentaryUnit) -> Bool {
            var visited = Set<LampExactID>()
            var node = listed[LampExactID(unit.id)] ?? Node(unit)
            while visited.insert(LampExactID(node.id)).inserted {
                guard let parent = listedParent(of: node) else { return false }
                if LampExactID.same(parent.id, candidate.id) { return true }
                if listed[LampExactID(parent.id)] == nil, Self.title(parent.title) != nil { return false }
                node = parent
            }
            return false
        }
        // The ancestors already opened with, by unit id: two units of one
        // title are two sections.
        var opened = Set<LampExactID>()
        func opening(of unit: LampCommentaryUnit) -> [String] {
            var titles: [String] = []
            var visited: Set<LampExactID> = [LampExactID(unit.id)]
            var node = listed[LampExactID(unit.id)] ?? Node(unit)
            while let parent = listedParent(of: node), visited.insert(LampExactID(parent.id)).inserted {
                if listed[LampExactID(parent.id)] == nil, opened.insert(LampExactID(parent.id)).inserted, let title = Self.title(parent.title) {
                    titles.append(title)
                }
                node = parent
            }
            return titles.reversed()
        }

        var rows: [Row] = []
        var trail: [LampCommentaryUnit] = []
        for (index, unit) in units.enumerated() {
            if index + 1 < units.count,
               Self.isTitleOnly(unit), Self.isTitleOnly(units[index + 1]),
               foldsInto(unit, units[index + 1]) {
                trail.append(unit)
                continue
            }
            rows.append(Row(unit: unit, trail: trail, opening: opening(of: unit)))
            trail = []
        }
        return rows
    }

    /// A unit as a panel draws it, with the title-only units above it that
    /// fold into its outline trail.
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String { unit.id }
        public let unit: LampCommentaryUnit
        /// Outermost first.
        public let trail: [LampCommentaryUnit]
        /// The titles of the unit's ancestors, by `parent_id`, that are not
        /// among the units the rows were made of and that no earlier row of
        /// them opened with, outermost first: the sections the rows start
        /// inside, drawn before the trail.
        public let opening: [String]

        public init(unit: LampCommentaryUnit, trail: [LampCommentaryUnit] = [], opening: [String] = []) {
            self.unit = unit
            self.trail = trail
            self.opening = opening
        }

        /// The trail's titles, outermost first.
        public var titles: [String] {
            trail.compactMap { LampCommentaryOutline.title($0.title) }
        }
    }

    /// A unit's place in the outline, whether a page holds it or it is one
    /// of a page's ancestors.
    private struct Node {
        let id: String
        let moduleID: String
        let parentID: String?
        let title: String?
        let bookNumber: Int
        let orderIndex: Int

        init(_ unit: LampCommentaryUnit) {
            id = unit.id
            moduleID = unit.moduleID
            bookNumber = unit.bookNumber
            parentID = unit.parentID
            title = unit.title
            orderIndex = unit.orderIndex
        }

        init(_ ancestor: LampCommentaryAncestor) {
            id = ancestor.id
            moduleID = ancestor.moduleID
            bookNumber = ancestor.bookNumber
            parentID = ancestor.parentID
            title = ancestor.title
            orderIndex = ancestor.orderIndex
        }
    }

    private func node(_ id: LampExactID) -> Node? {
        if let unit = units[id] { return Node(unit) }
        return ancestors[id].map(Node.init)
    }

    private func parent(of node: Node) -> Node? {
        node.parentID.flatMap { self.node(LampExactID("\(node.moduleID):\($0)")) }
    }

    private func heading(before node: Node) -> String? {
        (children[Self.level(node.moduleID, book: node.bookNumber, under: node.parentID)] ?? [])
            .filter { $0.orderIndex < node.orderIndex && isHeading($0) }
            .max { $0.orderIndex < $1.orderIndex }
            .flatMap { Self.title($0.title) }
    }

    /// Titled, and nothing of its own to say: a heading, or a unit that
    /// contains others.
    private static func isTitleOnly(_ unit: LampCommentaryUnit) -> Bool {
        !hasText(unit) && title(of: unit) != nil
    }

    private static func title(of unit: LampCommentaryUnit) -> String? {
        title(unit.title)
    }

    private static func title(_ title: String?) -> String? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return title
    }

    /// The units at one level: those under one parent, or a book's units
    /// under none. `order_index` numbers one volume, so a series' books are
    /// kept apart, or a Genesis heading was read above an Exodus note (found
    /// by Codex).
    private static func level(_ moduleID: String, book: Int, under parentID: String?) -> LampExactID {
        LampExactID("\(moduleID)\u{1F}\(book)\u{1F}\(parentID ?? "")")
    }
}
