import Foundation

/// Goes through a view step by step, up and down, and remembers where it is, which categories are open and
/// what is selected. Make one with `Database.navigate`.
///
/// Steps go to rows that are open, as somebody sees them on the screen. They return the row it is at then, or nil if
/// there is none: in that case it stays where it was.
public final class ViewNavigator: Sendable {
    public enum Only: String, Encodable, Sendable { case categories, documents }
    let core: ViewWalk
    init(core: ViewWalk) { self.core = core }

    /// Brings the rows up to date, and tells how many documents are different. Until then everything stays as it was,
    /// unless somebody else looks at the same view. It stays at its row, also if others came before it.
    @discardableResult public func update() async throws -> (added: Int, removed: Int) { try await core.update() }

    // MARK: Steps

    /// The row it is at. Nil at the beginning, before the first step.
    public func current() async throws -> ViewRow? { try await core.row("current") }
    public func first() async throws -> ViewRow? { try await core.row("first") }
    public func last() async throws -> ViewRow? { try await core.row("last") }
    public func next() async throws -> ViewRow? { try await core.row("next") }
    public func previous() async throws -> ViewRow? { try await core.row("prev") }
    /// On the same level, also if the category is open.
    public func nextSibling() async throws -> ViewRow? { try await core.row("nextSibling") }
    public func previousSibling() async throws -> ViewRow? { try await core.row("prevSibling") }
    public func parent() async throws -> ViewRow? { try await core.row("parent") }
    /// Also if the category is closed.
    public func firstChild() async throws -> ViewRow? { try await core.row("firstChild") }
    public func lastChild() async throws -> ViewRow? { try await core.row("lastChild") }
    public func nextSelected() async throws -> ViewRow? { try await core.row("nextSelected") }
    public func previousSelected() async throws -> ViewRow? { try await core.row("prevSelected") }
    /// To a `place` such as `2.1.4`, also below closed categories.
    public func go(to place: String) async throws -> ViewRow? { try await core.row("goTo", ["place": .string(place)]) }

    // MARK: Rows, without going there

    public func row(at place: String) async throws -> ViewRow? { try await core.row("at", ["place": .string(place)]) }
    /// By the values on the way to it, such as `["Spain", "Madrid"]`, or `[2026, 1]`.
    public func category(_ path: [JSON]) async throws -> ViewRow? { try await core.row("findCategory", ["path": .array(path)]) }
    /// What all rows together are: its `totals` and `descendants` are those of the view.
    public func root() async throws -> ViewRow {
        guard let row = try await core.row("root") else { throw MindooError.Failed(reason: "the view has no root") }
        return row
    }
    /// What is directly below a category, or at the top, whether it is open or not. All at once: for very many use `read`.
    public func children(of row: ViewRow? = nil) async throws -> [ViewRow] { try await core.ask("children", ["of": below(row)]) }
    /// Those of the categories below another one, or at the top, that have these values.
    public func categories(of row: ViewRow? = nil, _ keys: ViewKeys) async throws -> [ViewRow] { try await children(row, true, keys) }
    /// Those of the documents directly below a category, or at the top, that have these values in the first sorted column.
    public func documents(of row: ViewRow? = nil, _ keys: ViewKeys) async throws -> [ViewRow] { try await children(row, false, keys) }
    /// Everywhere a document is in the view.
    public func rows(of document: ViewRow.Entry) async throws -> [ViewRow] { try await core.ask("places", ["document": json(document)]) }

    // MARK: Many rows

    /// Goes on by so many rows, 1,000 at most, and returns them. Fewer: that was the end.
    public func read(_ count: Int, backwards: Bool = false, selectedOnly: Bool = false, withCurrent: Bool = false) async throws -> [ViewRow] {
        try await core.ask("read", ["count": .number(Double(max(0, count))), "backwards": .bool(backwards), "selectedOnly": .bool(selectedOnly),
                                    "withCurrent": .bool(withCurrent)])
    }
    /// All open rows from the first one down, or from the last one up. It moves along, a page ahead.
    public func rows(backwards: Bool = false, selectedOnly: Bool = false) -> AsyncThrowingStream<ViewRow, Error> {
        let state = Ahead()
        return AsyncThrowingStream {
            if state.rows.isEmpty && !state.isOver {
                let isFirst = !state.hasBegun
                state.hasBegun = true
                if isFirst, try await (backwards ? self.last() : self.first()) == nil { state.isOver = true; return nil }
                let page = try await self.read(200, backwards: backwards, selectedOnly: selectedOnly, withCurrent: isFirst)
                state.rows = page.reversed()
                state.isOver = page.count < 200
            }
            return state.rows.popLast()
        }
    }

    // MARK: Ids

    /// These documents in the order of the view, each once. Those that are not in it are left out.
    public func sorted(_ documents: [ViewRow.Entry]) async throws -> [ViewRow.Entry] {
        try await core.ask("sorted", ["documents": json(documents)])
    }
    /// Of all documents that the view has from there.
    public func documentIds(origin: String) async throws -> [String] { try await core.ask("docIds", ["origin": .string(origin)]) }
    public func origins() async throws -> [String] { try await core.ask("origins") }

    // MARK: Open categories

    public func expand(_ entries: ViewRow.Entry...) async throws { try await mark("expand", entries, true) }
    public func collapse(_ entries: ViewRow.Entry...) async throws { try await mark("expand", entries, false) }
    public func expandAll() async throws { try await core.tell("expandAll", ["on": true]) }
    public func collapseAll() async throws { try await core.tell("expandAll", ["on": false]) }
    /// So many levels are open, whatever else is closed. 0 is none.
    public func expand(levels: Int) async throws { try await core.tell("expandToLevel", ["level": .number(Double(max(0, levels)))]) }
    public func expansion() async throws -> RowMarks { try await core.ask("expansion") }
    public func setExpansion(_ marks: RowMarks) async throws { try await core.tell("setExpansion", ["marks": json(marks)]) }

    // MARK: Selected rows

    /// `withCategories` also selects those the documents are in.
    public func select(_ entries: ViewRow.Entry..., withCategories: Bool = false) async throws {
        try await core.tell("select", ["entries": json(entries), "on": true, "withCategories": .bool(withCategories)])
    }
    public func deselect(_ entries: ViewRow.Entry...) async throws { try await mark("select", entries, false) }
    public func selectAll() async throws { try await core.tell("selectAll", ["on": true]) }
    public func deselectAll() async throws { try await core.tell("selectAll", ["on": false]) }
    public func selection() async throws -> RowMarks { try await core.ask("selection") }
    public func setSelection(_ marks: RowMarks) async throws { try await core.tell("setSelection", ["marks": json(marks)]) }

    private func mark(_ op: String, _ entries: [ViewRow.Entry], _ on: Bool) async throws {
        try await core.tell(op, ["entries": json(entries), "on": .bool(on)])
    }
    private func children(_ row: ViewRow?, _ categories: Bool, _ keys: ViewKeys) async throws -> [ViewRow] {
        var what: [String: JSON] = ["of": below(row), "categories": .bool(categories)]
        switch keys {
        case .exactly(let key): (what["from"], what["to"]) = (key, key)
        case .between(let from, let to): (what["from"], what["to"]) = (from ?? .null, to ?? .null)
        case .startingWith(let text):
            what["text"] = .string(text)
            return try await core.ask("childrenStarting", what)
        }
        return try await core.ask("childrenBetween", what)
    }
    private func below(_ row: ViewRow?) -> JSON { row.map { ["origin": .string($0.origin), "path": .array($0.path)] } ?? .null }
}

/// What is open or selected: all rows, or none, but for these exceptions.
public struct RowMarks: Codable, Equatable, Sendable {
    public var all: Bool
    public var others: Set<ViewRow.Entry>
    public init(all: Bool = false, others: Set<ViewRow.Entry> = []) { (self.all, self.others) = (all, others) }
    public func has(_ entry: ViewRow.Entry) -> Bool { all != others.contains(entry) }
}

/// The documents of several categories of a view as one sorted list. A document that is in more than one comes once.
/// Make one with `Database.merge`.
public final class MergedList: Sendable {
    let core: ViewWalk
    init(core: ViewWalk) { self.core = core }

    @discardableResult public func update() async throws -> (added: Int, removed: Int) { try await core.update() }
    public func current() async throws -> ViewRow? { try await core.row("current") }
    public func first() async throws -> ViewRow? { try await core.row("first") }
    public func last() async throws -> ViewRow? { try await core.row("last") }
    public func next() async throws -> ViewRow? { try await core.row("next") }
    public func previous() async throws -> ViewRow? { try await core.row("prev") }
    /// To a place of the view, if it is in one of the categories.
    public func go(to place: String) async throws -> ViewRow? { try await core.row("goTo", ["place": .string(place)]) }
    /// To the `cursor` of a row, or the next one if that is gone.
    public func go(toCursor cursor: String) async throws -> ViewRow? { try await core.row("goToCursor", ["cursor": .string(cursor)]) }
    public func row(at place: String) async throws -> ViewRow? { try await core.row("at", ["place": .string(place)]) }
    /// A page, wherever the list is. `after` is `next` of the one before.
    public func page(after: String? = nil, count: Int = 50, backwards: Bool = false) async throws -> ViewRows {
        try await core.ask("page", ["after": after.map(JSON.string) ?? .null, "count": .number(Double(max(0, count))), "backwards": .bool(backwards)])
    }
    /// The categories that are there.
    public func categories() async throws -> [ViewRow] { try await core.ask("roots") }
    /// Has to go through the list. `atMost` is quick, but counts documents that are in several categories several times.
    public func count(atMost: Bool = false) async throws -> Int { try await core.ask("count", ["atMost": .bool(atMost)]) }
}

extension Database {
    /// To go through a view step by step. `category`: only what is below it; it may also come later. `ids`: only these
    /// documents and the categories they are in.
    public func navigate(_ design: ViewDesign, category: String? = nil, only: ViewNavigator.Only? = nil, ids: [String]? = nil) async throws
        -> ViewNavigator {
        struct Options: Encodable { let category: String?; let only: ViewNavigator.Only?; let ids: [String]? }
        return ViewNavigator(core: try await walk(design, Options(category: category, only: only, ids: ids)))
    }
    /// The documents of several categories as one list, sorted as in the view: `[["Spain"], ["France", "Paris"]]`.
    public func merge(_ design: ViewDesign, categories: [[JSON]], ids: [String]? = nil) async throws -> MergedList {
        struct Options: Encodable { let merge: [[JSON]]; let ids: [String]? }
        return MergedList(core: try await walk(design, Options(merge: categories, ids: ids)))
    }
    private func walk(_ design: ViewDesign, _ options: some Encodable & Sendable) async throws -> ViewWalk {
        try await inBackground { try core.walk(db: name, design: write(design.definition), options: write(options)) }
    }
}

private final class Ahead: @unchecked Sendable {
    var rows: [ViewRow] = []
    var hasBegun = false
    var isOver = false
}
private func json(_ value: ViewRow.Entry) -> JSON { ["origin": .string(value.origin), "id": .string(value.id)] }
private func json(_ values: [ViewRow.Entry]) -> JSON { .array(values.map(json)) }
private func json(_ marks: RowMarks) -> JSON { ["all": .bool(marks.all), "others": json(Array(marks.others))] }
private struct Difference: Decodable, Sendable { let added: Int; let removed: Int }

extension ViewWalk {
    fileprivate func ask<T: Decodable & Sendable>(_ op: String, _ what: [String: JSON] = [:]) async throws -> T {
        try await inBackground { [self] in try read(ask(request: write(JSON.object(what.merging(["op": .string(op)]) { $1 })))) }
    }
    fileprivate func row(_ op: String, _ what: [String: JSON] = [:]) async throws -> ViewRow? { try await ask(op, what) }
    fileprivate func tell(_ op: String, _ what: [String: JSON]) async throws { let _: JSON = try await ask(op, what) }
    fileprivate func update() async throws -> (added: Int, removed: Int) {
        let d: Difference = try await ask("update")
        return (d.added, d.removed)
    }
}
