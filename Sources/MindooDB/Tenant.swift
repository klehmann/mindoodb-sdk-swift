import Foundation

private let queue = DispatchQueue(label: "mindoodb", qos: .userInitiated, attributes: .concurrent)

/// The library waits for the disk and the network, so its calls run on threads of their own.
func inBackground<T>(_ work: @escaping () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { done in
        queue.async { done.resume(with: Result(catching: work)) }
    }
}
/// `changed` comes on any thread and must not wait.
private final class Listener: ChangeListener, @unchecked Sendable {
    let tell: @Sendable () -> Void
    init(_ tell: @escaping @Sendable () -> Void) { self.tell = tell }
    func changed() { tell() }
}
private final class Progress: SyncListener {
    let tell: @MainActor @Sendable (SyncProgress) -> Void
    init(_ tell: @escaping @MainActor @Sendable (SyncProgress) -> Void) { self.tell = tell }
    func progressed(progress: SyncProgress) {
        // In this order, which a `Task` for each would not promise.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.tell(progress) } }
    }
}
/// Changes that come faster than they are looked at count as one. With `andNow` there is also one
/// at the beginning, after which none is missed.
func changes(andNow: Bool = false, _ start: @escaping (ChangeListener) throws -> AnyObject) -> AsyncThrowingStream<Void, Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { stream in
        queue.async {
            do {
                let subscription = try start(Listener { stream.yield() })
                stream.onTermination = { _ in withExtendedLifetime(subscription) {} }
                if andNow { stream.yield() }
            } catch {
                stream.finish(throwing: error)
            }
        }
    }
}

/// What `read` returns, now and after every change.
func following<T: Sendable>(_ start: @escaping (ChangeListener) throws -> AnyObject,
                            _ read: @escaping () async throws -> T) -> AsyncThrowingStream<T, Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { stream in
        let task = Task {
            do {
                for try await _ in changes(andNow: true, start) { stream.yield(try await read()) }
                stream.finish()
            } catch {
                stream.finish(throwing: error)
            }
        }
        stream.onTermination = { _ in task.cancel() }
    }
}

/// A tenant on this device: the databases that some people share, with the keys of one of them.
/// Everything is in one directory.
///
/// ```swift
/// let team = try await Tenant.create(at: directory, label: "Our team", name: "Anna Smith/Acme", password: password)
/// let notes = team["notes"]
/// let id = try await notes.create(["title": "Milk"])
/// ```
public struct Tenant: @unchecked Sendable {
    /// The generated interface, whose calls wait.
    public let core: Mindoo

    // MARK: Getting in

    public static func exists(at directory: URL) -> Bool { hasTenant(dir: directory.path) }
    /// Founds a tenant, of which this device is the administrator. People read its `label`; its `id`
    /// is made here and is unique. `name` is the person with their organization, `Anna Smith/Acme` or
    /// `cn=Anna Smith/o=Acme`: rules can then apply to all of Acme. `storage` cannot be changed later.
    public static func create(at directory: URL, label: String, name: String, password: String, storage: Storage = .encrypted) async throws -> Tenant {
        try await inBackground {
            try setStorage(dir: directory.path, storage: storage)
            return Tenant(core: try Mindoo.create(dir: directory.path, label: label, name: name, password: password))
        }
    }
    public static func open(at directory: URL, password: String) async throws -> Tenant {
        try await inBackground { Tenant(core: try Mindoo.open(dir: directory.path, password: password)) }
    }
    /// Asks to be let into a tenant. Returns a code to compare with the administrator. Then
    /// `enter` until it returns something. `name` as in `create`.
    public static func askToJoin(at directory: URL, link: String, name: String, password: String, device: String,
                                 storage: Storage = .encrypted) async throws -> String {
        try await inBackground {
            try setStorage(dir: directory.path, storage: storage)
            return try MindooDB.askToJoin(dir: directory.path, link: link, name: name, password: password, device: device)
        }
    }
    /// Asks to be let into a tenant without a link. Returns a text without secrets for a device that can let this one
    /// in, to show as QR code or to send: one of the same person (`addOwnDevice` there), or an administrator's
    /// (`readRequest` there). Then `enter` with the address of the server.
    public static func requestToJoin(at directory: URL, name: String, password: String, device: String,
                                     storage: Storage = .encrypted) async throws -> String {
        try await inBackground {
            try setStorage(dir: directory.path, storage: storage)
            return try MindooDB.requestToJoin(dir: directory.path, name: name, password: password, device: device)
        }
    }
    /// What `requestToJoin` returned, as long as it is waiting.
    public static func waitingRequest(at directory: URL) throws -> String? { try MindooDB.waitingRequest(dir: directory.path) }
    /// The code of a request that is still waiting.
    public static func waitingCode(at directory: URL) throws -> String? { try MindooDB.waitingCode(dir: directory.path) }
    /// So many seconds the server wants to be left alone, if this device, or others with the same address on the
    /// internet, asked it too often. Until then `enter` returns nil whether somebody let it in or not.
    public static func secondsToWait(at directory: URL) -> Int? { MindooDB.secondsToWait(dir: directory.path).map(Int.init) }
    /// Nil as long as nobody let this device in. Asking every 15 seconds is enough, servers limit it. After
    /// `requestToJoin` it needs the address of the `server` once, or what an administrator with another program
    /// answered, `mdb://join-response/…`.
    public static func enter(at directory: URL, password: String, server: String? = nil) async throws -> Tenant? {
        try await inBackground { try MindooDB.enter(dir: directory.path, password: password, server: server).map(Tenant.init) }
    }
    /// Makes this device one of somebody who has lost all of theirs, with the `help` of two contacts, see `Recovery.help`,
    /// or with one sheet and its password. `password` is a new one for this device. Nil if the server wants to be left
    /// alone: then call this again later. Contacts are renewed: what the two gave is worthless afterwards.
    public static func recover(at directory: URL, password: String, device: String, help: [Help], server: String? = nil,
                               storage: Storage = .encrypted) async throws -> Tenant? {
        try await inBackground {
            try setStorage(dir: directory.path, storage: storage)
            return try MindooDB.recover(dir: directory.path, password: password, device: device, help: write(help), server: server).map(Tenant.init)
        }
    }

    public var id: String { core.tenantId() }
    /// What people call the tenant. Only members can read it.
    public func label() async throws -> String { try await inBackground { try core.label() } }
    public func database(_ name: String) -> Database { Database(core: core, name: name) }
    /// `team["notes"]` is short for `team.database("notes")`.
    public subscript(name: String) -> Database { database(name) }
    /// When the app goes to the background: the next start is quicker.
    public func pause() async throws { try await inBackground { try core.pause() } }

    // MARK: The server

    public var server: String? { core.server() }
    /// Also while the key is locked, see `adminKey`.
    public var isAdmin: Bool { core.isAdmin() }
    /// Only on this device, and nobody else learns of it. The data stays as it is: the password protects the keys to it.
    /// If the app is ended meanwhile, either the old or the new one is right.
    public func changePassword(from old: String, to new: String) async throws {
        try await inBackground { try core.changePassword(old: old, new: new) }
    }
    /// Puts the tenant on a server. `user` is the identity file of somebody who may create
    /// tenants there.
    public func publish(to url: URL, user: String? = nil, password: String? = nil) async throws {
        try await inBackground { try core.publish(url: url.absoluteString, user: user, password: password) }
    }
    /// With the server: the databases that are here, and these. `progress` is told after each batch how far it is.
    /// Cancelling the task ends it soon; the next one goes on from there.
    @discardableResult
    public func sync(_ databases: String..., progress: (@MainActor @Sendable (SyncProgress) -> Void)? = nil) async throws -> SyncResult {
        try await run(nil, databases, progress)
    }
    public func sync(_ databases: [String], progress: (@MainActor @Sendable (SyncProgress) -> Void)? = nil) async throws -> SyncResult {
        try await run(nil, databases, progress)
    }
    private func run(_ device: Device?, _ databases: [String], _ progress: (@MainActor @Sendable (SyncProgress) -> Void)?) async throws -> SyncResult {
        let result = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await inBackground { try core.sync(device: device?.id, dbs: databases, listener: progress.map(Progress.init)) }
        } onCancel: { core.cancelSync() }
        if result.cancelled { throw CancellationError() }
        return result
    }
    /// Something is new on the server, or the connection is back: time for `sync`.
    public var serverChanges: AsyncThrowingStream<Void, Error> { changes { try core.followServer(listener: $0) } }

    // MARK: Directly between devices

    /// From now on other devices of the tenant can sync with this one, without the server. They learn
    /// about it by the next `sync`. `label` is what people call this device. An app for iOS names
    /// `_mindoodb._udp` below `NSBonjourServices` in its Info.plist, and says why in
    /// `NSLocalNetworkUsageDescription`.
    public func startDirect(_ reach: Reach = .everywhere, label: String) async throws {
        try await inBackground { try core.startDirect(reach: reach, label: label) }
    }
    public func stopDirect() async throws { try await inBackground { core.stopDirect() } }
    public var isDirect: Bool { core.isDirect() }
    /// The others that can be reached, as far as this device knows by its last sync.
    public func devices() async throws -> [Device] { try await inBackground { try core.devices() } }
    /// As `sync`, with one of these devices.
    @discardableResult
    public func syncWith(_ device: Device, _ databases: String..., progress: (@MainActor @Sendable (SyncProgress) -> Void)? = nil) async throws -> SyncResult {
        try await run(device, databases, progress)
    }

    // MARK: People and devices

    /// A link with which people can ask to join. `label` is a note for administrators. With a `person`, such as `Ben
    /// Miller/Acme`, it is only for them and needs no code: whoever has the link is taken for them.
    public func invite(label: String? = nil, days: Int = 7, person: String? = nil) async throws -> String {
        try await inBackground { try core.invite(label: label, days: UInt32(clamping: days), person: person) }
    }
    /// What `requestToJoin` returned on another device. Compare the `code`, then `decideRequest`.
    public func readRequest(_ text: String) async throws -> JoinRequest { try await inBackground { try core.readRequest(text: text) } }
    public func joinRequests() async throws -> [JoinRequest] { try await inBackground { try core.joinRequests() } }
    public func decideRequest(_ request: JoinRequest, accept: Bool) async throws {
        try await inBackground { try core.decideJoinRequest(id: request.id, accept: accept) }
    }
    /// The databases of the tenant that this device has something of, each with how many changes are not on the server yet.
    /// There may be more on the server.
    public func databases() async throws -> [LocalDatabase] { try await inBackground { try core.databases() } }
    /// Deletes a database from this device, with its files and what drafts changed in it. It stays on the server and with
    /// others, and comes back when `sync` gets its name. Fails if there are changes that are not on the server, unless
    /// `unsentToo`: they are lost then.
    public func deleteDatabase(_ name: String, unsentToo: Bool = false) async throws {
        try await inBackground { try core.deleteDatabase(db: name, unsentToo: unsentToo) }
    }
    /// Deletes all of the tenant from this device, also the keys. The server and others keep what they have, but this
    /// device has to join again. Fails if there are changes that are not on the server, or if this device founded the
    /// tenant and so has the only keys of its administrator, unless `anyway`. Then nothing can be done with this object.
    public func deleteFromDevice(anyway: Bool = false) async throws {
        try await inBackground { try core.deleteTenant(anyway: anyway) }
    }
    /// Whether this device may add others of the same person. Administrators can take that right.
    public func canAddDevices() async throws -> Bool { try await inBackground { try core.canAddDevices() } }
    /// Lets another device of the same person in, without an administrator, and gives it the keys. `request` is what
    /// `requestToJoin` returned there. Whoever has that device can read all that this person can, so take the request
    /// from its screen, or compare the code of `readRequest` first.
    public func addOwnDevice(_ request: String) async throws { try await inBackground { try core.addOwnDevice(request: request) } }
    /// Those that were added with `addOwnDevice`.
    public func ownDevices() async throws -> [OwnDevice] { try await inBackground { try core.ownDevices() } }
    /// From the next `sync` on it gets nothing any more. If it was stolen, an administrator has to remove it: it can
    /// add devices itself.
    public func removeOwnDevice(_ device: OwnDevice) async throws { try await inBackground { try core.removeOwnDevice(id: device.id) } }
    /// Whether this device has the keys of its person. If an administrator let it in, another one has to approve it.
    public func isApproved() async throws -> Bool { try await inBackground { try core.isApproved() } }
    /// Members, groups and rights.
    public var administration: Administration { Administration(core: core) }
    public var adminKey: AdminKey { AdminKey(core: core) }
    public var recovery: Recovery { Recovery(core: core) }
    /// Keys for some people of the tenant.
    public var keys: Keys { Keys(core: core) }
    /// Links for people who are not in the tenant.
    public var guests: Guests { Guests(core: core) }
    /// Apps, databases and services that administrators set up for others.
    public var provisioning: Provisioning { Provisioning(core: core) }
    /// For comparing before another device approves this one.
    public var deviceCode: String { core.deviceCode() }
    public func waitingDevices() async throws -> [OwnDevice] { try await inBackground { try core.waitingDevices() } }
    public func decideDevice(_ device: OwnDevice, approve: Bool) async throws {
        try await inBackground { try core.decideDevice(id: device.id, approve: approve) }
    }
}
