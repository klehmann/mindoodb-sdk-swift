import Foundation

/// A document in the result of a query.
public struct Doc<Fields: Decodable>: Decodable, Identifiable {
    public let id: String
    public let fields: Fields
    /// In a query for `near`: 1 has the same direction, 0 has nothing to do with it.
    public let nearness: Double?
    /// In a query for `Geo.around`: meters to the point.
    public let distance: Double?
    /// The documents of `include`, by the names there: a row, `nil` or a list of rows, each with `docId` and `fields`.
    public let includes: [String: JSON]?
    /// The numbers of `related`, by the names there.
    public let related: [String: JSON]?
    enum CodingKeys: String, CodingKey { case id = "docId", fields, nearness, distance, includes, related }
}
extension Doc: Sendable where Fields: Sendable {}
extension Doc: Equatable where Fields: Equatable {}
private struct Rows<Fields: Decodable>: Decodable { let rows: [Doc<Fields>] }

public struct Hit: Decodable, Sendable, Identifiable {
    public let id: String
    public let score: Double
    enum CodingKeys: String, CodingKey { case id = "docId", score }
}

/// Documents that changed; see `Database.changedDocuments`.
public struct ChangedDocuments<Fields: Decodable>: Decodable {
    public struct Document: Decodable, Identifiable {
        public let id: String
        public let deleted: Bool
        let at: Double
        /// Nil if it was deleted, or if its key is not here.
        public let fields: Fields?
        public var date: Date { Date(timeIntervalSince1970: at / 1000) }
        enum CodingKeys: String, CodingKey { case id = "docId", deleted, at, fields }
    }
    public let docs: [Document]
    /// For `since` in the next call.
    public let next: String
    /// There are more right now.
    public let more: Bool
}
extension ChangedDocuments: Sendable where Fields: Sendable {}
extension ChangedDocuments.Document: Sendable where Fields: Sendable {}

/// What ``Database/changeAll(_:)`` did, by id. Skipped are those that are missing, deleted, or encrypted with a key that is not here.
public struct BulkChange: Decodable, Sendable { public let changed, skipped: [String] }
/// A file of a document.
public struct Attachment: Decodable, Sendable, Identifiable {
    public let id: String
    public let fileName: String
    public let mimeType: String
    public let size: Int64
    enum CodingKeys: String, CodingKey { case id = "attachmentId", fileName, mimeType, size }
}

/// A change of a document.
public struct Change: Decodable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    let at: Double
    /// Empty if the device is not known here.
    public let by: String
    public let deleted: Bool
    /// Who wrote it for them, see `Database.asAgent`.
    public let agent: Agent?
    public var date: Date { Date(timeIntervalSince1970: at / 1000) }
    enum CodingKeys: String, CodingKey { case id, kind, at, by, deleted, agent = "attribution" }
}
public struct History: Decodable, Sendable {
    public let changes: [Change]
    /// Where the next page starts.
    public let next: Int?
}

/// Documents below categories. `columns` and `filter` are as in `queryView` of the TypeScript variant.
public struct ViewDesign: Sendable {
    public var definition: JSON
    public init(_ definition: JSON) { self.definition = definition }
}
/// Which rows of a view.
public struct ViewPage: Encodable, Sendable {
    /// The categories somebody opened, or with `allOpen` those they closed.
    public var toggled: Set<EntryId>
    public var allOpen: Bool
    /// Also open are the categories of so many levels.
    public var openLevels = 0
    /// Only what is below this category, such as `Spain\\Madrid`. No rows if there is none.
    public var category: String?
    /// Of what is directly below `category`, or at the top.
    public var keys: ViewKeys?
    /// Only these documents and the categories they are in, whose totals stay those of all.
    public var ids: [String]?
    /// `next` of the page before.
    public var after: String?
    public var count: Int
    public init(toggled: Set<EntryId> = [], allOpen: Bool = false, openLevels: Int = 0, category: String? = nil, keys: ViewKeys? = nil,
                ids: [String]? = nil, after: String? = nil, count: Int = 50) {
        (self.toggled, self.allOpen, self.openLevels, self.category) = (toggled, allOpen, openLevels, category)
        (self.keys, self.ids, self.after, self.count) = (keys, ids, after, count)
    }
    enum CodingKeys: String, CodingKey { case toggled, allOpen, openLevels, category, ids, after, count, key, from, to, startsWith }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(toggled, forKey: .toggled)
        try c.encode(allOpen, forKey: .allOpen)
        try c.encode(openLevels, forKey: .openLevels)
        try c.encodeIfPresent(category, forKey: .category)
        try c.encodeIfPresent(ids, forKey: .ids)
        try c.encodeIfPresent(after, forKey: .after)
        try c.encode(count, forKey: .count)
        switch keys {
        case nil: break
        case .exactly(let key): try c.encode(key, forKey: .key)
        case .startingWith(let text): try c.encode(text, forKey: .startsWith)
        case .between(let from, let to):
            try c.encodeIfPresent(from, forKey: .from)
            try c.encodeIfPresent(to, forKey: .to)
        }
    }
}
/// Looks up rows by the value of a category, or by the first sorted column of documents. Texts compare
/// without case and accents, dates are texts such as `2026-01-31T00:00:00.000Z`.
public enum ViewKeys: Sendable {
    case exactly(JSON)
    case startingWith(String)
    /// With both ends; nil is open.
    case between(JSON?, JSON?)
}
/// Names a document or a category in a view, also one that is not on the screen.
public struct EntryId: Codable, Hashable, Sendable {
    public let origin: String
    public let id: String
    public init(origin: String, id: String) { (self.origin, self.id) = (origin, id) }
}
public struct ViewRow: Decodable, Sendable, Identifiable {
    /// The database of a document, unless the design has another name for it.
    public let origin: String
    /// Of the document, or of the category.
    public let id: String
    public let isCategory: Bool
    public let isOpen: Bool
    public let level: Int
    /// Such as `2.1.4`
    public let place: String
    /// Of a category.
    public let value: JSON?
    public let values: [String: JSON]
    public let totals: [String: Double]?
    public let children: Int
    public let descendants: Int
    /// How many rows are on its level, with itself.
    public let siblings: Int
    /// The values of the categories around it, and its own.
    public let path: [JSON]
    /// From a `ViewNavigator`.
    public let isSelected: Bool?
    /// From a `MergedList`, for its `goToCursor`.
    public let cursor: String?
    /// For `toggled`.
    public var entry: EntryId { EntryId(origin: origin, id: id) }
}
public struct ViewRows: Decodable, Sendable {
    public let rows: [ViewRow]
    public let next: String?
}

/// A file that is open. It stays as it is now, whatever happens to its document.
public struct ReadableFile: @unchecked Sendable {
    /// The generated interface, whose calls wait: for players that read on a thread of their own.
    public let core: FileReader
    public var size: Int64 { Int64(core.size()) }

    /// At most `count` bytes from `start` on: fewer at the end of the file, none behind it.
    public func read(at start: Int64, count: Int) async throws -> Data {
        try await inBackground { try core.read(start: UInt64(max(0, start)), length: UInt64(max(0, count))) }
    }
    /// The rest of the file from `start` on, read as fast as somebody takes the pieces.
    public func pieces(from start: Int64 = 0) -> AsyncThrowingStream<Data, Error> {
        let place = Place(start)
        return AsyncThrowingStream {
            let piece = try await read(at: place.next, count: 256 * 1024)
            place.next += Int64(piece.count)
            return piece.isEmpty ? nil : piece
        }
    }
    private final class Place: @unchecked Sendable {
        var next: Int64
        init(_ start: Int64) { next = max(0, start) }
    }
}

/// Bytes that come one by one, such as those of `URLSession`, in pieces for `addFile`.
public struct Pieces<Bytes: AsyncSequence>: AsyncSequence where Bytes.Element == UInt8 {
    public typealias Element = Data
    let bytes: Bytes
    public struct AsyncIterator: AsyncIteratorProtocol {
        var bytes: Bytes.AsyncIterator
        public mutating func next() async throws -> Data? {
            var piece = Data()
            while piece.count < 256 * 1024, let byte = try await bytes.next() { piece.append(byte) }
            return piece.isEmpty ? nil : piece
        }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(bytes: bytes.makeAsyncIterator()) }
}
extension AsyncSequence where Element == UInt8 {
    public func inPieces() -> Pieces<Self> { Pieces(bytes: self) }
}

/// One database of a tenant.
public struct Database: @unchecked Sendable {
    let core: Mindoo
    public let name: String

    // MARK: Documents

    /// Returns the id of the new document.
    @discardableResult
    public func create(_ fields: some Encodable & Sendable) async throws -> String {
        try await inBackground { try core.createDoc(db: name, fields: write(fields)) }
    }
    @discardableResult
    public func create(_ fields: JSON) async throws -> String {
        try await inBackground { try core.createDoc(db: name, fields: write(fields)) }
    }
    /// Nil if there is no such document.
    public func document<T: Decodable>(_ id: String, as type: T.Type = JSON.self) async throws -> T? {
        try await inBackground { try core.doc(db: name, id: id).map { try read($0) } }
    }
    /// Sets these fields and leaves the others alone. `null` takes one away.
    public func update(_ id: String, _ fields: JSON) async throws {
        try await inBackground { try core.updateDoc(db: name, id: id, fields: write(fields)) }
    }
    public func update(_ id: String, _ fields: some Encodable & Sendable) async throws {
        try await inBackground { try core.updateDoc(db: name, id: id, fields: write(fields)) }
    }
    /// Changes in the format of `applyDocumentUpdate` of the TypeScript variant. `edit` is easier.
    public func change(_ id: String, _ update: JSON) async throws {
        try await inBackground { try core.changeDoc(db: name, id: id, update: write(update)) }
    }
    /// The same for many documents, by id, much faster than one by one. They are written in parts, in this order; of a
    /// part where one fails nothing is written.
    @discardableResult
    public func changeAll(_ updates: [(id: String, update: JSON)]) async throws -> BulkChange {
        let updates = JSON.array(updates.map { .object(["id": .string($0.id), "update": $0.update]) })
        return try await inBackground { try read(core.changeDocs(db: name, updates: write(updates))) }
    }
    public func delete(_ id: String) async throws { try await inBackground { try core.deleteDoc(db: name, id: id) } }
    public func undelete(_ id: String) async throws { try await inBackground { try core.undeleteDoc(db: name, id: id) } }
    /// The same for many documents, written like in ``changeAll(_:)``. Skipped are also those that are not deleted.
    @discardableResult
    public func undeleteAll(_ ids: [String]) async throws -> BulkChange {
        let ids = JSON.array(ids.map { .string($0) })
        return try await inBackground { try read(core.undeleteDocs(db: name, ids: write(ids))) }
    }
    /// Whether the person at this device may do it, without doing it: for a button that is missing otherwise. `.create`
    /// with the fields, others with the id of the document, `.change` also with the fields that change. Without them it is
    /// about any document, and rules with conditions are left out.
    public func can(_ what: AccessOperation, _ id: String? = nil, fields: JSON? = nil) async throws -> Bool {
        try await core.manage(ManageRequest(do: "can", database: name, operation: what, id: id, fields: fields))
    }

    // MARK: Queries

    /// As `queryDocuments` of the TypeScript variant, with `filter`, `sortBy`, `limit`, `include`,
    /// `related` and `text`.
    public func query<T: Decodable>(_ query: JSON, as type: T.Type = JSON.self) async throws -> [Doc<T>] {
        try await inBackground { (try read(core.query(db: name, query: write(query))) as Rows<T>).rows }
    }
    /// The result now and after every change, for a list on the screen.
    public func observe<T: Decodable & Sendable>(_ query: JSON, as type: T.Type = JSON.self) -> AsyncThrowingStream<[Doc<T>], Error> {
        following({ try core.watchQuery(db: name, query: write(query), listener: $0) }) { try await self.query(query, as: type) }
    }
    /// Something changed, here or by a sync.
    public var changes: AsyncThrowingStream<Void, Error> { MindooDB.changes { try core.watch(db: name, listener: $0) } }
    /// The documents that changed since the last time, each once and as it is now, to keep something else up
    /// to date, such as a search index of the system or a server of your own. Keep `next` for the next time;
    /// it is only good for the database on this device. Without `since` all documents come.
    public func changedDocuments<Fields: Decodable & Sendable>(since: String? = nil, limit: Int = 200, as: Fields.Type = JSON.self)
        async throws -> ChangedDocuments<Fields> {
        try await inBackground { try read(core.changesSince(db: name, after: since, limit: UInt32(clamping: limit))) }
    }
    /// Totals by groups.
    public func aggregate(_ query: JSON) async throws -> JSON {
        try await inBackground { try read(core.aggregate(db: name, query: write(query))) }
    }
    /// A page of a view. Its rows stay on this device, so the next time only reads what changed. Views that
    /// nobody asks for any more go by themselves.
    public func view(_ design: ViewDesign, page: ViewPage = ViewPage()) async throws -> ViewRows {
        try await inBackground { try read(core.view(db: name, design: write(design.definition), page: write(page))) }
    }
    /// The page now and after every change, for a list on the screen.
    public func observeView(_ design: ViewDesign, page: ViewPage = ViewPage()) -> AsyncThrowingStream<ViewRows, Error> {
        following({ try core.watchView(db: name, design: write(design.definition), listener: $0) }) {
            try await view(design, page: page)
        }
    }
    /// Fields inside of others that queries can ask for on this device, such as `address.city`; the others
    /// are always there. `indexes` make queries fast in databases with very many documents, each for an order
    /// or for places: `[["state", "date"], ["lat", "lng"]]`. To be said at each start.
    public func enableQueries(in fields: [String] = [], indexes: [[String]] = []) async throws {
        let config: JSON = ["include": .array(fields.map(JSON.string)), "indexes": .array(indexes.map { .array($0.map(JSON.string)) })]
        try await inBackground { try core.setFields(db: name, config: write(config)) }
    }
    /// Which fields can be searched on this device; none stands for all. To be said at each start.
    /// `vectors` are fields for `Near`. Without others only these are searched. `files`: also the words in files, which
    /// the app reads with `readFiles`.
    public func enableSearch(in fields: [String] = [], vectors: [String] = [], files: Bool = false) async throws {
        let config: JSON = ["include": .array(fields.map(JSON.string)), "vectors": .array(vectors.map(JSON.string)),
                            "attachments": .bool(files), "enabled": .bool(files)]
        try await inBackground { try core.setSearch(db: name, config: write(config)) }
    }
    /// The best documents first.
    public func search(_ words: String, limit: Int = 50) async throws -> [Hit] {
        try await inBackground { try read(core.search(db: name, words: words, limit: UInt32(clamping: limit))) }
    }

    // MARK: History

    /// Changes of a document, the oldest first.
    public func history(of id: String, from: Int = 0, limit: Int = 50) async throws -> History {
        try await inBackground { try read(core.history(db: name, id: id, from: UInt32(clamping: from), limit: UInt32(clamping: limit))) }
    }
    public func documentAfter<T: Decodable>(_ id: String, _ change: Change, as type: T.Type = JSON.self) async throws -> T? {
        try await inBackground { try core.docAfter(db: name, id: id, change: change.id).map { try read($0) } }
    }
    /// The document reads as it did after a change. What came in between stays in its history.
    public func restore(_ id: String, to change: Change) async throws {
        try await inBackground { try core.restoreDoc(db: name, id: id, change: change.id) }
    }

    // MARK: Files

    public func files(of id: String) async throws -> [Attachment] {
        try await inBackground { try read(core.files(db: name, id: id)) }
    }
    /// Of any size. Returns the id of the file.
    @discardableResult
    public func addFileFrom(_ file: URL, to id: String, name fileName: String? = nil, mimeType: String) async throws -> String {
        try await inBackground {
            try core.addFileFrom(db: name, id: id, name: fileName ?? file.lastPathComponent, mimeType: mimeType, path: file.path)
        }
    }
    @discardableResult
    public func addFile(_ data: Data, to id: String, name fileName: String, mimeType: String) async throws -> String {
        try await inBackground { try core.addFile(db: name, id: id, name: fileName, mimeType: mimeType, bytes: data) }
    }
    public func readFile(_ file: String, of id: String) async throws -> Data {
        try await inBackground { try core.file(db: name, id: id, file: file) }
    }
    public func readFileRange(_ file: String, of id: String, _ range: Range<Int64>) async throws -> Data {
        try await inBackground {
            try core.fileRange(db: name, id: id, file: file, start: UInt64(range.lowerBound), end: UInt64(range.upperBound))
        }
    }
    /// For reading here and there, or piece by piece.
    public func openFile(_ file: String, of id: String) async throws -> ReadableFile {
        try await inBackground { ReadableFile(core: try core.openFile(db: name, id: id, file: file)) }
    }
    /// Adds a file that comes piece by piece, from a camera or the network. If `pieces` breaks off,
    /// nothing of it stays.
    @discardableResult
    public func addFileStream<S: AsyncSequence>(_ pieces: S, to id: String, name fileName: String, mimeType: String) async throws -> String
        where S.Element == Data {
        try await upload(pieces) { try core.writeFile(db: name, id: id, name: fileName, mimeType: mimeType) }
    }
    /// More at the end of a file. There is no other way to change one: add the new version and
    /// remove the old.
    public func appendToFile<S: AsyncSequence>(_ file: String, of id: String, _ pieces: S) async throws where S.Element == Data {
        try await upload(pieces) { try core.appendFile(db: name, id: id, file: file) }
    }
    @discardableResult
    private func upload<S: AsyncSequence>(_ pieces: S, _ start: @escaping () throws -> FileWriter) async throws -> String
        where S.Element == Data {
        let writer = try await inBackground(start)
        do {
            // Waits for the disk, so nothing piles up.
            for try await piece in pieces { try await inBackground { try writer.write(bytes: piece) } }
            try Task.checkCancellation()
        } catch {
            try? await inBackground { writer.cancel() }
            throw error
        }
        return try await inBackground { try writer.finish() }
    }
    public func saveFile(_ file: String, of id: String, to url: URL) async throws {
        try await inBackground { try core.saveFile(db: name, id: id, file: file, path: url.path) }
    }
    public func removeFile(_ file: String, of id: String) async throws {
        try await inBackground { try core.removeFile(db: name, id: id, file: file) }
    }
}
