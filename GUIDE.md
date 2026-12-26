# Guide

## A shared list in five minutes

Add the package as the README says, create a tenant, show a query.

> **Five words you need**
>
> - A **tenant** is what a group of people shares: a family, a team, a company. It has its own keys, and nobody outside can read it.
> - A **database** is a part of a tenant, such as `team["shopping"]`. It is there as soon as you write to it.
> - A **document** is a JSON object with an id, a history and files. Fields that two people change at the same time are merged.
> - The **administrator** founded the tenant and lets others in. The app that calls `Tenant.create` is the first one.
> - A **sync** exchanges what is new with a server. Until then everything stays on the device, and nothing waits for it.

### SwiftUI

```swift
import MindooDB
import SwiftUI

struct Item: Codable, Sendable { var title: String; var done = false }

struct Shopping: View {
    let list: Database
    @State private var items: [Doc<Item>] = []
    @State private var new = ""

    var body: some View {
        List {
            ForEach(items) { item in
                Button(item.fields.title) { Task { try? await list.update(item.id, ["done": true]) } }
                    .strikethrough(item.fields.done)
            }
            TextField("New", text: $new).onSubmit {
                let item = Item(title: new); new = ""
                Task { try? await list.create(item) }
            }
        }
        .task {
            // The result now, and again after every change, by whomever.
            do {
                for try await rows in list.observe(sortBy: ["title"], as: Item.self) { items = rows }
            } catch { print(error) }
        }
    }
}
```

Open or found the tenant once at the start of the app:

```swift
let directory = URL.applicationSupportDirectory.appending(path: "team")
let team = Tenant.exists(at: directory)
    ? try await Tenant.open(at: directory, password: password)
    : try await Tenant.create(at: directory, label: "Our shopping", name: "Anna Smith/Acme", password: password)
Shopping(list: team["shopping"])
```

The *label* is what people read; only members can. The *id* of the tenant, `team.id`, is made by the SDK and is unique, so two teams may
have the same label. The *name* is the person with their organization, short as here or as `cn=Anna Smith/o=Acme`. It cannot be left out,
because rules can apply to a whole organization, `*/o=Acme`. An app for families can put its own word there.

> **Which password?** Make a random one at the first start and keep it in the keychain or keystore. Nobody has to type it. The example
> app does it this way.

## Now with a second person

You need a [MindooDB server](https://github.com/klehmann/MindooDB). It passes on encrypted entries and cannot read them. Setting one up
makes an identity file for its administrator, with a password.

**1. Anna, who founded the tenant, puts it on the server and makes a link.** She sends it as she likes, or shows it as a QR code.

```swift
try await team.publish(to: url, user: identityFile, password: identityPassword)
let link = try await team.invite()
```

**2. Ben asks to join.** His app makes his keys, which never leave his phone, and shows a short code.

```swift
let code = try await Tenant.askToJoin(at: directory, link: link, name: "Ben Miller/Acme", password: password, device: "Ben's iPhone")
```

**3. Anna compares the code with Ben, by phone or across the table, and lets him in.** Then she knows that it is really him, and not
somebody who found the link.

```swift
for request in try await team.joinRequests() {
    print(request.name, request.device, request.code)
    try await team.decide(request, accept: true)
}
```

**4. Ben gets in.** `enter` returns nothing until Anna has decided, so ask again every five seconds while he waits, and when he opens the app.

```swift
if let team = try await Tenant.enter(at: directory, password: password) { try await team.sync("shopping") }
```

### A second device of your own

Anna's tablet joins with a link as well, under **the same name**. The administrator's yes is not enough here: her phone, which has her
keys, must approve the tablet. So nobody else, not even an administrator, can add a device in her name.

```swift
// On the tablet, after `enter`: what was encrypted for Anna cannot be read yet.
if try await !tablet.isApproved() { show(tablet.deviceCode) }

// On the phone:
try await phone.sync()
for device in try await phone.waitingDevices() where userConfirmed(device.label, device.code) {
    try await phone.decide(device, approve: true)
}
try await phone.sync()   // and then on the tablet
```

### Sync, and how far it is

Call `sync` when the app starts, when it comes to the front, and when the server says that there is something new. The first sync of
a new device can take a while, so show it. Documents come before files, and what has arrived is on the screen at once, because `observe`
sees it.

```swift
let result = try await team.sync("shopping") { progress in          // on the main actor
    bar.progress = Float(progress.fraction)                          // of all databases, 0 to 1
    label.text = "\(progress.isFiles ? "Files" : "Documents"), \(progress.bytes / 1_000_000) MB"
}
print(result.received, result.sent)

for try await _ in team.serverChanges { try await team.sync() }
```

To stop it, cancel the task.
If the connection breaks or the app is closed, nothing is lost: the next sync goes on from there.

### Without a server, from device to device

Devices of a tenant can also sync with each other: in the same Wi-Fi without any internet, and over the internet by a direct
connection. Nobody has to type an address. The devices have to know each other from one earlier sync with the server; after that they
do not need it any more.

```swift
try await team.startDirect(label: "Anna's iPhone")     // .network: only in the same network
for device in try await team.devices() where device.isNearby {
    try await team.sync(with: device, "shopping")
}
```

The rules of the tenant hold here too: a device only hands out what the other person may read, and only takes what they may write.
By default, name servers and relays of n0 help devices to find each other over the internet; they see which ones, but no content.
With the reach `network` nothing leaves the network. The other device must have the app open: phones stop apps in the background.

- **iOS** asks the user for access to the local network. Put `_mindoodb._udp` below `NSBonjourServices` into the Info.plist, and the
  reason into `NSLocalNetworkUsageDescription`.

## What else is in it

|  |  |
| --- | --- |
| read one document | `document(id, as: Item.self)` |
| delete one, and get it back | `delete(id)`, `undelete(id)` |
| count, add up, find the smallest | `aggregate(query)` |

And in the sections below: [find words](#words), [find what means the same](#near-in-meaning), [find places](#near-on-the-map),
[categories with totals](#categories-and-totals), [join documents](#documents-that-belong-together),
[the history of a document](#history), [try out changes](#drafts), [attach files](#files-that-travel-with-your-documents).

### Which documents

```swift
let films = try await db.query(where: .field("likes") > 10 && .field("title").contains("sea"),
                               sortBy: [.descending("likes"), "title"], limit: 20, as: Film.self)
```

`observe` takes the same and goes on after every change.

Fields inside of others, such as `address.city`, are named once at each start, and so are indexes, which make queries fast in databases with
very many documents:

```swift
try await db.enableQueries(in: ["address.city"], indexes: [["state", "date"]])
```

Whatever else [the queries of MindooDB](https://github.com/klehmann/MindooDB/blob/main/docs/adhoc-queries.md) can do, `query` takes as JSON.

### Words

A search index stays on the device and follows every change. Name the fields at each start. Beginnings of words are found too.

```swift
try await db.enableSearch(in: ["title", "text"])
let hits = try await db.search("invoice")                                   // ids, the best first
let open = try await db.query(where: .field("open") == true, sortBy: [.relevance], text: "invoice")
```

### Categories and totals

A view sorts documents below categories and adds up. It shows a page at a time, also of a million documents. `toggled` has the categories
somebody opened.

```swift
let byCountry = ViewDesign(["columns": [
    ["name": "country", "isCategory": true, "sorting": "ascending"],
    ["name": "name", "sorting": "ascending"],
    ["name": "age", "totalMode": "sum"],
]])
let closed = try await people.view(byCountry)                               // France, Spain, with totals["age"]
let open = try await people.view(byCountry, page: ViewPage(toggled: [closed.rows[1].entry]))
```

### Lists that follow

`observe` tells about changes in every database that the query shows, also through `include` and `related`. `observeView` does the same
for a page of a view. The index of a view stays on the device, encrypted: MindooDB finds it by the design, only reads what changed
since, and removes those that no one uses any more. It does not matter whether the user, a sync or another device made the change.

```swift
for try await page in people.observeView(byCountry) { rows = page.rows }
```

### Near in meaning

A model turns a text or a picture into a list of numbers, and similar ones into similar lists. Your app brings the model; MindooDB keeps
the numbers as a field of the document, encrypted and synced like the others, and finds the nearest. Filters and words count at the same
time.

```swift
try await db.create(["title": "Sea", "year": 2024, "meaning": .vector(numbers)])
try await db.enableSearch(vectors: ["meaning"])      // at each start
let found = try await db.query(where: .field("year") > 2020, near: Near("meaning", to: question, limit: 10))
```

`nearness` of a result is 1 for the same direction and 0 for nothing in common. On a Mac, 60,000 sentences with 512 numbers each take
14 ms. All documents need vectors of the same model; after a change of the model, write them again.

### Near on the map

A place is two numbers in degrees, in the fields `lat` and `lng`. A query finds what is around a point or on a part of the map, tells the
`distance` in meters, and has the closest first. Filters, words and vectors count at the same time, and it works offline.

```swift
try await db.create(["title": "Tower", "lat": 52.5208, "lng": 13.4094])
let near = try await db.query(where: .field("open") == true, geo: .around(52.52, 13.405, radius: 5000), limit: 20)
let onMap = try await db.query(geo: .within(south: 52.4, west: 13.2, north: 52.6, east: 13.6))
```

For tens of thousands of places, name an index of `lat` and `lng` at each start, as [above](#which-documents). Then this stays fast.

### Documents that belong together

An invoice has the id of its customer, and its lines have the id of the invoice. One query brings all of it, also from other databases
of the tenant, and `observe` follows changes in all of them.

```swift
let found = try await team["invoices"].query(where: .field("type") == "invoice", more: ["include": [
    "customer": ["db": "customers", "cardinality": "one", "localKey": "customer"],
    "lines": ["cardinality": "many", "filter": "v.eq(v.field('invoice'), v.parentDocId())"],
]])
print(found[0].includes?["customer"]?["fields"]?["name"]?.string ?? "")
```

`related` counts and adds up such documents without bringing them, and can ask for those that have none; see
[the queries of MindooDB](https://github.com/klehmann/MindooDB/blob/main/docs/adhoc-queries.md#questions-about-relations-the-related-clause).

### History

Every change is kept, with who made it and when. Going back is a new change, so nothing is lost by it.

```swift
let changes = try await db.history(of: id).changes                          // the newest first
let before = try await db.document(id, after: changes[1], as: Item.self)
try await db.restore(id, to: changes[1])
```

### What changed since

For a search index of the system, statistics, or a program that is a member of the tenant and passes the data on to a server of yours.
Each changed document comes once and as it is now, also deleted ones.

```swift
var place = UserDefaults.standard.string(forKey: "place")       // nil the first time: all documents
while true {
    let changed = try await db.changedDocuments(since: place, as: Film.self)
    for film in changed.docs { film.deleted ? remove(film.id) : save(film.id, film.fields) }
    place = changed.next
    UserDefaults.standard.set(place, forKey: "place")
    if !changed.more { break }
}
```

A place is only good for the database on this device. And there is a call that tells when it is
time to look again: `changes`, in TypeScript `onChange`.

### Drafts

Changes that stay on this device until somebody has looked at them: a form with several steps, what an assistant suggests, a large
clean-up. The databases of a draft show the live documents with these changes, also what arrives meanwhile, and take the same calls.

```swift
let draft = try await team.createDraft(label: "New prices")
try await draft["products"].update(id, ["price": 12])
let difference = try await draft.difference(of: id, in: "products")   // price: 10, then 12
try await draft.commit()                                              // or discard()
```

`drafts()` has those that are still open, also after the app was closed.

## Values that merge

Anna and Ben change the same document without a connection. What happens afterwards depends on the kind of value.

| | What several people do to it | For |
|---|---|---|
| Text, which is every string | comes together, letter by letter | titles, notes |
| Formatted text | the same, with its formatting | articles, messages |
| Atomic string | one of them wins as a whole | a status, an id, a color |
| Counter | adds up | likes, stock |
| Date, bytes, number, yes/no | one of them wins | |
| List, object | each entry for itself | |

The type of the property says it:

```swift
struct Film: Codable, Sendable {
    enum State: String, Codable { case planned, seen }
    var title: String
    @Atomic var state = State.planned
    @Counter var likes = 0
    var released: Date
}
```

`edit` changes several things at once, also inside of lists and texts. Either all of it is saved or nothing:

```swift
try await films.edit(id) {
    $0.add(1, to: "likes")
    $0.append("blue", to: "tags")
    $0.set(["cast", "lead"], "Eva")
}
```

An editor reads a text, and gives back what it read along with the new text. So what others wrote in the meantime stays:

```swift
let seen = try await films.text("notes", of: id)!            // .string, or .spans with formatting
try await films.edit(id, since: seen) { $0.write(newText, to: "notes") }
```

## Files that travel with your documents

A photo, a recording or a PDF belongs to a document. It is encrypted like the document, works offline, and `sync()` brings it to the
other devices, too. There is no second storage to run, and no links that expire. A file can have any size: it is written and read in
pieces, and only a few MB of it are in memory.

|  |  |
| --- | --- |
| Add a file from disk | `addFile(to: doc, from: url, mimeType:)` |
| Add what comes piece by piece | `addFile(to: doc, from: pieces, …)` |
| Add more at the end | `append(to: id, of: doc, from:)` |
| Read all of it | `data(of: id, in: doc)` |
| Read here and there | `open(id, of: doc).read(at:count:)` |
| Read piece by piece | `open(id, of: doc).pieces()` |

Bytes in the middle of a file cannot be replaced. Add the new version and remove the old one; the history of the document still has both.

### A photo

```swift
let trips = team["trips"]
let trip = try await trips.create(["title": "Lisbon"])
let id = try await trips.addFile(to: trip, jpeg, name: "tram.jpg", mimeType: "image/jpeg")

// On every device after a sync:
for file in try await trips.files(of: trip) { print(file.fileName, file.size) }
let image = UIImage(data: try await trips.data(of: id, in: trip))
```

### A download, straight into the database

It never lies unencrypted on the disk. If the connection breaks, nothing of the file stays.

```swift
let (bytes, _) = try await URLSession.shared.bytes(from: url)
try await trips.addFile(to: trip, from: bytes.inPieces(), name: "map.pdf", mimeType: "application/pdf")
```

### A video that can be wound forward

The player asks for the bytes it needs, and only their pieces are decrypted. Nothing is unpacked to a temporary file.

```swift
import AVFoundation
import MindooDB
import UniformTypeIdentifiers

final class Film: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private let file: ReadableFile, type: UTType, queue = DispatchQueue(label: "film")
    private(set) lazy var asset: AVURLAsset = {
        // A scheme that the system does not know, so it asks here. Keep the `Film` as long as the player.
        let asset = AVURLAsset(url: URL(string: "mindoodb:///film")!)
        asset.resourceLoader.setDelegate(self, queue: queue)
        return asset
    }()
    init(_ file: ReadableFile, type: UTType) { (self.file, self.type) = (file, type) }

    func resourceLoader(_: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        if let info = request.contentInformationRequest {
            info.contentType = type.identifier
            info.contentLength = file.size
            info.isByteRangeAccessSupported = true
        }
        guard let wanted = request.dataRequest else { request.finishLoading(); return true }
        Task {
            do {
                var at = wanted.requestedOffset
                let end = wanted.requestsAllDataToEndOfResource ? file.size : at + Int64(wanted.requestedLength)
                while at < end, !request.isCancelled {
                    let piece = try await file.read(at: at, count: Int(min(end - at, 262_144)))
                    if piece.isEmpty { break }
                    wanted.respond(with: piece)
                    at += Int64(piece.count)
                }
                request.finishLoading()
            } catch { request.finishLoading(with: error) }
        }
        return true
    }
}

let film = Film(try await trips.open(id, of: trip), type: .mpeg4Movie)
let player = AVPlayer(playerItem: AVPlayerItem(asset: film.asset))
```

### A recording that grows

```swift
let id = try await trips.addFile(to: trip, Data(), name: "track.gpx", mimeType: "application/gpx+xml")
try await trips.append(to: id, of: trip, from: AsyncStream { $0.yield(points); $0.finish() })   // points is a Data
```

Each `append` is a change of the document, so collect a few seconds of it and not every line.
