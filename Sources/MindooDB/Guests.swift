import Foundation

/// What links for guests may do at most.
public struct GuestAccess: Codable, Sendable, Equatable {
    public var maxDays: Int
    /// Of all files and documents of one link.
    public var maxBytes: Int
    public init(maxDays: Int = 90, maxBytes: Int = 25 * 1024 * 1024) { (self.maxDays, self.maxBytes) = (maxDays, maxBytes) }
}
public struct CreatedGuestLink: Decodable, Sendable {
    public let id: String
    /// Put it after the `#` of the address of a page of yours, which never gets to a server. Nobody can show it again.
    public let link: String
}
/// A link that this person made.
public struct GuestLink: Decodable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isUpload: Bool
    /// Where the copy is, or where documents get to: their ids start with `memo_t` and the id of the link.
    public let database: String
    public let isRevoked: Bool
    private let end: Double
    public var until: Date { Date(timeIntervalSince1970: end / 1000) }
    enum CodingKeys: String, CodingKey { case id, name, isUpload, database, isRevoked, end = "until" }
}
/// What the server knows about a link.
public struct GuestLinkUsage: Decodable, Sendable {
    /// How often a guest came in.
    public let signIns: Int
    /// What was handed in.
    public let documents: Int
    public let bytes: Int
    /// After too many wrong PINs, until there is a new one.
    public let isLocked: Bool
}
/// What a link says before the PIN.
public struct GuestLinkInfo: Decodable, Sendable {
    public let name: String
    public let isUpload: Bool
    public let server: String
}
public struct GuestFile: Codable, Sendable, Equatable {
    public var fileName: String
    public var mimeType: String
    public var data: Data
    public init(fileName: String, mimeType: String = "application/octet-stream", data: Data) {
        (self.fileName, self.mimeType, self.data) = (fileName, mimeType, data)
    }
    enum CodingKeys: CodingKey { case fileName, mimeType, data }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        (fileName, mimeType) = (try c.decode(String.self, forKey: .fileName), try c.decode(String.self, forKey: .mimeType))
        data = Data(base64Encoded: try c.decode(String.self, forKey: .data)) ?? Data()
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fileName, forKey: .fileName)
        try c.encode(mimeType, forKey: .mimeType)
        try c.encode(data.base64EncodedString(), forKey: .data)
    }
}
public struct GuestContent: Decodable, Sendable {
    public let fields: JSON
    public let files: [GuestFile]
}
/// The PIN was wrong, or the link does not work any more.
public struct GuestRefused: Error, LocalizedError, Decodable, Sendable {
    public let message: String
    public let isLocked: Bool
    public let attemptsLeft: Int?
    public var kind: ErrorKind { .linkRefused }
    public var errorDescription: String? { message }
}

/// Links for people who are not in the tenant: to read one document, or to hand some in. Everything stays encrypted on the
/// server, for the key is in the link.
///
/// ```swift
/// try await team.guests.setAccess(GuestAccess())        // once, by an administrator
/// let link = try await team.guests.createReadLink("reports", id, name: "Anna Smith", pin: "4711", days: 14, limit: 5).link
///
/// // The guest, who needs no tenant.
/// let content = try await Guests.open(link, pin: "4711")
/// ```
public struct Guests: Sendable {
    let core: Mindoo

    /// Nil: there are no links for guests. A tenant begins like that.
    public func access() async throws -> GuestAccess? { try await core.ask("guestAccess") }
    /// Whether members of the tenant can make links for guests, and with which limits. Nil ends all links that there are. For
    /// administrators.
    public func setAccess(_ access: GuestAccess?) async throws { try await core.tell("setGuestAccess", ["access": access]) }
    /// To read one document as it is now, with its files. Later changes do not get into the copy. This syncs, so the guest can
    /// use the link at once. `name` is what the guest sees before the PIN, such as who sent the link. The `pin` has at least 4
    /// characters: send it another way than the link. `limit`: how often a guest can open it.
    public func createReadLink(_ database: String, _ id: String, name: String, pin: String, days: Int, limit: Int = 1) async throws -> CreatedGuestLink {
        try await create(["kind": "read", "database": .string(database), "id": .string(id)], name, pin, days, limit)
    }
    /// To hand in documents with files, `limit` of them, which get into this database. Its name starts with `gfolders_`. Besides
    /// the person at this device, `readers` can read them.
    public func createUploadLink(_ database: String, readers: [String] = [], name: String, pin: String, days: Int, limit: Int = 1) async throws -> CreatedGuestLink {
        try await create(["kind": "upload", "database": .string(database), "readers": .array(readers.map(JSON.string))], name, pin, days, limit)
    }
    private func create(_ about: JSON, _ name: String, _ pin: String, _ days: Int, _ limit: Int) async throws -> CreatedGuestLink {
        let new: JSON = ["about": about, "name": .string(name), "pin": .string(pin), "days": .number(Double(days)), "limit": .number(Double(limit))]
        return try await core.ask("createGuestLink", ["new": new])
    }
    /// Those that this person made, the latest first.
    public func links() async throws -> [GuestLink] { try await core.ask("guestLinks") }
    /// Asks the server. Nil if it does not know the link.
    public func usage(_ link: GuestLink) async throws -> GuestLinkUsage? { try await core.ask("guestLinkUse", ["id": link.id]) }
    /// The link does not work any more, also for somebody who has it open. What was handed in stays. This syncs.
    public func revoke(_ link: GuestLink) async throws { try await core.tell("revokeGuestLink", ["id": link.id]) }
    /// Also opens a link again that is locked after wrong ones. This syncs.
    public func setPin(_ link: GuestLink, _ pin: String) async throws { try await core.tell("setGuestLinkPin", ["id": link.id, "pin": pin]) }

    // MARK: For a guest

    /// What a link says before the PIN. `link` is what `createReadLink` returned, or a whole address with it after the `#`.
    public static func read(_ link: String) async throws -> GuestLinkInfo { try await ask("read", ["link": link]) }
    /// The document with its files. Each time counts. Throws `GuestRefused` if the PIN is wrong.
    public static func open(_ link: String, pin: String) async throws -> GuestContent { try await ask("open", ["link": link, "pin": pin]) }
    /// Hands in a document, which only the readers of the link can open, and returns its id. It has `type` in the field of this
    /// name, and in `delivery` which link it came by.
    @discardableResult
    public static func send(_ link: String, pin: String, type: String, fields: JSON, files: [GuestFile] = []) async throws -> String {
        try await ask("send", ["link": link, "pin": pin, "kind": type, "fields": fields, "files": files])
    }
    private struct Refusal: Decodable { let refused: GuestRefused }
    private static func ask<T: Decodable>(_ what: String, _ more: [String: (any Encodable & Sendable)?]) async throws -> T {
        let answer = try await inBackground { try guest(request: write(request(what, more))) }
        if answer.hasPrefix(#"{"refused""#), let r: Refusal = try? MindooDB.read(answer) { throw r.refused }
        return try MindooDB.read(answer)
    }
}
