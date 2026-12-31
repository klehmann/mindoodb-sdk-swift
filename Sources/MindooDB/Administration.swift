import Foundation

/// Somebody who was let into the tenant, also after they were removed.
public struct Member: Decodable, Sendable, Identifiable {
    public let name: String
    /// The person at this device.
    public let isMe: Bool
    /// Those that name the person. A group can be in others.
    public let groups: [String]
    public let devices: [MemberDevice]
    public var id: String { name }
}
public struct MemberDevice: Decodable, Sendable, Identifiable {
    public let id: String
    public let label: String
    /// It gets nothing any more: an administrator removed it, or the person did.
    public let isRemoved: Bool
    /// It shall delete the tenant when it connects next.
    public let shallWipe: Bool
    public let isThis: Bool
    /// The `id` of the device that added it. Nil if an administrator let it in.
    public let addedBy: String?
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
    var devices: [String]?, waits: Bool?
}
extension Mindoo {
    func manage<T: Decodable>(_ request: ManageRequest) async throws -> T {
        try await inBackground { try read(self.manage(request: write(request))) }
    }
    /// For what has no answer.
    func order(_ request: ManageRequest) async throws { let _: JSON = try await manage(request) }
}

extension Mindoo {
    /// The same, for what few need.
    func ask<T: Decodable>(_ what: String, _ more: [String: (any Encodable & Sendable)?] = [:]) async throws -> T {
        try await inBackground { try read(self.manage(request: write(request(what, more)))) }
    }
    func tell(_ what: String, _ more: [String: (any Encodable & Sendable)?] = [:]) async throws { let _: JSON = try await ask(what, more) }
}
func request(_ what: String, _ more: [String: (any Encodable & Sendable)?]) throws -> [String: JSON] {
    var all: [String: JSON] = ["do": .string(what)]
    for (name, value) in more { if let value { all[name] = try read(write(value)) } }
    return all
}
func milliseconds(_ date: Date?) -> Int64? { date.map { Int64($0.timeIntervalSince1970 * 1000) } }

/// Somebody whom the founder of the tenant made an administrator, at one device.
public struct Admin: Decodable, Sendable, Identifiable {
    public enum Status: String, Decodable, Sendable {
        /// The time has not come.
        case scheduled
        case active
        /// Active, and the end is set.
        case ending
        case ended
    }
    public let id: String
    public let name: String
    /// What the device is called.
    public let label: String
    public let status: Status
    public let isThis: Bool
    private let since: Double, end: Double?
    public var from: Date { Date(timeIntervalSince1970: since / 1000) }
    public var until: Date? { end.map { Date(timeIntervalSince1970: $0 / 1000) } }
    enum CodingKeys: String, CodingKey { case id, name, label, status, isThis, since = "from", end = "until" }
}
/// Who asks to become an administrator.
public struct AdminRequest: Decodable, Sendable {
    public let name: String
    /// What the device is called.
    public let label: String
    /// To compare with the one on their screen.
    public let code: String
}
/// Documents that all devices and servers erase.
public struct Purge: Decodable, Sendable, Identifiable {
    public let id: String
    public let database: String
    public let documents: [String]
    public let reason: String?
    private let at: Double
    public var date: Date { Date(timeIntervalSince1970: at / 1000) }
    enum CodingKeys: String, CodingKey { case id, database, documents, reason, at = "date" }
}
/// A server that says when it received something.
public struct TrustedServer: Decodable, Sendable, Identifiable {
    public let id: String
    /// Nil if nobody noted it.
    public let url: String?
}
public struct GroupMail: Decodable, Sendable, Equatable {
    public let group: String
    public let address: String
}
/// Its databases are `tmail_<id>` for mail and `tcal_<id>` for appointments, which only the group can read. Others can put
/// something in.
public struct TeamMailbox: Decodable, Sendable, Identifiable {
    public let group: String
    public let id: String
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
    public func removeMember(_ name: String, device: MemberDevice? = nil, wipe: Bool = false) async throws {
        try await core.order(ManageRequest(do: "removeMember", name: name, device: device?.id, wipe: wipe))
    }
    /// As long as the device has not connected. It stays removed.
    public func cancelWipe(_ name: String, device: MemberDevice? = nil) async throws {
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

    // MARK: Further administrators

    /// Makes this device a key of its own to administer the tenant with. Send the answer to whoever founded the tenant, who
    /// gives it to `addAdmin`. It counts after a `sync` there and then here. Asking again gives the same key. `device` is what
    /// people call this device, `password` that of the tenant here.
    public func requestToBeAdmin(device: String, password: String) async throws -> String {
        try await core.ask("requestToBeAdmin", ["label": device, "password": password])
    }
    /// Who asks. Compare the code with the one on their screen before `addAdmin`.
    public func readAdminRequest(_ request: String) async throws -> AdminRequest { try await core.ask("readAdminRequest", ["request": request]) }
    /// They may do all that the founder can, but not make others administrators or decide which servers are trusted.
    /// `from`: not before that time.
    public func addAdmin(_ request: String, from: Date? = nil) async throws {
        try await core.tell("addAdmin", ["request": request, "from": milliseconds(from)])
    }
    /// Those whom the founder added, also after their time is over.
    public func admins() async throws -> [Admin] { try await core.ask("admins") }
    /// From `date` on, or at once, what they do as administrator does not count any more. What they did stays.
    public func endAdmin(_ admin: Admin, date: Date? = nil) async throws {
        try await core.tell("endAdmin", ["id": admin.id, "at": milliseconds(date)])
    }
    /// Takes the end back, also one that has passed: then they are administrator again from now on.
    public func resumeAdmin(_ admin: Admin) async throws { try await core.tell("resumeAdmin", ["id": admin.id]) }

    // MARK: Databases and servers

    /// Erases documents with their history and files, here at once, and on servers and all other devices when they sync.
    /// Nothing brings them back. Returns the id of the order.
    @discardableResult public func purge(_ database: String, documents: [String], reason: String? = nil) async throws -> String {
        try await core.ask("purge", ["database": database, "documents": documents, "reason": reason])
    }
    /// What administrators had erased, the latest first.
    public func purges() async throws -> [Purge] { try await core.ask("purges") }
    /// For devices and servers that have not done it yet. What is erased stays erased there, but a device that still has a
    /// document brings it back.
    public func cancelPurge(_ purge: Purge) async throws { try await core.tell("cancelPurge", ["id": purge.id]) }
    /// Nil: everybody in the tenant can start a database.
    public func allowedDatabases() async throws -> [String]? { try await core.ask("allowedDatabases") }
    /// From now on, everybody, also administrators, can only open and sync these databases. What is there already in others
    /// stays where it is. Nil: all.
    public func setAllowedDatabases(_ databases: [String]?) async throws { try await core.tell("setAllowedDatabases", ["databases": databases]) }
    /// Those whose word counts for when something was written, see `Database.asOf` with `confirmed`. `publish` adds the
    /// server of the tenant.
    public func trustedServers() async throws -> [TrustedServer] { try await core.ask("trustedServers") }
    /// Asks the server at this address for its key. Only for whoever founded the tenant.
    public func trustServer(_ url: URL) async throws { try await core.tell("trustServer", ["url": url.absoluteString]) }
    /// Its word does not count any more for what comes from now on.
    public func distrustServer(_ server: TrustedServer) async throws { try await core.tell("distrustServer", ["id": server.id]) }

    // MARK: Mail of groups

    /// Where mail for all members of a group goes.
    public func groupMails() async throws -> [GroupMail] { try await core.ask("groupMails") }
    /// Nil takes the address away.
    public func setGroupMail(_ group: String, _ address: String?) async throws {
        try await core.tell("setGroupMail", ["group": group, "address": address])
    }
    public func teamMailboxes() async throws -> [TeamMailbox] { try await core.ask("teamMailboxes") }
    /// Gives a group the databases of a `TeamMailbox`. Returns the id. One that is there stays.
    @discardableResult public func createTeamMailbox(_ group: String) async throws -> String { try await core.ask("createTeamMailbox", ["group": group]) }
    /// Nobody can read its databases any more.
    public func removeTeamMailbox(_ group: String) async throws { try await core.tell("removeTeamMailbox", ["group": group]) }
}
