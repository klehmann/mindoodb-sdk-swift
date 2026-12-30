import Foundation

/// Acts for the person at this device, see `Database.asAgent`. Short labels, never prompts or contents.
public struct Agent: Codable, Hashable, Sendable {
    /// Its way in, such as `mcp`, or the name of your program.
    public var via: String
    /// The app whose tool it used.
    public var app: String?
    public var tool: String?
    public var model: String?
    /// The same for all changes of one request, for `Database.agentRuns`.
    public var runId: String?
    /// The person agreed to this step before.
    public var confirmed: Bool
    public init(via: String, app: String? = nil, tool: String? = nil, model: String? = nil, runId: String? = nil, confirmed: Bool = false) {
        (self.via, self.app, self.tool, self.model, self.runId, self.confirmed) = (via, app, tool, model, runId, confirmed)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func label(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
        self.init(via: try c.decode(String.self, forKey: .via), app: try label(.app), tool: try label(.tool), model: try label(.model),
                  runId: try label(.runId), confirmed: try c.decodeIfPresent(Bool.self, forKey: .confirmed) ?? false)
    }
}

/// What the history index of a database knows, see `Database.setHistorySetup`.
public struct HistorySetup: Hashable, Sendable {
    /// At most 32, such as `state` or `address.city`.
    public var fields: [String]
    /// Only what a server has received counts, at the time when it did. Otherwise it is what the devices said when they wrote.
    public var confirmed: Bool
    /// Changes of one person that are not further apart are one.
    public var coalesceSeconds: Double
    /// The changes of one run of an agent are one.
    public var coalesceAgentRuns: Bool
    /// What ended before is left out.
    public var retentionDays: Double?
    /// Only documents whose ids start so, see `idPrefix` of `Database.create`. None means all.
    public var idPrefixes: [String]
    public init(fields: [String], confirmed: Bool = false, coalesceSeconds: Double = 0, coalesceAgentRuns: Bool = false,
                retentionDays: Double? = nil, idPrefixes: [String] = []) {
        (self.fields, self.confirmed, self.coalesceSeconds) = (fields, confirmed, coalesceSeconds)
        (self.coalesceAgentRuns, self.retentionDays, self.idPrefixes) = (coalesceAgentRuns, retentionDays, idPrefixes)
    }
}
extension HistorySetup: Codable {
    enum CodingKeys: CodingKey { case fields, timeBasis, coalesceSeconds, coalesceAgentRuns, retentionDays, idPrefixes }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(fields: try c.decodeIfPresent([String].self, forKey: .fields) ?? [],
                  confirmed: try c.decodeIfPresent(String.self, forKey: .timeBasis) == "trusted",
                  coalesceSeconds: try c.decodeIfPresent(Double.self, forKey: .coalesceSeconds) ?? 0,
                  coalesceAgentRuns: try c.decodeIfPresent(Bool.self, forKey: .coalesceAgentRuns) ?? false,
                  retentionDays: try c.decodeIfPresent(Double.self, forKey: .retentionDays),
                  idPrefixes: try c.decodeIfPresent([String].self, forKey: .idPrefixes) ?? [])
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fields, forKey: .fields)
        try c.encode(confirmed ? "trusted" : "author", forKey: .timeBasis)
        try c.encode(coalesceSeconds, forKey: .coalesceSeconds)
        try c.encode(coalesceAgentRuns, forKey: .coalesceAgentRuns)
        try c.encodeIfPresent(retentionDays, forKey: .retentionDays)
        try c.encode(idPrefixes, forKey: .idPrefixes)
    }
}
/// Whether the index knows the whole time that was asked for: not if it began later, see `HistorySetup.retentionDays`, or if
/// a server has not received all yet.
public enum HistoryCoverage: String, Decodable, Sendable { case full, partial, building }

/// When a value has to have been there.
public enum HistoryTime: Hashable, Sendable {
    case all
    /// Right before.
    case asOf(Date)
    /// At some time from the first on, before the second.
    case fromTo(Date, Date)
    /// The same with the second.
    case between(Date, Date)
    /// From beginning to end.
    case containedIn(Date, Date)
    var json: JSON {
        switch self {
        case .all: ["all": true]
        case .asOf(let t): ["asOf": ms(t)]
        case .fromTo(let a, let b): ["fromTo": [ms(a), ms(b)]]
        case .between(let a, let b): ["between": [ms(a), ms(b)]]
        case .containedIn(let a, let b): ["containedIn": [ms(a), ms(b)]]
        }
    }
}
private func ms(_ date: Date) -> JSON { .number((date.timeIntervalSince1970 * 1000).rounded(.down)) }
private func date(_ ms: Double) -> Date { Date(timeIntervalSince1970: ms / 1000) }

/// A value of a field, and how long it was there.
public struct HistoryRow: Decodable, Sendable {
    public let docId: String
    public let field: String
    public let value: JSON
    let from: Double, to: Double?
    /// Who set it. Empty if the device is not known here.
    public let by: String
    /// The key that the device signs with.
    public let author: String
    public let agent: Agent?
    public var validFrom: Date { date(from) }
    /// Nil: it is still there.
    public var validTo: Date? { to.map(date) }
    enum CodingKeys: String, CodingKey { case docId, field, value, from = "validFrom", to = "validTo", by, author, agent }
}
public struct HistoryRows: Decodable, Sendable {
    public let rows: [HistoryRow]
    /// On all pages.
    public let total: Int
    public let coverage: HistoryCoverage
}
/// For how long a field had a value, over all documents.
public struct ValueDuration: Decodable, Sendable {
    public let value: JSON
    /// How often.
    public let count: Int
    /// In how many documents.
    public let docs: Int
    public let totalMs: Double, avgMs: Double, minMs: Double, maxMs: Double, medianMs: Double
    /// Nine of ten were not longer.
    public let p90Ms: Double
}
public struct Durations: Decodable, Sendable {
    public let values: [ValueDuration]
    public let coverage: HistoryCoverage
}
/// How often a field went from one value to another.
public struct Transition: Decodable, Sendable {
    /// Nil: it had no value before.
    public let from: JSON?
    public let to: JSON
    public let count: Int
    /// How long the value before had been there.
    public let avgAfterMs: Double?
}
public struct Transitions: Decodable, Sendable {
    public let transitions: [Transition]
    public let coverage: HistoryCoverage
}
public enum Bucket: Hashable, Sendable {
    /// Weeks begin on Monday.
    case day, week, month, quarter, year
    case milliseconds(Int64)
    var json: JSON {
        switch self {
        case .milliseconds(let n): .number(Double(n))
        default: .string("\(self)")
        }
    }
}
public struct TrendPoint: Decodable, Sendable {
    let from: Double, to: Double
    public var start: Date { date(from) }
    public var end: Date { date(to) }
    /// Such as `2026-01`.
    public let label: String
    /// The value of `groupBy`.
    public let key: JSON
    /// How many documents there were at the end.
    public let count: Int
    public let totals: [String: JSON]
    enum CodingKeys: String, CodingKey { case from = "start", to = "end", label, key, count, totals }
}
public struct Trend: Decodable, Sendable {
    /// None for times and groups without documents.
    public let points: [TrendPoint]
    public let coverage: HistoryCoverage
}
/// What `Database.changeStats` counts by. `author` has the names of people, `agent` is `agent` or `user`.
public enum ChangesBy: String, Sendable {
    case author = "_author", document = "docId", field, agent = "_agent", app = "_app", tool = "_tool", run = "_runId"
}
public struct ChangeStat: Decodable, Sendable {
    public let key: String
    /// How often a field got another value.
    public let changes: Int
    /// The same with the first value of a field.
    public let sets: Int
}
public struct ChangeStats: Decodable, Sendable {
    /// The most changed first.
    public let stats: [ChangeStat]
    public let coverage: HistoryCoverage
}
/// What an agent did on one request.
public struct AgentRun: Decodable, Sendable {
    public struct Document: Decodable, Sendable {
        public let docId: String
        let first: Double, last: Double
        public var from: Date { date(first) }
        public var to: Date { date(last) }
        /// All that it changed, also those that are not in the setup.
        public let fields: [String]
        public let tools: [String]
        public let entries: Int
        enum CodingKeys: String, CodingKey { case docId, first = "from", last = "to", fields, tools, entries }
    }
    /// Nil for a change without one, which is a run of its own.
    public let runId: String?
    let first: Double, last: Double
    public var from: Date { date(first) }
    public var to: Date { date(last) }
    /// For whom it did it.
    public let by: String
    /// The key that the device signs with.
    public let author: String
    public let via: String
    public let app: String?
    public let model: String?
    public let tools: [String]
    /// How many changes.
    public let entries: Int
    /// The person agreed to each of them.
    public let confirmed: Bool
    public let docs: [Document]
    enum CodingKeys: String, CodingKey { case runId, first = "from", last = "to", by, author, via, app, model, tools, entries, confirmed, docs }
}
public struct AgentRuns: Decodable, Sendable {
    /// The last one first.
    public let runs: [AgentRun]
    /// For `after`, if there are more.
    public let next: String?
    public let coverage: HistoryCoverage
    enum CodingKeys: String, CodingKey { case runs, next = "nextCursor", coverage }
}
/// A signed change as it is kept, without its content.
public struct Entry: Decodable, Sendable, Identifiable {
    public let id: String
    public let docId: String
    /// Such as `doc_create`, `doc_change` or `doc_delete`.
    public let kind: String
    let at: Double, received: Double?
    /// What the device said when it wrote.
    public var date: Date { MindooDB.date(at) }
    /// When a server received it, with its signature. Nil: no server has it yet, as far as is known here.
    public var receivedAt: Date? { received.map(MindooDB.date) }
    /// Empty if the device is not known here.
    public let by: String
    /// The key that the device signed with.
    public let author: String
    /// The entries it builds on.
    public let dependsOn: [String]
    /// Bytes of the content.
    public let size: Int64
    enum CodingKeys: String, CodingKey { case id, docId, kind, at, received = "receivedAt", by, author, dependsOn, size }
}
public struct Entries: Decodable, Sendable {
    public let entries: [Entry]
    /// For `since` in the next call.
    public let next: String
    /// There are more right now.
    public let more: Bool
}

extension Database {
    /// The same database for an agent that acts for the person at this device: all that is written with it says so, also
    /// files and what is deleted. Others see it in the `history`. Works with a database of a draft, too. It says what your
    /// program claims; the signature is still that of this device.
    ///
    /// ```swift
    /// try await deals.asAgent(Agent(via: "mcp", model: "large-1", runId: run)).update(id, ["state": "won"])
    /// ```
    public func asAgent(_ agent: Agent) -> Database {
        var mark: [String: JSON] = ["kind": "agent", "via": .string(agent.via), "confirmed": .bool(agent.confirmed)]
        for (key, label) in [("app", agent.app), ("tool", agent.tool), ("model", agent.model), ("runId", agent.runId)] {
            mark[key] = label.map(JSON.string)
        }
        // Only texts and a bool, which always become JSON.
        return Database(core: core, name: "agent:\((try? write(JSON.object(mark))) ?? "")/\(name)")
    }

    // MARK: History of all documents

    /// Nil if there is no history index.
    public func historySetup() async throws -> HistorySetup? { try await ask(DocumentRequest(do: "historySetup")) }
    /// Says which fields have a history index, for everybody and also for what was written before: each device builds its
    /// own when somebody asks. What follows here needs it. Nil removes it.
    public func setHistorySetup(_ setup: HistorySetup?) async throws {
        try await order(DocumentRequest(do: "setHistorySetup", setup: setup))
    }
    private func ask<T: Decodable>(_ what: String, _ query: [String: JSON?]) async throws -> T {
        try await ask(DocumentRequest(do: what, query: .object(query.compactMapValues { $0 })))
    }
    /// From the first moment on, before the second.
    private func within(_ from: Date, _ to: Date, _ filter: Filter?, _ idPrefix: String?, _ more: [String: JSON?]) -> [String: JSON?] {
        ["range": [ms(from), ms(to)], "filter": filter?.json, "idPrefix": idPrefix.map(JSON.string)].merging(more) { $1 }
    }
    /// The values that fields had, with who set them and how long they were there. Without `fields` all of the setup.
    /// `filter` is about the document when the value was set, and knows only the fields of the setup. `byAgent`: only what
    /// an agent set, or only the rest.
    public func queryHistory(_ time: HistoryTime = .all, of docId: String? = nil, fields: [String]? = nil, where filter: Filter? = nil,
                             idPrefix: String? = nil, byAgent: Bool? = nil, newestFirst: Bool = false, limit: Int? = nil,
                             offset: Int = 0) async throws -> HistoryRows {
        try await ask("queryHistory", [
            "time": time.json, "docId": docId.map(JSON.string), "fields": fields.map { .array($0.map(JSON.string)) }, "filter": filter?.json,
            "idPrefix": idPrefix.map(JSON.string), "agent": byAgent.map(JSON.bool), "direction": newestFirst ? "descending" : "ascending",
            "limit": limit.map { .number(Double($0)) }, "offset": .number(Double(offset)),
        ])
    }
    /// What agents did, one entry for each request. Finds those that were marked with `asAgent`. `from` counts, `to` not any
    /// more. `limit` is at most 1000, and `after` the `next` of the page before.
    public func agentRuns(from: Date? = nil, to: Date? = nil, of docId: String? = nil, idPrefix: String? = nil, via: String? = nil,
                          app: String? = nil, limit: Int = 100, after: String? = nil) async throws -> AgentRuns {
        // The first and the last moment that dates have.
        let range: JSON = [from.map(ms) ?? -8.64e15, to.map(ms) ?? 8.64e15]
        return try await ask("agentRuns", [
            "range": from == nil && to == nil ? nil : range, "docId": docId.map(JSON.string), "idPrefix": idPrefix.map(JSON.string),
            "via": via.map(JSON.string), "app": app.map(JSON.string), "limit": .number(Double(limit)), "after": after.map(JSON.string),
        ])
    }
    /// For how long the field had each of its values.
    public func durations(of field: String, from: Date, to: Date, where filter: Filter? = nil, idPrefix: String? = nil) async throws -> Durations {
        try await ask("durations", within(from, to, filter, idPrefix, ["field": .string(field)]))
    }
    /// From which value to which others the field went.
    public func transitions(of field: String, from: Date, to: Date, where filter: Filter? = nil, idPrefix: String? = nil) async throws -> Transitions {
        try await ask("transitions", within(from, to, filter, idPrefix, ["field": .string(field)]))
    }
    /// How many documents there were at the end of each day, week or longer. `utcOffsetMinutes` says where days begin: 60 for
    /// one hour ahead of UTC. `totals` by name, as in `aggregate`: `["sum": ["op": "sum", "field": "amount"]]`.
    public func trend(_ bucket: Bucket, from: Date, to: Date, where filter: Filter? = nil, idPrefix: String? = nil, groupBy: String? = nil,
                      totals: [String: JSON] = [:], utcOffsetMinutes: Int = 0) async throws -> Trend {
        try await ask("trend", within(from, to, filter, idPrefix, [
            "bucket": bucket.json, "groupBy": groupBy.map(JSON.string), "totals": .object(totals),
            "utcOffsetMinutes": .number(Double(utcOffsetMinutes)),
        ]))
    }
    /// How often fields were changed. Without `fields` all of the setup.
    public func changeStats(by: ChangesBy, from: Date, to: Date, fields: [String]? = nil, where filter: Filter? = nil, idPrefix: String? = nil,
                            limit: Int? = nil) async throws -> ChangeStats {
        try await ask("changeStats", within(from, to, filter, idPrefix, [
            "groupBy": .string(by.rawValue), "fields": fields.map { .array($0.map(JSON.string)) }, "limit": limit.map { .number(Double($0)) },
        ]))
    }

    // MARK: Entries

    /// The signed changes that came to this device since the last time, in the order they came, for a log or a check of your
    /// own. Keep `next` for the next time; it is only good for the database on this device. One comes again when a server has
    /// confirmed it, now with `receivedAt`.
    public func scanEntries(since: String? = nil, limit: Int = 200) async throws -> Entries {
        try await ask(DocumentRequest(do: "scanEntries", limit: max(1, limit), since: since))
    }
}
