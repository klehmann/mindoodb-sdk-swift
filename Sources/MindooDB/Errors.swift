import Foundation

/// What a program can react to. The text of an error is for people and says more. There may be more of them later.
public enum ErrorKind: String, CaseIterable, Sendable {
    /// It opens nothing: neither the tenant on this device, nor the key of an administrator, nor a sheet for recovery.
    case wrongPassword
    /// No server is set, or none was named.
    case noServer
    /// The server or the other device cannot be reached, or the connection broke. Trying again later may help.
    case network
    /// The server was reached, but failed or gave an answer that was not expected.
    case server
    /// The server wants to be left alone for a while, see `retryAfter`.
    case rateLimited
    /// The rules of the tenant do not allow it.
    case accessDenied
    /// The server does not let this device in: it does not know it, or not any more. Best treated like `revoked`.
    case notMember
    /// An administrator took the access away, and this device knows it from the directory.
    case revoked
    /// An administrator had the tenant deleted from this device, and that is done.
    case wiped
    /// Deleting would lose changes that are only on this device.
    case onlyHere
    /// There is no such document, or nothing in it counts.
    case notFound
    /// The document was deleted.
    case deleted
    /// Something it needs has not been synced to this device yet.
    case notHereYet
    /// Too large for this device or for the server.
    case tooLarge
    /// A newer version of the program wrote the data.
    case updateNeeded
    /// A file is damaged, or encrypted with another key.
    case damaged
    /// A file of this device cannot be read or written, for example because the disk is full.
    case storage
    /// An invitation or a guest's link is not good any more, or the PIN is wrong, see `attemptsLeft`.
    case linkRefused
    /// Coming back after the loss of all devices does not work like this.
    case recoveryRefused
    /// The call is wrong, for example a query or a formula. It is for whoever writes the program.
    case invalid
    /// A mistake in MindooDB.
    case bug
    /// Anything else.
    case other

    /// What kind of failure this is, whatever was thrown: `other` for what does not come from MindooDB.
    ///
    /// ```swift
    /// do { try await team.sync() } catch where ErrorKind(error) == .network { /* later */ }
    /// ```
    public init(_ error: any Error) {
        self = switch error {
        case let e as MindooError: e.kind
        case let e as GuestRefused: e.kind
        case UniffiInternalError.rustPanic: .bug
        default: .other
        }
    }
}
extension MindooError {
    public var kind: ErrorKind {
        guard case .Failed(_, let name, _, _, _) = self else { return .other }
        return ErrorKind(rawValue: name) ?? .other
    }
    /// With `rateLimited`: how long the server wants to be left alone, if it said so.
    public var retryAfter: Duration? {
        guard case .Failed(_, _, let wait?, _, _) = self else { return nil }
        return .seconds(wait)
    }
    /// With `linkRefused` after a wrong PIN: how many more may be wrong, if the server said so.
    public var attemptsLeft: Int? {
        guard case .Failed(_, _, _, let left?, _) = self else { return nil }
        return Int(left)
    }
    /// With `linkRefused`: there were too many wrong PINs.
    public var isLocked: Bool {
        guard case .Failed(_, _, _, _, let isLocked) = self else { return false }
        return isLocked
    }
    static func own(_ kind: ErrorKind, _ reason: String) -> Self {
        .Failed(reason: reason, kindName: kind.rawValue, wait: nil, attemptsLeft: nil, isLocked: false)
    }
}
