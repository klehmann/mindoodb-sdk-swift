import Foundation

/// Somebody who was let into the tenant, also after they were removed.
public struct Member: Decodable, Sendable, Identifiable {
    public struct Device: Decodable, Sendable, Identifiable {
        public let id: String
        public let label: String
        /// It gets nothing any more: an administrator removed it, or the person did.
        public let isRemoved: Bool
        /// It shall delete the tenant when it connects next.
        public let shallWipe: Bool
        public let isThis: Bool
    }
    public let name: String
    /// The person at this device.
    public let isMe: Bool
    /// Those that name the person. A group can be in others.
    public let groups: [String]
    public let devices: [Device]
    public var id: String { name }
}
public struct MemberGroup: Decodable, Sendable, Identifiable {
    public let name: String
    public let members: [String]
    public var id: String { name }
}
/// What a rule is about.
public enum AccessOperation: String, Codable, Sendable, CaseIterable {
    case create, change, delete, undelete, read
    /// Shortens what has to be read of a long history.
    case snapshot
    /// Documents of others, where people otherwise only see their own.
    case readOthers
    /// Leaving a document for people in a database that one cannot read.
    case deposit
    /// Language models, in apps that have some.
    case useAi, useVoice
}
/// What people may do where no rule says otherwise.
public struct Access: Codable, Sendable, Equatable {
    public var create: Bool, change: Bool, delete: Bool, undelete: Bool, read: Bool
    /// False: people only see the documents that they created.
    public var readOthers: Bool
    public init(create: Bool = true, change: Bool = true, delete: Bool = true, undelete: Bool = true, read: Bool = true, readOthers: Bool = true) {
        (self.create, self.change, self.delete, self.undelete, self.read, self.readOthers) = (create, change, delete, undelete, read, readOthers)
    }
}
/// Allows or forbids something to some people. Whatever forbids wins.
public struct AccessRule: Codable, Sendable, Identifiable, Equatable {
    /// Empty for a new one.
    public var id = ""
    public var operation: AccessOperation
    /// `*` for all. To read and to leave documents also the start of a name with a `*`.
    public var database: String
    public var allow: Bool
    /// Names, or `*/Acme` for all of Acme.
    public var people: [String]
    public var groups: [String]
    public var everyone: Bool
    public var admins: Bool
    /// Whoever created the document.
    public var author: Bool
    /// Only for documents that meet all of them, `["key": "status", "op": "equals", "value": "open"]`. The server cannot
    /// read documents, so the devices of the others check it.
    public var conditions: [JSON]?
    public var description: String?
    /// Only for `deposit`: for how many people one document may be.
    public var maxRecipients: Int?
    /// Only for `deposit`: how the ids of the documents may start.
    public var idPrefixes: [String]?
    public init(_ operation: AccessOperation, in database: String = "*", allow: Bool = true, people: [String] = [], groups: [String] = [],
                everyone: Bool = false, admins: Bool = false, author: Bool = false, conditions: [JSON]? = nil, description: String? = nil) {
        (self.operation, self.database, self.allow, self.people, self.groups) = (operation, database, allow, people, groups)
        (self.everyone, self.admins, self.author, self.conditions, self.description) = (everyone, admins, author, conditions, description)
    }
}

/// What to do, as the core reads it. What is nil is left out.
struct ManageRequest: Encodable {
    let `do`: String
    var name: String?, device: String?, wipe: Bool?
    var group: String?, members: [String]?
    var database: String?, access: Access?, rule: AccessRule?
    var operation: AccessOperation?, id: String?, fields: JSON?
    var reason: String?, code: String?, allow: Bool?, password: String?
}
extension Mindoo {
    func manage<T: Decodable>(_ request: ManageRequest) async throws -> T {
        try await inBackground { try read(self.manage(request: write(request))) }
    }
    /// For what has no answer.
    func order(_ request: ManageRequest) async throws { let _: JSON = try await manage(request) }
}

/// Who is in the tenant, in which groups, and what they may do. Members can read all of it, only administrators can
/// change it, and others get it with the next `sync` on both sides.
///
/// ```swift
/// try await team.administration.addToGroup("Editors", ["Ben Miller/Acme"])
/// try await team.administration.setAccess(Access(change: false, delete: false))
/// try await team.administration.setRule(AccessRule(.change, in: "notes", groups: ["Editors"]))
/// try await team.sync()
/// ```
public struct Administration: Sendable {
    let core: Mindoo

    /// Everybody who was let in, also those who were removed.
    public func members() async throws -> [Member] { try await core.manage(ManageRequest(do: "members")) }
    /// Takes one device away from somebody, or all. It gets nothing any more, and nothing new from it counts. It keeps what
    /// it has, unless you `wipe` it: then it deletes the tenant when it connects next. Also for a device that is out already.
    public func removeMember(_ name: String, device: Member.Device? = nil, wipe: Bool = false) async throws {
        try await core.order(ManageRequest(do: "removeMember", name: name, device: device?.id, wipe: wipe))
    }
    /// As long as the device has not connected. It stays removed.
    public func cancelWipe(_ name: String, device: Member.Device? = nil) async throws {
        try await core.order(ManageRequest(do: "cancelWipe", name: name, device: device?.id))
    }

    public func groups() async throws -> [MemberGroup] { try await core.manage(ManageRequest(do: "groups")) }
    /// Makes the group if there is none. Members are people, other groups, or all below a level such as `*/Acme`.
    public func addToGroup(_ group: String, _ members: [String]) async throws {
        try await core.order(ManageRequest(do: "addToGroup", group: group, members: members))
    }
    public func removeFromGroup(_ group: String, _ members: [String]) async throws {
        try await core.order(ManageRequest(do: "removeFromGroup", group: group, members: members))
    }
    /// Rules that name it stay.
    public func deleteGroup(_ group: String) async throws { try await core.order(ManageRequest(do: "deleteGroup", group: group)) }

    /// Nil: there are no limits, everybody may do everything, and no rule counts. A new tenant begins like that. For a
    /// database with what counts for all, where it has nothing of its own.
    public func access(for database: String? = nil) async throws -> Access? {
        try await core.manage(ManageRequest(do: "access", database: database))
    }
    /// What people may do where no rule says otherwise. Without a database it is for all of them, and switches limits on:
    /// only then those of a database and rules count.
    public func setAccess(_ access: Access, for database: String? = nil) async throws {
        try await core.order(ManageRequest(do: "setAccess", database: database, access: access))
    }
    /// Switches all limits off, also rules. With a database: it is like the others again.
    public func clearAccess(for database: String? = nil) async throws {
        try await core.order(ManageRequest(do: "setAccess", database: database))
    }
    public func rules() async throws -> [AccessRule] { try await core.manage(ManageRequest(do: "rules")) }
    /// Adds a rule, or replaces the one with this id. Returns the id.
    @discardableResult public func setRule(_ rule: AccessRule) async throws -> String {
        try await core.manage(ManageRequest(do: "setRule", rule: rule))
    }
    public func deleteRule(_ id: String) async throws { try await core.order(ManageRequest(do: "deleteRule", id: id)) }
}
