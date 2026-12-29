import Foundation

/// Documents that are created with it can only be read by these people.
public struct NamedKey: Decodable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let comment: String?
    /// Who has it.
    public let people: [String]
    /// Whether this device has it.
    public let isHere: Bool
}

/// Keys for some people of the tenant. What is written with one, only they can read, not even the administrator. For a whole
/// database, or for single documents. Only administrators can make them.
///
/// ```swift
/// try await team.keys.create("board", title: "The board", people: ["Ben Miller/Acme"])
/// try await team["decisions"].create(["title": "New office"], key: "board")
/// try await team.sync("decisions")
/// ```
public struct Keys: Sendable {
    let core: Mindoo

    /// Also those that this device does not have.
    public func all() async throws -> [NamedKey] { try await core.ask("keys") }
    /// Makes a key for these people and the one at this device. The others get it with the next `sync` on both sides.
    public func create(_ id: String, title: String? = nil, comment: String? = nil, people: [String] = []) async throws {
        try await core.tell("createKey", ["id": id, "title": title, "comment": comment, "members": people])
    }
    /// They can read all that was written with it, also before.
    public func share(_ id: String, with people: [String]) async throws { try await core.tell("shareKey", ["id": id, "members": people]) }
    /// Their devices delete the key, and the others get a new one: what is written from then on stays closed even to somebody
    /// who kept a copy of the old one.
    public func unshare(_ id: String, with people: [String]) async throws { try await core.tell("unshareKey", ["id": id, "members": people]) }
    /// Nobody gets it any more. Whoever has it keeps it, and with it the documents.
    public func delete(_ id: String) async throws { try await core.tell("deleteKey", ["id": id]) }
    /// The key of new documents in a database. Nil: everybody in the tenant can read them.
    public func ofDatabase(_ database: String) async throws -> String? { try await core.ask("databaseKey", ["database": database]) }
    /// From the next `sync` on, all devices create documents in this database with the key, unless they name another one or
    /// readers. Those that are there stay as they are. It needs limits, see `Administration.setAccess`.
    public func setForDatabase(_ database: String, _ id: String?) async throws {
        try await core.tell("setDatabaseKey", ["database": database, "id": id])
    }
}
