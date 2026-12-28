import Foundation
import MindooDB
import Testing

private struct Person: Codable, Sendable, Equatable {
    var name: String
    var country: String
    var age: Int
}
private func directory() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "mindoodb-\(UUID().uuidString)")
}

@Test func everythingOnOneDevice() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    #expect(!Tenant.exists(at: dir))
    let team = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")
    #expect(Tenant.exists(at: dir) && team.id.count == 24 && team.isAdmin && team.server == nil)
    #expect(try await team.label() == "Our team")
    await #expect(throws: MindooError.self) { try await Tenant.create(at: directory(), label: "x", name: "cn=anna", password: "secret") }
    let people = team["people"]
    let ada = try await people.create(Person(name: "Ada", country: "Spain", age: 36))
    try await people.create(["name": "Ben", "country": "Spain", "age": 40])
    try await people.create(["name": "Cleo", "country": "France", "age": 39])
    #expect(try await people.document(ada, as: Person.self) == Person(name: "Ada", country: "Spain", age: 36))
    #expect(try await people.document("nobody") == nil)

    let byName: JSON = ["sortBy": [["field": "name"]], "fields": ["name", "country", "age"]]
    #expect(try await people.query(byName, as: Person.self).map(\.fields.name) == ["Ada", "Ben", "Cleo"])
    await #expect(throws: MindooError.self) { try await people.query(["filter": ["no": "expression"]]) }

    let grown: Filter = .field("age") > 36 && (.field("country") == "Spain" || .field("name").contains("cl"))
    #expect(try await people.query(where: grown, sortBy: [.descending("age")], limit: 5, as: Person.self).map(\.fields.name) == ["Ben", "Cleo"])
    #expect(try await people.query(where: !grown, sortBy: ["name"]).map(\.docId) == [ada])
    #expect(try await people.query(where: .field("name").isOne(of: "Ada", "Eve")).count == 1)
    #expect(try await people.query().count == 3)

    // A list on the screen.
    var seen = people.observe(byName, as: Person.self).makeAsyncIterator()
    #expect(try await seen.next()?.count == 3)
    try await people.update(ada, ["name": "Zoe"])
    var names = try await seen.next()?.map(\.fields.name)
    // The first change may be one that the first result had already.
    if names?.last != "Zoe" { names = try await seen.next()?.map(\.fields.name) }
    #expect(names == ["Ben", "Cleo", "Zoe"])

    let design = ViewDesign(["columns": [["name": "country", "isCategory": true, "sorting": "ascending"], ["name": "name", "sorting": "ascending"],
                                         ["name": "age", "totalMode": "sum"]]])
    let closed = try await people.view(design)
    #expect(closed.rows.map { $0.value?.string } == ["France", "Spain"] && closed.next == nil)
    #expect(closed.rows[1].totals?["age"] == 76)
    let open = try await people.view(design, page: ViewPage(toggled: [closed.rows[1].entry]))
    #expect(open.rows.map(\.place) == ["1", "2", "2.1", "2.2"] && open.rows[1].isOpen)

    func rows(_ page: ViewPage) async throws -> [String?] {
        try await people.view(design, page: page).rows.map { $0.value?.string ?? $0.values["name"]?.string }
    }
    #expect(try await rows(ViewPage(openLevels: 1, count: 2)) == ["France", "Cleo"])
    #expect(try await rows(ViewPage(keys: .exactly("spain"))) == ["Spain"])
    #expect(try await rows(ViewPage(category: "Spain", keys: .startingWith("b"))) == ["Ben"])
    #expect(try await rows(ViewPage(keys: .between("G", nil))) == ["Spain"])
    #expect(try await rows(ViewPage(allOpen: true, ids: [ada])) == ["Spain", "Zoe"])

    // Step by step.
    func label(_ r: ViewRow?) -> String? { r.map { $0.value?.string ?? $0.values["name"]?.string ?? "" } }
    let nav = try await people.navigate(design)
    #expect(try await [label(nav.next()), label(nav.next()), label(nav.next()), label(nav.current())] == ["France", "Spain", nil, "Spain"])
    #expect(try await [label(nav.lastChild()), label(nav.previousSibling()), label(nav.parent()), label(nav.previousSibling())]
        == ["Zoe", "Ben", "Spain", "France"])
    try await nav.expandAll()
    var all: [String?] = []
    for try await row in nav.rows(backwards: true) { all.append(label(row)) }
    #expect(all == ["Zoe", "Ben", "Spain", "Cleo", "France"])
    let spain = try #require(try await nav.category(["Spain"]))
    #expect(try await nav.children(of: spain).map(label) == ["Ben", "Zoe"])
    #expect(try await nav.categories(.between("G", nil)).map(label) == ["Spain"])
    let ben = try #require(try await nav.documents(of: spain, .startingWith("b")).first)
    #expect(ben.path == ["Spain"] && ben.siblings == 2 && ben.isSelected == false)
    try await nav.select(ben.entry, withCategories: true)
    #expect(try await nav.selection().others == [ben.entry, spain.entry])
    all = []
    for try await row in nav.rows(selectedOnly: true) { all.append(label(row)) }
    #expect(all == ["Spain", "Ben"])
    #expect(try await label(nav.go(to: ben.place)) == "Ben")
    let abe = try await people.create(["name": "Abe", "country": "Spain", "age": 5])
    #expect(try await nav.update().added == 1)
    #expect(try await nav.current()?.place == "2.2")
    #expect(try await nav.documentIds(origin: "people").count == 4)
    #expect(try await nav.sorted([ben.entry, .init(origin: "people", id: abe)]).map(\.id) == [abe, ben.id])
    #expect(try await nav.rows(of: ben.entry).map(\.place) == ["2.2"])
    #expect(try await nav.root().totals?["age"] == 120)
    let list = try await people.merge(design, categories: [["Spain"], ["France"]])
    let top = try await list.page(count: 3)
    #expect(top.rows.map(label) == ["Abe", "Ben", "Cleo"])
    #expect(try await list.page(after: top.next).rows.map(label) == ["Zoe"])
    #expect(try await list.count() == 4)
    #expect(try await label(list.go(toCursor: #require(top.rows[1].cursor))) == "Ben")
    try await people.delete(abe)

    _ = try await team["guests"].create(["name": "Gil", "country": "Spain", "age": 1])
    var both = design
    both.definition = ["columns": design.definition["columns"] ?? [], "sources": [["db": "people"], ["db": "guests"]]]
    #expect(try await people.view(both, page: ViewPage(category: "Spain")).rows.map(\.origin) == ["people", "guests", "people"])

    // Also from another tenant.
    let south = try await Tenant.create(at: directory(), label: "South", name: "anna/south", password: "secret")
    _ = try await south["people"].create(["name": "Sam", "country": "Spain", "age": 4])
    both.definition = ["columns": design.definition["columns"] ?? [], "sources": [["db": "people"], ["db": "people", "tenant": .string(south.id), "origin": "south"]]]
    let across = try await people.view(both, page: ViewPage(keys: .exactly("Spain"))).rows
    #expect(across.first?.totals?["age"] == 80)
    #expect(try await people.view(both, page: ViewPage(category: "Spain")).rows.map(\.origin) == ["people", "south", "people"])

    // The same for a view.
    var page = people.observeView(design).makeAsyncIterator()
    #expect(try await page.next()?.rows.count == 2)
    let dora = try await people.create(["name": "Dora", "country": "Peru", "age": 1])
    var shown = try await page.next()?.rows
    if shown?.count != 3 { shown = try await page.next()?.rows }
    #expect(shown?.count == 3)
    try await people.delete(dora)

    try await people.enableSearch(in: ["name"])
    #expect(try await people.search("zo").map(\.docId) == [ada])
    let history = try await people.history(of: ada)
    let first = try #require(history.changes.dropLast().last)
    #expect(first.by == "cn=anna/o=team" && abs(first.date.timeIntervalSinceNow) < 60)
    try await people.restore(ada, to: first)
    #expect(try await people.document(ada, as: Person.self)?.name == "Ada")

    let file = try await people.addFile(to: ada, Data("hello".utf8), name: "a.txt", mimeType: "text/plain")
    #expect(try await people.files(of: ada).map(\.fileName) == ["a.txt"])
    #expect(try await people.data(of: file, in: ada, range: 1..<3) == Data("el".utf8))
    let copy = dir.appending(path: "copy.txt")
    try await people.save(file, of: ada, to: copy)
    #expect(try String(contentsOf: copy, encoding: .utf8) == "hello")
    try await team.pause()
}

@Test func wrongPassword() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret", storage: .files)
    await #expect(throws: MindooError.self) { try await Tenant.open(at: dir, password: "wrong") }
    _ = try await Tenant.open(at: dir, password: "secret")
    await #expect(throws: MindooError.self) { try await Tenant.askToJoin(at: directory(), link: "nonsense", name: "x", password: "y", device: "z") }
}

@Test func anotherPassword() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let team = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "old")
    let id = try await team["notes"].create(["title": "Milk"])
    await #expect(throws: MindooError.self) { try await team.changePassword(from: "wrong", to: "new") }
    try await team.changePassword(from: "old", to: "new")
    #expect(try await team["notes"].document(id)?["title"]?.string == "Milk")
    await #expect(throws: MindooError.self) { try await Tenant.open(at: dir, password: "old") }
    #expect(try await Tenant.open(at: dir, password: "new")["notes"].document(id)?["title"]?.string == "Milk")
}

@Test func filesInPieces() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let films = try await Tenant.create(at: dir, label: "Films", name: "Anna Smith/Acme", password: "secret")["films"]
    let film = try await films.create(["title": "Sea"])
    let all = Data((0..<900_000).map { UInt8(truncatingIfNeeded: $0 * 7 / 5) })
    func camera(_ part: Range<Int>, breaks: Bool = false) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { stream in
            for at in stride(from: part.lowerBound, to: part.upperBound, by: 50_000) { stream.yield(all[at..<min(at + 50_000, part.upperBound)]) }
            stream.finish(throwing: breaks ? CancellationError() : nil)
        }
    }
    let id = try await films.addFile(to: film, from: camera(0..<700_000), name: "sea.mov", mimeType: "video/quicktime")
    try await films.append(to: id, of: film, from: camera(700_000..<900_000))
    await #expect(throws: CancellationError.self) {
        try await films.addFile(to: film, from: camera(0..<700_000, breaks: true), name: "half.mov", mimeType: "video/quicktime")
    }
    #expect(try await films.files(of: film).map(\.fileName) == ["sea.mov"])

    let disk = dir.appending(path: "one")
    try all.write(to: disk)
    let same = try await films.addFile(to: film, from: disk.resourceBytes.inPieces(), name: "same.mov", mimeType: "video/quicktime")
    #expect(try await films.data(of: same, in: film) == all)

    let file = try await films.open(id, of: film)
    #expect(file.size == 900_000)
    #expect(try await file.read(at: 262_100, count: 100) == all[262_100..<262_200])
    #expect(try await file.read(at: 899_990, count: 100).count == 10)
    #expect(try await file.read(at: 900_000, count: 1).isEmpty)
    var rest = Data()
    for try await piece in file.pieces(from: 100_000) { rest += piece }
    #expect(rest == all[100_000...])
}

private struct Film: Codable, Sendable {
    enum State: String, Codable { case planned, seen }
    var title: String
    @Atomic var state = State.planned
    @Atomic var code: String?
    @Counter var likes = 0
    var released: Date
    var cover: Data?
}
@Test func kindsOfValues() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let films = try await Tenant.create(at: dir, label: "Films", name: "Anna Smith/Acme", password: "secret")["films"]
    let day = Date(timeIntervalSince1970: 1_800_000_000.123)
    let id = try await films.create(Film(title: "Sea", likes: 2, released: day, cover: Data([1, 255])))
    let film = try #require(await films.document(id, as: Film.self))
    #expect(film.state == .planned && film.code == nil && film.likes == 2 && film.cover == Data([1, 255]))
    #expect(abs(film.released.timeIntervalSince(day)) < 0.001)
    #expect(try await films.query(where: .field("released") == .date(day), as: Film.self).map(\.fields.likes) == [2])
    let bare = try await films.create(["title": "Sky", "released": .date(day)])
    #expect(try await films.document(bare, as: JSON.self)?["released"]?.date == film.released)
    try await films.update(bare, ["state": .atomic("seen")])
    let other = try #require(await films.document(bare, as: Film.self))
    #expect(other.state == .seen && other.likes == 0 && other.cover == nil)

    let seen = try #require(await films.text("title", of: id))
    try await films.edit(id) {
        $0.set(["cast", "lead"], "Eva")
        $0.set("released", Date(timeIntervalSince1970: 0))
        $0.add(3, to: "likes")
        $0.append("blue", "green", to: "tags")
        $0.insert("red", at: 0, in: "tags")
        $0.removeItems(1..<2, from: "tags")
        $0.write("The Sea", to: "title")
        $0.write([.text("A "), .text("great", marks: ["bold": true]), .text(" film")], to: "review")
        $0.remove("cover")
    }
    try await films.edit(id, since: seen) { $0.write("Sea and Sky", to: "title") }
    let json = try #require(await films.document(id))
    #expect(json["title"] == "The Sea and Sky" && json["likes"] == 5 && json["tags"] == ["red", "green"] && json["cover"] == nil)
    #expect(json["cast"]?["lead"] == "Eva" && json["released"]?.date == Date(timeIntervalSince1970: 0))
    try await films.edit(id) { $0.replaceText(NSRange(location: 0, length: 1), with: "One", in: "review"); $0.format(NSRange(location: 0, length: 3), as: ["em": true], in: "review") }
    let review = try #require(await films.text("review", of: id))
    #expect(review.string == "One great film")
    #expect(review.spans == [.text("One", marks: ["em": true]), .text(" "), .text("great", marks: ["bold": true]), .text(" film")])
    #expect(try await films.text("title", of: "nobody") == nil)
    await #expect(throws: EncodingError.self) { try await films.edit(id) { $0.set("likes", Double.nan) } }
}

private let invitation = ProcessInfo.processInfo.environment["MINDOODB_LINK"]

/// With a server: `cargo run --release -p mdb-server --example team -- DIR` prints a link and lets everyone in.
@MainActor private func join(_ name: String, at dir: URL) async throws -> Tenant {
    _ = try await Tenant.askToJoin(at: dir, link: invitation!, name: "\(name) \(UUID().uuidString)/Acme", password: "secret", device: "Mac")
    for _ in 0..<10 {
        if let team = try await Tenant.enter(at: dir, password: "secret") { return team }
        try await Task.sleep(for: .seconds(3))
    }
    throw CancellationError()
}
@Test(.enabled(if: invitation != nil)) @MainActor func joiningAndSyncing() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let eva = try await join("Eva", at: dir.appending(path: "eva"))
    var steps: [SyncProgress] = []
    let result = try await eva.sync("notes") { steps.append($0) }
    #expect(result.received > 0 && !result.cancelled && steps.last?.fraction == 1)
    #expect(steps.map(\.fraction) == steps.map(\.fraction).sorted())
    #expect(try await !eva["notes"].query([:]).isEmpty)
    let cancelled = Task { try await eva.sync() }
    cancelled.cancel()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    try await eva.sync()

    // Without the server.
    let ben = try await join("Ben", at: dir.appending(path: "ben"))
    try await eva.startDirect(.machine, label: "Eva's Mac")
    try await ben.startDirect(.machine, label: "Ben's Mac")
    #expect(eva.isDirect)
    for team in [eva, ben, eva] { try await team.sync("notes") }
    let id = try await eva["notes"].create(["title": "Directly"])
    var found: Device?
    for _ in 0..<100 where found == nil {
        found = try await ben.devices().first { $0.label == "Eva's Mac" && $0.isNearby }
        if found == nil { try await Task.sleep(for: .milliseconds(100)) }
    }
    let device = try #require(found)
    #expect(device.name.hasPrefix("cn=Eva") && !device.isMine)
    #expect(try await ben.sync(with: device, "notes").received == 1)
    #expect(try await ben["notes"].document(id)?["title"] == "Directly")
    try await eva.stopDirect()
    await #expect(throws: MindooError.self) { try await ben.sync(with: device) }
    try await ben.stopDirect()
}

@Test func drafts() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let team = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")
    let films = team["films"]
    let alien = try await films.create(["title": "Alien", "year": 1979])
    let cats = try await films.create(["title": "Cats"])
    let draft = try await team.createDraft(label: "Clean up")
    #expect(draft.label == "Clean up" && abs(draft.created.timeIntervalSinceNow) < 60)
    let new = draft["films"]
    try await new.update(alien, ["title": "Aliens"])
    try await new.delete(cats)
    try await new.create(["title": "Dune"])
    func titles(_ db: Database) async throws -> [String?] { try await db.query(sortBy: ["title"]).map { $0.fields["title"]?.string } }
    #expect(try await titles(new) == ["Aliens", "Dune"])
    #expect(try await titles(films) == ["Alien", "Cats"])
    let before = try await films.changedDocuments(limit: 1)
    #expect(before.docs.count == 1 && before.more)
    let rest = try await films.changedDocuments(since: before.next)
    #expect(rest.docs.map(\.id) == [cats] && rest.docs[0].fields?["title"] == "Cats" && !rest.more)
    let changes = try await draft.changes()
    #expect(changes.map(\.name) == ["films"] && changes[0].created == 1 && changes[0].changed == 1 && changes[0].deleted == 1)
    #expect(changes[0].docs.first?.id == alien && changes[0].docs.first?.kind == .changed)
    let difference = try await draft.difference(of: alien, in: "films")
    #expect(difference.fields.map(\.field) == ["title"] && difference.fields[0].before == "Alien" && difference.fields[0].after == "Aliens")
    #expect(try await draft.commit("films", documents: [alien]) == false)
    try await draft.discard("films", documents: [cats])
    #expect(try await team.drafts().map(\.id) == [draft.id])
    #expect(try await draft.commit())
    #expect(try await titles(films) == ["Aliens", "Cats", "Dune"])
    #expect(try await team.drafts().isEmpty)
    #expect(try await films.changedDocuments(since: rest.next).docs.count == 2)
    await #expect(throws: MindooError.self) { try await new.query() }
}

@Test func moreWithDocuments() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    var team: Tenant? = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")
    do {
        let notes = team!["notes"], others = team!["others"], again = team!["again"]
        let mine = try await notes.create(["title": "Mine"], readers: [])
        #expect(try await notes.readers(of: mine)?.map(\.isDevice) == [false])
        await #expect(throws: MindooError.self) { try await notes.addReaders(["nobody/team"], to: mine) }
        let id = try await notes.create(["title": "One", "state": .atomic("new")])
        #expect(try await notes.readers(of: id) == nil)

        try await Task.sleep(for: .milliseconds(5))
        let before = Date()
        try await Task.sleep(for: .milliseconds(5))
        let seen = try await notes.text("title", of: id)
        for state in ["done", "late"] { try await notes.edit(id, since: seen) { $0.set("state", .atomic(state)) } }
        let conflicts = try await notes.conflicts(in: id)
        #expect(conflicts.map(\.field) == ["state"] && Set(conflicts[0].values) == ["done", "late"])
        try await notes.update(id, ["state": .atomic("done")])
        #expect(try await notes.conflicts(in: id).isEmpty)
        #expect(try await notes.asOf(before).document(id)?["state"] == "new")
        #expect(try await notes.asOf(before, confirmed: true).document(id) == nil)
        await #expect(throws: MindooError.self) { try await notes.asOf(before).create([:] as JSON) }

        let copy = try await notes.copy(id, to: others)
        #expect(try await others.document(copy)?["title"] == "One" && copy != id)
        #expect(try await notes.copy(id, to: others, keepingId: true, history: true) == id)
        try await notes.addFile(to: id, Data([1, 2, 3]), name: "a.pdf", mimeType: "application/pdf")
        #expect(try await again.importDocuments(notes.exportDocuments([id])) == [id])
        #expect(try await again.files(of: id).map(\.size) == [3])

        try await notes.enableSearch(files: true)
        #expect(try await notes.readFiles { _ in throw CocoaError(.fileReadCorruptFile) } == 1)
        #expect(try await notes.readFiles { "cucumber \(try await notes.data(of: $0.id, in: $0.docId).count) \($0.fileName)" } == 0)
        #expect(try await notes.search("cucumber").map(\.id) == [id])
    }
    team = nil
    try await Tenant.delete(at: dir)
    #expect(!Tenant.exists(at: dir))
}

@Test func vectors() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let films = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")["films"]
    try await films.create(["title": "Cat", "year": 1990, "meaning": .vector([1, 0, 0.1])])
    try await films.create(["title": "Dog", "year": 2000, "meaning": .vector([1, 0.8, 0])])
    try await films.create(["title": "Car", "year": 2010, "meaning": .vector([0, 1, 0])])
    try await films.enableSearch(vectors: ["meaning"])
    let near = Near("meaning", to: [1, 0, 0], limit: 2)
    let found = try await films.query(near: near)
    #expect(found.map { $0.fields["title"]?.string } == ["Cat", "Dog"] && abs((found[0].nearness ?? 0) - 0.995) < 0.01)
    #expect(try await films.query(where: .field("year") > 1995, near: near).map { $0.fields["title"]?.string } == ["Dog", "Car"])
    #expect(try await films.query(sortBy: ["title"], near: near).map { $0.fields["title"]?.string } == ["Cat", "Dog"])
}

@Test func places() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let sites = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")["sites"]
    try await sites.create(["title": "Tower", "lat": 52.5208, "lng": 13.4094])
    try await sites.create(["title": "Gate", "lat": 52.5163, "lng": 13.3777, "year": 1791])
    try await sites.create(["title": "Lagoon", "at": ["y": -17.8, "x": 179.9]])
    func titles(_ docs: [Doc<JSON>]) -> [String?] { docs.map { $0.fields["title"]?.string } }
    let near = try await sites.query(geo: .around(52.52, 13.405, radius: 1000))
    #expect(titles(near) == ["Tower"] && abs((near[0].distance ?? 0) - 311) < 5)
    #expect(titles(try await sites.query(geo: .around(52.52, 13.405))) == ["Tower", "Gate"])
    #expect(titles(try await sites.query(where: .field("year").exists, sortBy: [.distance], geo: .around(52.52, 13.405))) == ["Gate"])
    try await sites.enableQueries(in: ["at.y", "at.x"], indexes: [["lat", "lng"]])
    #expect(titles(try await sites.query(where: .field("at.y").exists)) == ["Lagoon"])
    #expect(titles(try await sites.query(geo: .around(52.52, 13.405, radius: 1000))) == ["Tower"])
    let map = Geo.within(south: -20, west: 170, north: 0, east: -170).fields(lat: "at.y", lng: "at.x")
    #expect(titles(try await sites.query(geo: map)) == ["Lagoon"])
}

@Test func documentsThatBelongTogether() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let team = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")
    let invoices = team["invoices"]
    let acme = try await team["customers"].create(["name": "Acme"])
    let invoice = try await invoices.create(["total": 120, "customer": .string(acme)])
    try await invoices.create(["invoice": .string(invoice), "amount": 80])
    let related: [String: JSON] = [
        "include": ["customer": ["db": "customers", "cardinality": "one", "localKey": "customer"],
                    "lines": ["cardinality": "many", "filter": "v.eq(v.field('invoice'), v.parentDocId())"]],
        "related": ["sum": ["filter": "v.eq(v.field('invoice'), v.parentDocId())", "totals": ["open": ["op": "sum", "field": "amount"]]]],
    ]
    let found = try await invoices.query(where: .field("total") > 100, more: related)
    #expect(found.first?.includes?["customer"]?["fields"]?["name"]?.string == "Acme")
    #expect(found.first?.includes?["lines"]?[0]?["fields"]?["amount"]?.number == 80)
    #expect(found.first?.related?["sum"]?["totals"]?["open"]?.number == 80)
}

@Test func databasesOnThisDevice() async throws {
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    let team = try await Tenant.create(at: dir, label: "Our team", name: "anna/team", password: "secret")
    func here() async throws -> [String] { try await team.databases().map { "\($0.name) \($0.unsent)" } }
    _ = try await team["notes"].create(["title": "Milk"])
    _ = try await team["films"].create(["title": "Sea"])
    #expect(try await here() == ["films 1", "notes 1"])
    await #expect(throws: (any Error).self) { try await team.deleteDatabase("notes") }
    try await team.deleteDatabase("notes", unsentToo: true)
    #expect(try await here() == ["films 1"])
    await #expect(throws: (any Error).self) { try await team.deleteFromDevice() }
    try await team.deleteFromDevice(anyway: true)
    #expect(!Tenant.exists(at: dir))
}

private let serverForAll = ProcessInfo.processInfo.environment["MINDOODB_SERVER_URL"]

/// At a server that runs already: see interop/joining.sh.
@Test(.enabled(if: serverForAll != nil)) func allWaysIntoATenant() async throws {
    let environment = ProcessInfo.processInfo.environment, url = serverForAll!
    let user = try String(contentsOfFile: environment["MINDOODB_SERVER_USER"]!, encoding: .utf8)
    let dir = directory()
    defer { try? FileManager.default.removeItem(at: dir) }
    func at(_ name: String) -> URL { dir.appending(path: name) }
    func enter(_ name: String, server: String? = nil) async throws -> Tenant {
        for _ in 0..<30 {
            if let team = try await Tenant.enter(at: at(name), password: "secret", server: server) { return team }
            try await Task.sleep(for: .seconds(3))
        }
        throw CancellationError()
    }
    func ask(_ place: String, _ name: String, _ device: String) async throws -> String {
        try await Tenant.requestToJoin(at: at(place), name: name, password: "secret", device: device)
    }
    func titles(_ team: Tenant) async throws -> [String?] {
        #expect(try await team.sync("notes").refused == 0)
        return try await team["notes"].query(sortBy: ["title"]).map { $0.fields["title"]?.string }
    }
    func add(_ team: Tenant, _ title: String) async throws {
        try await team["notes"].create(["title": .string(title)])
        #expect(try await team.sync("notes").refused == 0)
    }
    let anna = try await Tenant.create(at: at("anna"), label: "Our team", name: "Anna Smith/Acme", password: "secret")
    try await anna.publish(to: URL(string: url)!, user: user, password: environment["MINDOODB_SERVER_PASSWORD"]!)
    try await add(anna, "A")

    // A device of her own, without an administrator.
    let request = try await ask("tablet", "Anna Smith/Acme", "Tablet")
    #expect(try Tenant.waitingRequest(at: at("tablet")) == request)
    let seen = try await anna.readRequest(request)
    #expect(try seen.device == "Tablet" && seen.isOwnName && seen.code == Tenant.waitingCode(at: at("tablet")))
    #expect(try await anna.canAddDevices())
    try await anna.addOwnDevice(request)
    let tablet = try await enter("tablet", server: url)
    #expect(try await tablet.isApproved() && !tablet.isAdmin)
    #expect(try await titles(tablet) == ["A"])
    try await add(tablet, "B")
    #expect(try await anna.ownDevices().map { [$0.label, $0.code] } == [["Tablet", tablet.deviceCode]])

    // Somebody else: the administrator lets them in, and they add a device themselves.
    let from = try await ask("ben", "Ben Miller/Acme", "Phone")
    await #expect(throws: MindooError.self) { try await anna.addOwnDevice(from) }
    try await anna.decide(anna.readRequest(from), accept: true)
    let ben = try await enter("ben", server: url)
    #expect(try await titles(ben) == ["A", "B"])
    try await ben.addOwnDevice(ask("ben-2", "Ben Miller/Acme", "Tablet"))
    let second = try await enter("ben-2", server: url)
    #expect(try await titles(second) == ["A", "B"])
    try await add(second, "C")

    // With a link for one person.
    let link = try await anna.invite(person: "Cleo Jones/Acme")
    _ = try await Tenant.askToJoin(at: at("cleo"), link: link, name: "Cleo Jones/Acme", password: "secret", device: "Phone")
    let waiting = try await anna.joinRequests()
    #expect(waiting.map(\.name) == ["cn=Cleo Jones/o=Acme"] && waiting[0].isProven && waiting[0].problems.isEmpty)
    try await anna.decide(waiting[0], accept: true)
    let cleo = try await enter("cleo")
    try await add(cleo, "D")
    for team in [cleo, ben, anna, tablet] { #expect(try await titles(team) == ["A", "B", "C", "D"]) }

    // The administrator's key in parts.
    #expect(try await anna.adminKey.state().access == .whole)
    let sheet = try await anna.adminKey.share()
    #expect(sheet.devices.count == 2 && sheet.devices.contains("Tablet"))
    try await anna.adminKey.lock()
    #expect(try await anna.adminKey.state().access == .locked && anna.isAdmin)
    try await tablet.sync()
    try await tablet.adminKey.ask("Let Dora in")
    try await anna.sync()
    let asked = try await anna.adminKey.requests()
    #expect(asked.map { [$0.device, $0.reason] } == [["Tablet", "Let Dora in"]])
    try await anna.adminKey.answer(asked[0], allow: true)
    try await tablet.sync()
    let open = try await tablet.adminKey.state()
    #expect(open.access == .open && open.openUntil! > Date() && open.devices == sheet.devices)
    try await anna.adminKey.open(sheet.code)
    #expect(try await anna.adminKey.state().access == .open)
    // All devices are lost, and two people help.
    #expect(try await anna.recovery.contacts() == nil)
    try await anna.recovery.setContacts(["Ben Miller/Acme", "Cleo Jones/Acme"])
    let protection = try await anna.recovery.protection()
    #expect(protection.hasContacts && !protection.hasSheet && protection.isProtected)
    for team in [ben, cleo] { try await team.sync() }
    #expect(try await ben.recovery.peopleToHelp() == ["cn=Anna Smith/o=Acme"])
    let help = [try await ben.recovery.help("Anna Smith/Acme"), try await cleo.recovery.help("Anna Smith/Acme")]
    var back = try await Tenant.recover(at: at("back"), password: "secret", device: "New phone", help: help)
    if back == nil { back = try await enter("back") }
    #expect(try await titles(back!) == ["A", "B", "C", "D"])
    let contacts = try await back!.recovery.contacts()!
    #expect(contacts.names.count == 2 && contacts.isActive && contacts.date.timeIntervalSinceNow > -600)
    try await back!.recovery.removeContacts()
    #expect(try await !back!.recovery.createSheet(password: "my first school").isEmpty)
    #expect(try await back!.recovery.protection().hasSheet)
    try await back!.recovery.removeSheets()

    // Groups and rights.
    let administration = anna.administration
    try await administration.addToGroup("Editors", ["Ben Miller/Acme"])
    #expect(try await administration.groups().map { [$0.name] + $0.members } == [["editors", "cn=Ben Miller/o=Acme"]])
    #expect(try await administration.access() == nil)
    try await administration.setAccess(Access(change: false, delete: false, undelete: false))
    #expect(try await administration.access(for: "notes") == Access(change: false, delete: false, undelete: false))
    let conditions: [JSON] = [["key": "title", "op": "equals", "value": "A"]]
    let rule = try await administration.setRule(AccessRule(.change, in: "notes", groups: ["Editors"], conditions: conditions))
    let stored = try await administration.rules()
    #expect(stored.map(\.id) == [rule] && stored[0].groups == ["Editors"] && stored[0].conditions == conditions)
    #expect(try await administration.setRule(stored[0]) == rule)
    #expect(try await administration.rules() == stored)
    await #expect(throws: MindooError.self) { try await cleo.administration.deleteRule(rule) }
    for team in [anna, ben, cleo] { try await team.sync("notes") }
    let first = try await anna["notes"].query(sortBy: ["title"])[0].id
    #expect(try await ben["notes"].can(.change, first, fields: ["title": "A"]))
    #expect(try await !cleo["notes"].can(.change, first, fields: ["title": "A"]))
    #expect(try await cleo["notes"].can(.create))
    await #expect(throws: MindooError.self) { try await cleo["notes"].update(first, ["title": "Z"]) }
    try await administration.clearAccess()
    // Somebody leaves.
    try await administration.removeMember("Cleo Jones/Acme", wipe: true)
    let left = try await administration.members().first { $0.name == "cn=Cleo Jones/o=Acme" }!
    #expect(!left.isMe && left.devices.map(\.isRemoved) == [true] && left.devices.map(\.shallWipe) == [true])
    try await anna.sync()
    await #expect(throws: MindooError.self) { try await cleo.sync() }

    // A device is taken back.
    try await ben.remove(ben.ownDevices()[0])
    try await ben.sync()
    #expect(try await ben.ownDevices().isEmpty)
    await #expect(throws: MindooError.self) { try await second.sync("notes") }
}
