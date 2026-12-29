import Foundation

/// Who something is for. `*/Acme` is no person here: use a group.
public struct Audience: Codable, Sendable, Equatable {
    public var people: [String], groups: [String]
    public var exceptPeople: [String], exceptGroups: [String]
    public init(people: [String] = [], groups: [String] = [], exceptPeople: [String] = [], exceptGroups: [String] = []) {
        (self.people, self.groups, self.exceptPeople, self.exceptGroups) = (people, groups, exceptPeople, exceptGroups)
    }
}
/// An app that people get.
public struct PublishedApp: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var version: String
    public var title: String
    public var comment: String?
    /// How the program registers it. In MindooDB Haven, what it exports for an app.
    public var data: JSON?
    public var audience: Audience
    public init(id: String, version: String = "", title: String = "", comment: String? = nil, data: JSON? = nil, audience: Audience) {
        (self.id, self.version, self.title, self.comment, self.data, self.audience) = (id, version, title, comment, data, audience)
    }
}
/// Databases that people have on their devices.
public struct SyncSetup: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var comment: String?
    public var databases: [String]
    /// People cannot change it. Otherwise it is what they start with.
    public var isRequired: Bool
    public var audience: Audience
    public init(id: String, title: String = "", comment: String? = nil, databases: [String], isRequired: Bool = false, audience: Audience) {
        (self.id, self.title, self.comment, self.databases, self.isRequired, self.audience) = (id, title, comment, databases, isRequired, audience)
    }
}
public struct SyncedDatabase: Decodable, Sendable, Equatable {
    public let database: String
    public let isRequired: Bool
}
/// What programs work with outside of the tenant.
public enum Service: String, Encodable, Sendable, CaseIterable {
    /// Language models: `allowedEndpoints`, `defaultEndpoint`, `denyUse`, `voice`.
    case llm
    /// Calls: `gatewayUrl`, `mediaUrls`.
    case media
    /// Websites for events and bookings: `gatewayUrl`, `eventsUrl`, `bookingUrl`.
    case events
}

/// What administrators decide for the programs of the people: which apps they get, which databases they have on their devices,
/// and which services programs may use. MindooDB Haven follows it, and so can yours. No server enforces it.
///
/// ```swift
/// let sales = Audience(groups: ["Sales"])
/// try await team.provisioning.publishSyncSetup(SyncSetup(id: "sales", databases: ["customers"], audience: sales))
///
/// // On the devices of the others.
/// try await team.sync(team.provisioning.myDatabases().map(\.database))
/// ```
public struct Provisioning: Sendable {
    let core: Mindoo

    /// All that administrators hand out.
    public func apps() async throws -> [PublishedApp] { try await core.ask("apps") }
    /// Those for the person at this device.
    public func myApps() async throws -> [PublishedApp] { try await core.ask("myApps") }
    /// Takes the place of one with this id.
    public func publishApp(_ app: PublishedApp) async throws { try await core.tell("publishApp", ["app": app]) }
    public func withdrawApp(_ id: String) async throws { try await core.tell("withdrawApp", ["id": id]) }
    public func syncSetups() async throws -> [SyncSetup] { try await core.ask("syncSetups") }
    /// What the person at this device shall have, for `sync`.
    public func myDatabases() async throws -> [SyncedDatabase] { try await core.ask("myDatabases") }
    /// Takes the place of one with this id.
    public func publishSyncSetup(_ setup: SyncSetup) async throws { try await core.tell("publishSyncSetup", ["setup": setup]) }
    public func withdrawSyncSetup(_ id: String) async throws { try await core.tell("withdrawSyncSetup", ["id": id]) }
    /// The settings of a service, see `Service`. Nil if administrators have not set any.
    public func service(_ service: Service) async throws -> JSON? { try await core.ask("service", ["service": service]) }
    /// Nil takes them away.
    public func setService(_ service: Service, _ settings: JSON?) async throws { try await core.tell("setService", ["service": service, "settings": settings]) }
}
