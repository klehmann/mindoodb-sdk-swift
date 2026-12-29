import Foundation

// A field of a document knows more than JSON: numbers that add up what several people count, texts
// that merge, words that do not, dates and bytes. `Date` and `Data` go in and come out as they are.

extension JSON {
    private static func tagged(_ kind: String, _ value: JSON) -> JSON { ["$mindoo": .string(kind), "value": value] }
    /// A word that is replaced as a whole, such as a status or an id. Other strings are texts, in which
    /// the changes of several people come together letter by letter.
    public static func atomic(_ s: String) -> JSON { tagged("atomic", .string(s)) }
    /// A number that several people count up and down at the same time; see `Edits.add`.
    public static func counter(_ n: Int = 0) -> JSON { tagged("counter", .number(Double(n))) }
    public static func date(_ d: Date) -> JSON { tagged("timestamp", .number((d.timeIntervalSince1970 * 1000).rounded())) }
    /// For a few bytes. Larger ones are better off as a file of the document.
    public static func bytes(_ d: Data) -> JSON { tagged("bytes", .string(d.base64EncodedString())) }
    /// What a model made of a text or a picture, for `Near` in a query.
    public static func vector(_ v: [Float]) -> JSON {
        bytes(v.reduce(into: Data(capacity: v.count * 4)) { d, x in withUnsafeBytes(of: x.bitPattern.littleEndian) { d.append(contentsOf: $0) } })
    }

    public var date: Date? { string.flatMap(isoDate) }
    public var bytes: Data? { array.map { Data($0.compactMap { $0.number.map { UInt8(truncatingIfNeeded: Int($0)) } }) } }
}
private func isoDate(_ s: String) -> Date? {
    (try? Date(s, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(s, strategy: .iso8601))
}

/// `@Atomic var status = "open"`: replaced as a whole. Also for enums and optionals.
@propertyWrapper public struct Atomic<Value: Codable>: Codable {
    public var wrappedValue: Value
    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws { wrappedValue = try Value(from: decoder) }
    public func encode(to encoder: Encoder) throws {
        let json: JSON = try read(write(wrappedValue))
        try (json.string.map(JSON.atomic) ?? json).encode(to: encoder)
    }
}
/// `@Counter var likes = 0`: what several people count adds up. To count, use `Edits.add`.
@propertyWrapper public struct Counter: Codable, Hashable, Sendable {
    public var wrappedValue: Int
    public init(wrappedValue: Int) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws { wrappedValue = try Int(from: decoder) }
    public func encode(to encoder: Encoder) throws { try JSON.counter(wrappedValue).encode(to: encoder) }
}
extension Atomic: Sendable where Value: Sendable {}
extension Atomic: Equatable where Value: Equatable {}
extension Atomic: Hashable where Value: Hashable {}
extension KeyedDecodingContainer {
    public func decode(_: Counter.Type, forKey key: Key) throws -> Counter {
        try decodeIfPresent(Counter.self, forKey: key) ?? Counter(wrappedValue: 0)
    }
    public func decode<T: Codable & ExpressibleByNilLiteral>(_: Atomic<T>.Type, forKey key: Key) throws -> Atomic<T> {
        try decodeIfPresent(Atomic<T>.self, forKey: key) ?? Atomic(wrappedValue: nil)
    }
}

/// A text with its formatting, for an editor.
public struct EditableText: Decodable, Sendable, Equatable {
    /// Without formatting.
    public let string: String
    public let spans: [Span]
    let version: String
    private enum CodingKeys: String, CodingKey { case string = "text", spans, version }

    /// A run of text, or the beginning of a paragraph, heading, list item and so on, as Automerge has them.
    public enum Span: Codable, Sendable, Equatable {
        case text(String, marks: [String: JSON] = [:])
        case block(JSON)
        private enum CodingKeys: String, CodingKey { case type, value, marks }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            if try c.decode(String.self, forKey: .type) == "block" { self = .block(try c.decode(JSON.self, forKey: .value)) }
            else { self = .text(try c.decode(String.self, forKey: .value), marks: try c.decodeIfPresent([String: JSON].self, forKey: .marks) ?? [:]) }
        }
        public func encode(to encoder: Encoder) throws { try json.encode(to: encoder) }
        var json: JSON {
            switch self {
            case .text(let s, let marks): ["type": "text", "value": .string(s), "marks": .object(marks)]
            case .block(let value): ["type": "block", "value": value]
            }
        }
    }
}

private func json(of value: some Encodable) throws -> JSON { try read(write(value)) }

/// Where a value is: `"title"`, or `["rows", 0, "name"]` inside of others.
public struct Field: ExpressibleByStringLiteral, ExpressibleByArrayLiteral, Sendable {
    let json: JSON
    public init(_ name: String) { json = .string(name) }
    public init(stringLiteral s: String) { json = .string(s) }
    public init(arrayLiteral path: JSON...) { json = .array(path) }
}

/// What `Database.edit` does to a document, one step after the other. Places in texts count as in `NSString`.
public struct Edits {
    var steps: [JSON] = []
    /// Of a value that is no JSON. `edit` throws it.
    var failure: Error?
    private mutating func step(_ what: String, _ field: Field, _ more: [String: JSON] = [:]) {
        steps.append(.object(more.merging(["do": .string(what), "field": field.json]) { $1 }))
    }
    public mutating func set(_ field: Field, _ value: JSON) { step("set", field, ["value": value]) }
    public mutating func set(_ field: Field, _ value: some Encodable) {
        do { set(field, try json(of: value)) } catch { failure = failure ?? error }
    }
    public mutating func remove(_ field: Field) { step("remove", field) }

    /// Counts up, or down with a negative amount. Makes the counter if there is none.
    public mutating func add(_ amount: Int = 1, to field: Field) { step("add", field, ["amount": .number(Double(amount))]) }

    /// At the end of a list. Makes the list if there is none.
    public mutating func append(_ values: JSON..., to field: Field) { step("insert", field, ["values": .array(values)]) }
    public mutating func insert(_ values: JSON..., at index: Int, in field: Field) {
        step("insert", field, ["values": .array(values), "at": .number(Double(index))])
    }
    public mutating func removeItems(_ range: Range<Int>, from field: Field) {
        step("take", field, ["at": .number(Double(range.lowerBound)), "count": .number(Double(range.count))])
    }

    /// The text reads like this afterwards. Only what differs is stored, so it merges with what others write.
    public mutating func write(_ text: String, to field: Field) { step("write", field, ["text": .string(text)]) }
    public mutating func writeSpans(_ spans: [EditableText.Span], to field: Field) {
        step("writeSpans", field, ["spans": .array(spans.map(\.json))])
    }
    /// For an editor that knows what was typed where.
    public mutating func replaceText(_ range: NSRange, with text: String, in field: Field) {
        let (at, count) = (JSON.number(Double(range.location)), JSON.number(Double(range.length)))
        step("splice", field, ["at": at, "delete": count, "insert": .string(text)])
    }
    /// Such as `["bold": true]`. `nil` takes a mark away.
    public mutating func format(_ range: NSRange, as marks: [String: JSON], in field: Field) {
        step("format", field, ["at": .number(Double(range.location)), "length": .number(Double(range.length)), "marks": .object(marks)])
    }
}

extension Database {
    /// Several changes as one, all or nothing:
    ///
    /// ```swift
    /// try await films.edit(id) {
    ///     $0.set("title", "The Sea")
    ///     $0.add(1, to: "likes")
    ///     $0.append("blue", to: "tags")
    /// }
    /// ```
    /// `since` is the text that was on the screen: what others wrote in the meantime stays. `change` runs at
    /// once, where the call is, so on the main actor it may read what is on the screen.
    public func edit(_ id: String, since: EditableText? = nil, isolation: isolated (any Actor)? = #isolation,
                     _ change: (inout Edits) throws -> Void) async throws {
        var edits = Edits()
        try change(&edits)
        if let failure = edits.failure { throw failure }
        let steps = edits.steps
        try await inBackground { try core.editDoc(db: name, id: id, steps: write(steps), since: since?.version) }
    }
    /// A text to be edited. Nil if there is no such document.
    public func text(_ field: Field, of id: String) async throws -> EditableText? {
        try await inBackground { try core.text(db: name, id: id, field: write(field.json)).map { try read($0) } }
    }
}

extension JSONEncoder {
    static let mindoo: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .custom { try JSON.date($0).encode(to: $1) }
        e.dataEncodingStrategy = .custom { try JSON.bytes($0).encode(to: $1) }
        return e
    }()
}
extension JSONDecoder {
    static let mindoo: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom {
            let c = try $0.singleValueContainer()
            guard let date = isoDate(try c.decode(String.self)) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a date") }
            return date
        }
        d.dataDecodingStrategy = .custom { Data(try $0.singleValueContainer().decode([UInt8].self)) }
        return d
    }()
}
