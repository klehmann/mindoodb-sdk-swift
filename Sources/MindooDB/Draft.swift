import Foundation

/// Changes that stay on this device until somebody has looked at them. Its databases show the live
/// documents with those changes, and work like any other one.
///
/// ```swift
/// let draft = try await team.createDraft(label: "New prices")
/// try await draft["products"].update(id, ["price": 12])
/// for db in try await draft.changes() { print(db.name, db.changed) }
/// try await draft.commit()      // or discard()
/// ```
public struct Draft: Decodable, Sendable, Identifiable {
    public let id: String
    public let label: String?
    let createdAt: Double
    public var created: Date { Date(timeIntervalSince1970: createdAt / 1000) }
    var core: Mindoo! = nil
    private enum CodingKeys: CodingKey { case id, label, createdAt }

    public func database(_ name: String) -> Database { Database(core: core, name: "draft:\(id)/\(name)") }
    /// `draft["notes"]` is short for `draft.database("notes")`.
    public subscript(name: String) -> Database { database(name) }

    /// What it changed, by database.
    public func changes(in database: String? = nil) async throws -> [DraftChanges] {
        try await inBackground { [core, id] in try read(core!.draftChanges(draft: id, db: database)) }
    }
    /// The fields of a document that differ from the live one.
    public func difference(of document: String, in database: String) async throws -> DraftDifference {
        try await inBackground { [core, id] in try read(core!.draftDiff(draft: id, db: database, id: document)) }
    }
    /// Moves the changes into the live databases: all, those of a database or of some documents in it. The
    /// next sync sends them. Returns whether nothing is left, and with that the draft has ended.
    @discardableResult public func commit(_ database: String? = nil, documents: [String]? = nil) async throws -> Bool {
        struct Done: Decodable { let finished: Bool }
        return try await inBackground { [core, id] in
            let done: Done = try read(core!.commitDraft(draft: id, db: database, docs: documents))
            return done.finished
        }
    }
    /// Drops the changes. Without a database the draft ends.
    public func discard(_ database: String? = nil, documents: [String]? = nil) async throws {
        try await inBackground { [core, id] in try core!.discardDraft(draft: id, db: database, docs: documents) }
    }
}
public enum DraftKind: String, Decodable, Sendable { case created, changed, deleted, unchanged }
public struct DraftChanges: Decodable, Sendable {
    public struct Document: Decodable, Sendable, Identifiable {
        public let id: String
        public let kind: DraftKind
        enum CodingKeys: String, CodingKey { case id = "docId", kind }
    }
    let dbId: String
    public var name: String { dbId }
    public let docs: [Document]
    public let created: Int, changed: Int, deleted: Int
}
public struct DraftDifference: Decodable, Sendable {
    /// `before` and `after` are nil where there is no such field.
    public struct Field: Decodable, Sendable {
        public let field: String
        public let before: JSON?, after: JSON?
    }
    public let kind: DraftKind
    public let fields: [Field]
}

extension Tenant {
    public func createDraft(label: String? = nil) async throws -> Draft {
        let id = try await inBackground { [core] in try core.createDraft(label: label) }
        guard let draft = try await drafts().first(where: { $0.id == id }) else { throw CancellationError() }
        return draft
    }
    /// The oldest first. They are still there after the app was closed.
    public func drafts() async throws -> [Draft] {
        try await inBackground { [core] in
            let all: [Draft] = try read(core.drafts())
            return all.map { var d = $0; d.core = core; return d }
        }
    }
}
