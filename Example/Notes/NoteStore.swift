import Foundation
import MindooDB
import Observation
import UIKit

struct Note: Codable, Sendable {
    var title: String
    var done = false
    var author = ""
}

/// The notes on screen follow the database: whoever changes it, the query runs again.
@MainActor @Observable
final class NoteStore {
    enum State { case loading, empty, waiting(String), ready }

    private(set) var state = State.loading
    private(set) var notes: [Doc<Note>] = []
    private(set) var status = ""
    private(set) var isSyncing = false
    /// The code to compare, as long as another device of this person has to approve this one.
    private(set) var unapproved: String?
    /// Other devices of this person that wait here.
    private(set) var devices: [OwnDevice] = []
    var search = "" { didSet { follow() } }
    var problem: String?
    var hasProblem: Bool { get { problem != nil } set { if !newValue { problem = nil } } }
    var hasServer: Bool { tenant?.server != nil }

    private var tenant: Tenant?
    @ObservationIgnored private var list: Task<Void, Never>?
    @ObservationIgnored private let directory = URL.applicationSupportDirectory.appending(path: "mindoodb")
    private var author: String { UserDefaults.standard.string(forKey: "author") ?? "" }

    init() {
        run(failed: .empty) { [self] in
            if Tenant.exists(at: directory) {
                show(try await Tenant.open(at: directory, password: Password.get()))
            } else {
                state = try Tenant.waitingCode(at: directory).map { .waiting($0) } ?? .empty
            }
        }
    }

    func create(name: String) {
        UserDefaults.standard.set(String(name.prefix { $0 != "/" }), forKey: "author")
        state = .loading
        run(failed: .empty) { [self] in
            show(try await Tenant.create(at: directory, label: "Notes", name: name, password: Password.get()))
            try leaveOutOfBackup()
        }
    }
    func join(link: String, name: String) {
        UserDefaults.standard.set(String(name.prefix { $0 != "/" }), forKey: "author")
        state = .loading
        run(failed: .empty) { [self] in
            let device = UIDevice.current.name
            state = .waiting(try await Tenant.askToJoin(at: directory, link: link, name: name, password: Password.get(), device: device))
            try leaveOutOfBackup()
        }
    }
    /// The password stays on this device, so on another one nobody could open it.
    private func leaveOutOfBackup() throws {
        var values = URLResourceValues(), place = directory
        values.isExcludedFromBackup = true
        try place.setResourceValues(values)
    }
    func enter() {
        run { [self] in
            if let tenant = try await Tenant.enter(at: directory, password: Password.get()), self.tenant == nil { show(tenant) }
        }
    }
    private func show(_ tenant: Tenant) {
        self.tenant = tenant
        state = .ready
        checkDevices()
        follow()
        // So that it also works in a network without internet.
        if hasServer { with { try await $0.startDirect(.network, label: UIDevice.current.name) } }
    }

    private func follow() {
        guard let tenant else { return }
        let found = search.isEmpty ? nil : Filter.field("title").contains("\(search)")
        list?.cancel()
        list = Task {
            do {
                for try await rows in tenant["notes"].observe(where: found, sortBy: ["done", "title"], as: Note.self) { notes = rows }
            } catch { report(error) }
        }
    }
    func add(_ title: String) {
        with { [author] in try await $0["notes"].create(Note(title: title, author: author)) }
    }
    func toggle(_ note: Doc<Note>) {
        with { try await $0["notes"].update(note.id, ["done": .bool(!note.fields.done)]) }
    }
    func delete(_ note: Doc<Note>) {
        with { try await $0["notes"].delete(note.id) }
    }
    private func checkDevices() {
        with { [self] tenant in
            unapproved = try await tenant.isApproved() ? nil : tenant.deviceCode
            devices = try await tenant.waitingDevices()
        }
    }
    func decide(_ device: OwnDevice, approve: Bool) {
        with { [self] in
            try await $0.decideDevice(device, approve: approve)
            checkDevices()
        }
    }
    func pause() { with { try await $0.pause() } }
    func sync() async {
        guard let tenant, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let r = try await tenant.sync("notes") { [self] in
                status = "\($0.isSending ? "Sending" : "Receiving"), \(Int($0.fraction * 100)) %"
            }
            status = r.received + r.sent > 0 ? "Received \(r.received), sent \(r.sent)" : ""
            // New keys may show notes that were there already.
            if unapproved != nil { follow() }
            checkDevices()
        } catch {
            print(error)
            await syncNearby(tenant)
        }
    }
    /// Without the server everything goes on, also with others who are here.
    private func syncNearby(_ tenant: Tenant) async {
        status = "Not synced"
        for device in (try? await tenant.devices()) ?? [] where device.isNearby {
            do {
                try await tenant.syncWith(device, "notes")
                status = "Synced with \(device.label)"
            } catch { print(error) }
        }
    }

    private func with(_ f: @escaping @MainActor (Tenant) async throws -> Void) {
        guard let tenant else { return }
        run { try await f(tenant) }
    }
    private func run(failed: State? = nil, _ f: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await f() } catch {
                report(error)
                if let failed { state = failed }
            }
        }
    }
    private func report(_ error: Error) {
        if error is CancellationError { return }
        if case MindooError.Failed(let reason) = error { problem = reason } else { problem = error.localizedDescription }
    }
}
