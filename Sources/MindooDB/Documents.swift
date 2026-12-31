import Foundation

/// Somebody who can read a document that not everybody can read.
public struct Reader: Decodable, Sendable, Identifiable {
    /// The name of a person, such as `cn=Anna Smith/o=Acme`, or the key of a device.
    public let id: String
    public let label: String?
    public let isDevice: Bool
}
/// Two people set the same field without knowing of each other.
public struct Conflict: Decodable, Sendable {
    /// Such as `rows[0].name`
    public let field: String
    let at: Double
    /// The one that the document shows comes first.
    public let values: [JSON]
    public var date: Date { Date(timeIntervalSince1970: at / 1000) }
}
/// A file whose words only the app can read; see `Database.readFiles`.
public struct UnreadFile: Decodable, Sendable, Identifiable {
    public let docId: String
    public let id: String
    public let fileName: String
    public let mimeType: String
    public let size: Int64
    enum CodingKeys: String, CodingKey { case docId, id = "attachmentId", fileName, mimeType, size }
}
struct DocumentRequest: Encodable {
    let `do`: String
    var id: String?, fields: JSON?, readers: [String]?
    var to: String?, tenant: String?, sameId: Bool?, history: Bool?
    var after: String?, limit: Int?, file: String?, text: String?, key: String?
    var idPrefix: String?, setup: HistorySetup?, query: JSON?, since: String?
    var kind: String?, data: JSON?
}

extension Database {
    func ask<T: Decodable>(_ request: DocumentRequest) async throws -> T {
        try await inBackground { try read(core.documents(db: name, request: write(request))) }
    }
    func order(_ request: DocumentRequest) async throws { let _: JSON = try await ask(request) }

    // MARK: Creating them

    /// A document whose id starts with `idPrefix` and `_`: small letters and digits, a letter first, at most ten. For
    /// databases with several kinds of documents, see `idPrefix` of `query`. With `readers` or a `key` as below.
    @discardableResult
    public func create(_ fields: some Encodable & Sendable, idPrefix: String, readers: [String]? = nil, key: String? = nil) async throws -> String {
        try await create(read(write(fields)) as JSON, idPrefix: idPrefix, readers: readers, key: key)
    }
    @discardableResult
    public func create(_ fields: JSON, idPrefix: String, readers: [String]? = nil, key: String? = nil) async throws -> String {
        try await ask(DocumentRequest(do: "create", fields: fields, readers: readers, key: key, idPrefix: idPrefix))
    }

    // MARK: Who may read

    /// A document that only `readers` and the person at this device can read, not even the administrator. They are
    /// people of the tenant, by their names. Returns its id.
    @discardableResult
    public func create(_ fields: some Encodable & Sendable, readers: [String]) async throws -> String {
        try await create(read(write(fields)) as JSON, readers: readers)
    }
    @discardableResult
    public func create(_ fields: JSON, readers: [String]) async throws -> String {
        try await ask(DocumentRequest(do: "create", fields: fields, readers: readers))
    }
    /// A document that only those can read who have this key, see `Tenant.keys`. Returns its id.
    @discardableResult
    public func create(_ fields: some Encodable & Sendable, key: String) async throws -> String { try await create(read(write(fields)) as JSON, key: key) }
    @discardableResult
    public func create(_ fields: JSON, key: String) async throws -> String { try await ask(DocumentRequest(do: "create", fields: fields, key: key)) }
    /// Nil if everybody can read it who can read the database.
    public func readers(of id: String) async throws -> [Reader]? { try await ask(DocumentRequest(do: "readers", id: id)) }
    /// They can read all of it from now on, with its history and files. Only for documents that have readers.
    public func addReaders(_ names: [String], to id: String) async throws {
        try await order(DocumentRequest(do: "addReaders", id: id, readers: names))
    }
    /// They keep what they have, but cannot read what is written from now on.
    public func removeReaders(_ names: [String], from id: String) async throws {
        try await order(DocumentRequest(do: "removeReaders", id: id, readers: names))
    }

    // MARK: Copies

    /// Copies a document into this or another database, also one of another tenant that is open. Returns the id of the
    /// copy. `keepingId`: if it is there already, both are merged. `history`: with all changes, and not only as it is
    /// now. `readers`: as in `create`.
    @discardableResult
    public func copy(_ id: String, to: Database, keepingId: Bool = false, history: Bool = false, readers: [String]? = nil) async throws -> String {
        try await ask(DocumentRequest(do: "copy", id: id, readers: readers, to: to.name, tenant: to.core.tenantId(), sameId: keepingId,
                                      history: history))
    }
    /// Documents with their history and files, for a file of your own. It is not encrypted: whoever has it can read them.
    public func exportDocuments(_ ids: [String]) async throws -> Data {
        try await inBackground { try core.exportDocs(db: name, docs: ids) }
    }
    /// Takes in what `exportDocuments` returned and returns the ids. What is there already is merged with it.
    @discardableResult
    public func importDocuments(_ archive: Data) async throws -> [String] {
        try await inBackground { try core.importDocs(db: name, archive: archive) }
    }

    // MARK: Earlier, and at the same time

    /// The database as it was, only for reading. Dates are what the devices said when they wrote; with `confirmed` only
    /// what a server had received by then counts.
    public func asOf(_ date: Date, confirmed: Bool = false) -> Database {
        let at = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        return Database(core: core, name: "past\(confirmed ? ".trusted" : ""):\(at)/\(name)")
    }
    /// Fields that nobody has decided about yet. Setting such a field decides. Texts and counters merge and have none.
    public func conflicts(in id: String) async throws -> [Conflict] { try await ask(DocumentRequest(do: "conflicts", id: id)) }

    // MARK: Words in files

    /// Asks the app for the words in files it has not read yet, such as with PDFKit, so that `search` finds them. For
    /// databases with `enableSearch(files: true)`, before searching or after a sync. `text` returns nil if there is
    /// nothing to read. If it fails, the file comes again the next time; returns how many those are.
    @discardableResult
    public func readFiles(_ text: @Sendable (UnreadFile) async throws -> String?) async throws -> Int {
        var (after, left) = ("", 0)
        while true {
            let files: [UnreadFile] = try await ask(DocumentRequest(do: "unreadFiles", after: after, limit: 50))
            guard let last = files.last else { return left }
            after = last.id
            for file in files {
                try Task.checkCancellation()
                do {
                    let words = try await text(file)
                    try await order(DocumentRequest(do: "takeFileText", file: file.id, text: words))
                } catch { left += 1 }
            }
        }
    }
}
extension Tenant {
    /// Deletes a tenant from this device without its password, such as when nobody knows it any more. What was not
    /// synced is lost. No object of it may be in use.
    public static func delete(at directory: URL) async throws {
        try await inBackground { try deleteAt(dir: directory.path) }
    }
}
