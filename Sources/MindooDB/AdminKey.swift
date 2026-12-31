import Foundation

/// What this device can do as administrator.
public struct AdminKeyState: Decodable, Sendable, Equatable {
    public enum Access: String, Decodable, Sendable {
        /// The person is no administrator.
        case none
        /// Everything: only this device has the key.
        case whole
        /// Another device of the person, or the sheet, has to open the key.
        case locked
        /// Another device was asked and has not answered yet.
        case asked
        /// The person said no there.
        case refused
        /// Everything, for a few minutes.
        case open
    }
    public let access: Access
    /// The labels of the devices with a part.
    public let devices: [String]
    /// It is the key of whoever founded the tenant, which can make others administrators, and not one of this device alone.
    public let isFounder: Bool
    private let until: Double?
    /// If it is open.
    public var openUntil: Date? { until.map { Date(timeIntervalSince1970: $0 / 1000) } }
}
public struct AdminKeySheet: Decodable, Sendable {
    /// To print, best as a QR code: nobody can show it again.
    public let code: String
    /// The labels of the devices with a part.
    public let devices: [String]
}
/// Another device of the person wants to act as administrator.
public struct AdminKeyRequest: Decodable, Sendable, Identifiable {
    public let id: String
    /// The label of that device.
    public let device: String
    /// What for, as that device says.
    public let reason: String
}

/// The key that makes a person administrator. At first it is whole on the device that founded the tenant, and is lost
/// with it. Once it is shared, each device of the person has a part, and any two open it together, or one with the sheet.
///
/// ```swift
/// let sheet = try await phone.adminKey.share()             // after a second device was added: print sheet.code
///
/// try await tablet.adminKey.ask("Let Ben in")              // later, to be administrator for five minutes
/// try await phone.sync()
/// for request in try await phone.adminKey.requests() {     // show it, and only if the person agrees:
///     try await phone.adminKey.answer(request, allow: true)
/// }
/// try await tablet.sync()                                  // now adminKey.state() is open there
/// ```
public struct AdminKey: Sendable {
    let core: Mindoo

    public func state() async throws -> AdminKeyState { try await core.manage(ManageRequest(do: "adminKey")) }
    /// Gives each device of the person a part, and returns a sheet to print: with it, one device alone can open the key,
    /// also a new one after all others were lost. Nobody can show it again. It needs the server, a second device, and the
    /// whole or an open key. Do it again after a device was lost, once that one is removed, and destroy the earlier sheet:
    /// the key stays the same, so a lost device and that sheet still open it. A device that is added while the key is open gets a part too.
    ///
    /// Without `devices`, all of the person's devices get a part. That fails if a device that has been removed had added some
    /// of them, since a thief may have done it: look at `addedBy` of your own `devices` in `members`, remove those you do not
    /// know, and pass the others.
    public func share(devices: [MemberDevice]? = nil) async throws -> AdminKeySheet {
        try await core.manage(ManageRequest(do: "shareAdminKey", devices: devices?.map(\.id)))
    }
    /// Asks the other devices of the person to open the key here. They show the `reason`. After a `sync` there and one
    /// here, `state` has the answer. Nobody answers after ten minutes.
    public func ask(_ reason: String) async throws { try await core.order(ManageRequest(do: "askForAdminKey", reason: reason)) }
    /// The same, and waits for the answer, for at most `timeout`: after ten minutes nobody can answer any more. No `sync` is
    /// needed here. `access` is `.open` if the person agreed, `.refused` if not, and `.asked` if nobody has answered. The
    /// other device has to learn of it, see `requests`.
    public func askAndWait(_ reason: String, timeout: Duration = .seconds(600)) async throws -> AdminKeyState {
        try await core.order(ManageRequest(do: "askForAdminKey", reason: reason, waits: true))
        let looks = AsyncStream<Void>(bufferingPolicy: .bufferingNewest(1)) { look in
            // Without a server the answer comes directly from the other device.
            let news = Task { for try await _ in changes({ try core.followServer(listener: $0) }) { look.yield() } }
            let clock = Task {
                let end = ContinuousClock.now + timeout
                while true {
                    look.yield()
                    let left = end - ContinuousClock.now
                    if left <= .zero { return look.finish() }
                    try await Task.sleep(for: min(left, .seconds(10)))
                }
            }
            look.onTermination = { _ in news.cancel(); clock.cancel() }
        }
        for await _ in looks {
            let state: AdminKeyState = try await core.manage(ManageRequest(do: "adminAnswer"))
            if state.access != .asked { return state }
        }
        try Task.checkCancellation()
        return try await state()
    }
    /// Opens the key with the code of the sheet.
    public func open(_ code: String) async throws { try await core.order(ManageRequest(do: "openAdminKey", code: code)) }
    /// Before the five minutes are over.
    public func lock() async throws { try await core.order(ManageRequest(do: "lockAdminKey")) }
    /// What the other devices of the person ask this one, after a `sync`.
    public func requests() async throws -> [AdminKeyRequest] { try await core.manage(ManageRequest(do: "adminKeyRequests")) }
    /// Let the person decide: whoever has the other device in hand is administrator then.
    public func answer(_ request: AdminKeyRequest, allow: Bool) async throws {
        try await core.order(ManageRequest(do: "answerAdminKey", id: request.id, allow: allow))
    }
}
