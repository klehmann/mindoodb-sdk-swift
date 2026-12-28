import Foundation

public struct RecoveryContacts: Decodable, Sendable {
    public let names: [String]
    /// False if an administrator has withdrawn it: then name them again.
    public let isActive: Bool
    private let since: Double
    /// When they were named.
    public var date: Date { Date(timeIntervalSince1970: since / 1000) }
}
/// What somebody hands to a person who has lost their devices, or a sheet with its password.
public struct Help: Codable, Sendable, Equatable {
    /// To send or to show as a QR code.
    public var text: String
    /// To say in another way, such as on the phone.
    public var password: String
    public init(text: String, password: String) { (self.text, self.password) = (text, password) }
}
/// What would be left after this device was lost.
public struct RecoveryProtection: Decodable, Sendable, Equatable {
    /// Of the person, with this one.
    public let devices: Int
    /// Two of them can still help.
    public let hasContacts: Bool
    public let hasSheet: Bool
    /// By any of them. Otherwise nobody can bring the person back.
    public let isProtected: Bool
}

/// Ways back for a person who has lost all devices. Without one, nobody can bring them back, not even an administrator:
/// what they had is encrypted with keys that only their devices have. See `Tenant.recover`.
///
/// ```swift
/// try await anna.recovery.setContacts(["Ben Miller/Acme", "Cleo Jones/Acme", "Dora Lee/Acme"])
///
/// // Anna has lost her phone and calls two of them.
/// let help = [try await ben.recovery.help("Anna Smith/Acme"), try await cleo.recovery.help("Anna Smith/Acme")]
/// let back = try await Tenant.recover(at: directory, password: newPassword, device: "New phone", help: help)
/// ```
public struct Recovery: Sendable {
    let core: Mindoo

    /// Any two of these people can bring the person back from now on, and could also act as them if they agreed to.
    /// Replaces an earlier choice. It needs the server.
    public func setContacts(_ names: [String]) async throws {
        try await core.order(ManageRequest(do: "setRecoveryContacts", members: names))
    }
    public func contacts() async throws -> RecoveryContacts? { try await core.manage(ManageRequest(do: "recoveryContacts")) }
    public func removeContacts() async throws { try await core.order(ManageRequest(do: "removeRecoveryContacts")) }
    /// Who has named the person at this device.
    public func peopleToHelp() async throws -> [String] { try await core.manage(ManageRequest(do: "peopleToHelp")) }
    /// For somebody who has lost their devices: a text to send and a password to say in another way. Only after talking to
    /// them, since others may pretend to have lost a device.
    public func help(_ name: String) async throws -> Help { try await core.manage(ManageRequest(do: "helpToRecover", name: name)) }
    /// A text to print, best as a QR code, that brings the person back together with this password of at least 8
    /// characters. It can be used more than once. Earlier ones are worthless then. It needs the server.
    public func createSheet(password: String) async throws -> String {
        try await core.manage(ManageRequest(do: "createRecoverySheet", password: password))
    }
    /// No sheet works any more.
    public func removeSheets() async throws { try await core.order(ManageRequest(do: "removeRecoverySheets")) }
    /// Whether the person could come back after losing this device.
    public func protection() async throws -> RecoveryProtection { try await core.manage(ManageRequest(do: "recoveryProtection")) }
}
