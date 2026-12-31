import Foundation

/// What `LiveChannel.messages` brings.
public struct LiveMessage: Decodable, Sendable {
    /// The name of the person, whose device signed it.
    public let from: String
    public let kind: String
    public let data: JSON
    private let at: Double
    /// By the clock of the sender.
    public var date: Date { Date(timeIntervalSince1970: at / 1000) }
    /// `data` as a type of yours.
    public func data<T: Decodable>(as type: T.Type) throws -> T { try read(write(data)) }
}

/// Messages to whoever uses a database right now, such as "is typing": see `Database.live`.
public struct LiveChannel: @unchecked Sendable {
    let database: Database
    let key: String?

    /// Sends it to everyone who listens right now, also on other devices of the same person, but not to this app. `data`
    /// can have about 8000 bytes as JSON, and a device can send 40 messages in ten seconds. Fails without a connection.
    public func send(_ kind: String, _ data: some Encodable & Sendable) async throws { try await send(kind, read(write(data)) as JSON) }
    public func send(_ kind: String, _ data: JSON = .null) async throws {
        try await database.order(DocumentRequest(do: "sendLive", key: key, kind: kind, data: data))
    }
    /// Every message, as long as somebody listens. It connects again by itself, but what was sent in between does not come any more.
    public var messages: AsyncThrowingStream<LiveMessage, Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingOldest(1000)) { stream in
            Task {
                do {
                    let listener = Listener { text in
                        if let message: LiveMessage = try? read(text) { stream.yield(message) }
                    }
                    let subscription = try await inBackground { try database.core.followLive(db: database.name, key: key, listener: listener) }
                    stream.onTermination = { _ in withExtendedLifetime(subscription) {} }
                } catch {
                    stream.finish(throwing: error)
                }
            }
        }
    }
}
/// `heard` comes on any thread and must not wait.
private final class Listener: LiveListener, @unchecked Sendable {
    let tell: @Sendable (String) -> Void
    init(_ tell: @escaping @Sendable (String) -> Void) { self.tell = tell }
    func heard(message: String) { tell(message) }
}

extension Database {
    /// Messages to whoever uses this database right now, such as "is typing" or who looks at what. The server passes them on
    /// encrypted, and nobody keeps them: what has to last belongs in a document. With `key`, one of `Tenant.keys`, only
    /// those get them who listen with the same one.
    ///
    /// ```swift
    /// let live = team["chat"].live()
    /// Task { for try await message in live.messages { print(message.from, message.kind, message.data) } }
    /// try await live.send("typing", ["room": "lobby"])
    /// ```
    public func live(key: String? = nil) -> LiveChannel { LiveChannel(database: self, key: key) }
}
