import Foundation

/// Which documents: `.field("likes") > 10 && .field("state") == "open"`.
public struct Filter: Sendable {
    let json: JSON
    private static func operation(_ op: String, _ args: Filter...) -> Filter {
        Filter(json: ["kind": "operation", "op": .string(op), "args": .array(args.map(\.json))])
    }
    /// Of the document, also inside of others: `address.city`; see `enableQueries`.
    public static func field(_ path: String) -> Filter { Filter(json: ["kind": "field", "path": .string(path)]) }
    public static func value(_ value: JSON) -> Filter { Filter(json: ["kind": "literal", "value": value]) }
    public static func date(_ d: Date) -> Filter {
        // As in the results. The formatter cuts off where storing rounds.
        let ms = Int64((d.timeIntervalSince1970 * 1000).rounded())
        let (seconds, rest) = ms.quotientAndRemainder(dividingBy: 1000)
        let (whole, part) = rest < 0 ? (seconds - 1, rest + 1000) : (seconds, rest)
        let text = Date(timeIntervalSince1970: Double(whole)).formatted(.iso8601).dropLast()
        return value(.string("\(text).\(String(format: "%03d", part))Z"))
    }

    public static func == (a: Filter, b: Filter) -> Filter { operation("eq", a, b) }
    public static func != (a: Filter, b: Filter) -> Filter { operation("neq", a, b) }
    public static func < (a: Filter, b: Filter) -> Filter { operation("lt", a, b) }
    public static func <= (a: Filter, b: Filter) -> Filter { operation("lte", a, b) }
    public static func > (a: Filter, b: Filter) -> Filter { operation("gt", a, b) }
    public static func >= (a: Filter, b: Filter) -> Filter { operation("gte", a, b) }
    public static func && (a: Filter, b: Filter) -> Filter { operation("and", a, b) }
    public static func || (a: Filter, b: Filter) -> Filter { operation("or", a, b) }
    public static prefix func ! (a: Filter) -> Filter { operation("not", a) }

    /// Upper and lower case are the same.
    public func contains(_ part: Filter) -> Filter { Self.operation("contains", self, part) }
    public func startsWith(_ start: Filter) -> Filter { Self.operation("startsWith", self, start) }
    public func endsWith(_ end: Filter) -> Filter { Self.operation("endsWith", self, end) }
    public func isOneOf(_ values: Filter...) -> Filter {
        values.map { self == $0 }.reduce(.value(false)) { $0 || $1 }
    }
    public var exists: Filter { Self.operation("exists", self) }
    public var lowercase: Filter { Self.operation("lower", self) }
}
extension Filter: ExpressibleByStringLiteral, ExpressibleByStringInterpolation, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    public init(stringLiteral s: String) { self = .value(.string(s)) }
    public init(integerLiteral n: Int) { self = .value(.number(Double(n))) }
    public init(floatLiteral n: Double) { self = .value(.number(n)) }
    public init(booleanLiteral b: Bool) { self = .value(.bool(b)) }
}

/// `"title"`, `.descending("likes")`
public struct Sort: Sendable, ExpressibleByStringLiteral {
    let json: JSON
    private init(json: JSON) { self.json = json }
    public init(stringLiteral field: String) { self = .ascending(field) }
    public static func ascending(_ field: String) -> Sort { Sort(json: ["field": .string(field)]) }
    public static func descending(_ field: String) -> Sort { Sort(json: ["field": .string(field), "direction": "descending"]) }
    /// The best first, for a query with `text`.
    public static let relevance = Sort(json: ["special": "textScore", "direction": "descending"])
    /// The nearest first, for a query with `near`. It has this order anyway if no other one is given.
    public static let nearness = Sort(json: ["special": "nearness", "direction": "descending"])
    /// The closest first, for a query with `Geo.around`. It has this order anyway if no other one is given.
    public static let distance = Sort(json: ["special": "distance"])
}

/// The documents with the most similar vectors, of those that everything else in a query allows. What
/// makes the vectors is up to the app, such as `NLContextualEmbedding` or a model on a server.
public struct Near: Sendable {
    let json: JSON
    /// `field` has a `JSON.vector` with as many numbers.
    public init(_ field: String, to vector: [Float], limit: Int = 100) {
        json = ["field": .string(field), "vector": .array(vector.map { .number(Double($0)) }), "limit": .number(Double(limit))]
    }
}

/// Documents by their place: `.around(52.52, 13.405, radius: 5000)`. They have it as two numbers in
/// degrees, in the fields `lat` and `lng` if no others are named.
public struct Geo: Sendable {
    private var parts: [String: JSON]
    var json: JSON { .object(parts) }
    /// `radius` in meters. Without one all documents with a place are found, the closest first.
    public static func around(_ lat: Double, _ lng: Double, radius: Double? = nil) -> Geo {
        var point: [String: JSON] = ["lat": .number(lat), "lng": .number(lng)]
        point["radius"] = radius.map { .number($0) }
        return Geo(parts: ["around": .object(point)])
    }
    /// A part of the map. It may go across the 180th meridian.
    public static func within(south: Double, west: Double, north: Double, east: Double) -> Geo {
        Geo(parts: ["within": ["south": .number(south), "west": .number(west), "north": .number(north), "east": .number(east)]])
    }
    /// For fields inside of others see `enableQueries`.
    public func fields(lat: String, lng: String) -> Geo {
        var geo = self
        geo.parts["fields"] = ["lat": .string(lat), "lng": .string(lng)]
        return geo
    }
}

extension Database {
    private func query(_ filter: Filter?, _ sort: [Sort], _ text: String?, _ near: Near?, _ geo: Geo?, _ limit: Int?, _ offset: Int, _ idPrefix: String?, _ more: [String: JSON]) -> JSON {
        var q: [String: JSON] = ["sortBy": .array(sort.map(\.json)), "offset": .number(Double(offset))]
        q["filter"] = filter?.json
        q["text"] = text.map { ["query": .string($0)] }
        q["near"] = near?.json
        q["geo"] = geo?.json
        q["idPrefix"] = idPrefix.map(JSON.string)
        q["limit"] = limit.map { .number(Double($0)) }
        return .object(q.merging(more) { $1 })
    }
    /// ```swift
    /// let films = try await db.query(where: .field("likes") > 10, sortBy: [.descending("likes")], limit: 20, as: Film.self)
    /// ```
    /// `text` searches for words, `near` for vectors; see `enableSearch`. `geo` finds places. `idPrefix`: only
    /// documents whose ids start so, see `create`. `more` is for the rest that queries of MindooDB can do, such as `include`
    /// and `related`.
    public func query<T: Decodable>(where filter: Filter? = nil, sortBy sort: [Sort] = [], text: String? = nil, near: Near? = nil, geo: Geo? = nil, limit: Int? = nil,
                                    offset: Int = 0, idPrefix: String? = nil, more: [String: JSON] = [:], as type: T.Type = JSON.self) async throws -> [Doc<T>] {
        try await query(query(filter, sort, text, near, geo, limit, offset, idPrefix, more), as: type)
    }
    /// The result now and after every change, for a list on the screen.
    public func observe<T: Decodable & Sendable>(where filter: Filter? = nil, sortBy sort: [Sort] = [], text: String? = nil, near: Near? = nil, geo: Geo? = nil, limit: Int? = nil,
                                                 offset: Int = 0, idPrefix: String? = nil, more: [String: JSON] = [:], as type: T.Type = JSON.self) -> AsyncThrowingStream<[Doc<T>], Error> {
        observe(query(filter, sort, text, near, geo, limit, offset, idPrefix, more), as: type)
    }
}
