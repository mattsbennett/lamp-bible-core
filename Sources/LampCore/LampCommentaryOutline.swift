import Foundation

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
public struct LampCommentaryOutline: Sendable {
    private var units: [String: LampCommentaryUnit] = [:]
    private var ancestors: [String: LampCommentaryAncestor] = [:]
    private var children: [String: [LampCommentaryUnit]] = [:]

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
        hasProse(unit) || isPresent(unit.footnotes) || unit.hasBlocks
    }

    /// Whether the unit has an introduction, a translation or a comment:
    /// its text less its notes, which is what a reader serving text serves.
    /// A unit's notes may not be its own: a container carries its whole
    /// source scope's, which in NIC runs to hundreds gathered from across a
    /// volume, and a 2.2 verse with no words of its own its chapter's or
    /// passage's.
    public static func hasProse(_ unit: LampCommentaryUnit) -> Bool {
        [unit.introduction, unit.translation, unit.commentary].contains(where: isPresent)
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

    public mutating func add(_ page: LampCommentaryPage) {
        for unit in page.units { add(unit) }
        for ancestor in page.ancestors where ancestors[ancestor.id] == nil {
            ancestors[ancestor.id] = ancestor
        }
    }

    public mutating func add(_ unit: LampCommentaryUnit) {
        guard units.updateValue(unit, forKey: unit.id) == nil else { return }
        children[Self.level(unit.moduleID, book: unit.bookNumber, under: unit.parentID), default: []].append(unit)
    }

    /// The titles above `unit`, outermost first: each unit it sits in, and
    /// the heading before it at each level. The units it sits in are found
    /// among the pages added and their ancestors, so a section in an earlier
    /// chapter is named; a heading is found only among the pages' units.
    public func sections(above unit: LampCommentaryUnit) -> [String] {
        var titles: [String] = []
        var visited = Set<String>()
        var node = Node(unit)
        while visited.insert(node.id).inserted {
            if let heading = heading(before: node) { titles.append(heading) }
            guard let parent = parent(of: node) else { break }
            if let title = Self.title(parent.title) { titles.append(title) }
            node = parent
        }
        return titles.reversed()
    }

    /// A panel's rows: each unit, but a title-only unit followed by another
    /// that it is an ancestor of by `parent_id` folds into that unit's
    /// trail instead of taking a row of its own. Folding any two adjacent
    /// title-only units, as both apps did, made two sibling sections at one
    /// verse one outline trail, the first read as the second's parent (found
    /// by Codex, step 4).
    public func rows(of units: [LampCommentaryUnit]) -> [Row] {
        var listed: [String: Node] = [:]
        for unit in units { listed[unit.id] = Node(unit) }
        func isAncestor(_ candidate: LampCommentaryUnit, of unit: LampCommentaryUnit) -> Bool {
            var visited = Set<String>()
            var node = listed[unit.id] ?? Node(unit)
            while visited.insert(node.id).inserted {
                guard let parent = node.parentID.flatMap({ id -> Node? in
                    let key = "\(node.moduleID):\(id)"
                    return listed[key] ?? self.node(key)
                }) else { return false }
                if parent.id == candidate.id { return true }
                node = parent
            }
            return false
        }

        var rows: [Row] = []
        var trail: [LampCommentaryUnit] = []
        for (index, unit) in units.enumerated() {
            if index + 1 < units.count,
               Self.isTitleOnly(unit), Self.isTitleOnly(units[index + 1]),
               isAncestor(unit, of: units[index + 1]) {
                trail.append(unit)
                continue
            }
            rows.append(Row(unit: unit, trail: trail))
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

        public init(unit: LampCommentaryUnit, trail: [LampCommentaryUnit] = []) {
            self.unit = unit
            self.trail = trail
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

    private func node(_ id: String) -> Node? {
        if let unit = units[id] { return Node(unit) }
        return ancestors[id].map(Node.init)
    }

    private func parent(of node: Node) -> Node? {
        node.parentID.flatMap { self.node("\(node.moduleID):\($0)") }
    }

    private func heading(before node: Node) -> String? {
        (children[Self.level(node.moduleID, book: node.bookNumber, under: node.parentID)] ?? [])
            .filter { $0.orderIndex < node.orderIndex && Self.isHeading($0) }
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
    private static func level(_ moduleID: String, book: Int, under parentID: String?) -> String {
        "\(moduleID)\u{1F}\(book)\u{1F}\(parentID ?? "")"
    }
}
