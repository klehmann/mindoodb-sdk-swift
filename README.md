# MindooDB for Swift

MindooDB is a database that people share: documents and files that are on the device, work without a connection, and sync with others
through a server that cannot read them. This package has all of it for iOS and macOS, with its own small library inside. No other
program has to run on the device, and no account with anybody is needed.

> **Early version.** Version 0.0.9 is for trying it out. Names may still change.

MindooDB has the [Apache License 2.0](LICENSE): apps with it can be sold, and need not be open. `THIRD-PARTY.txt` has the licences of what is
built in, such as SQLCipher. Apps have to show these to people, usually on a page "Licences".

## Add it to an app

iOS 17 or macOS 14, Xcode 16 or later.

- **In Xcode:** File › Add Package Dependencies, `https://github.com/klehmann/mindoodb-sdk-swift`, exact version `0.0.9`.
- **In a `Package.swift`:**

```swift
.package(url: "https://github.com/klehmann/mindoodb-sdk-swift", exact: "0.0.9")     // and in the target: .product(name: "MindooDB", package: "mindoodb-sdk-swift")
```

## First steps

```swift
import MindooDB

let directory = URL.applicationSupportDirectory.appending(path: "team")
let team = Tenant.exists(at: directory)
    ? try await Tenant.open(at: directory, password: password)
    : try await Tenant.create(at: directory, label: "Our shopping", name: "Anna Smith/Acme", password: password)

let list = team["shopping"]
try await list.create(["title": "Milk", "done": false])
for try await items in list.observe(sortBy: ["title"]) { print(items.count) }   // now and after every change
```

**[The guide](GUIDE.md)** goes on from here: a list in SwiftUI, a second person, sync, search, views, files, drafts, history, agents.

## The example

`Example/Notes.xcodeproj` is a small notes app in SwiftUI: it makes a tenant, or joins one with an invitation, syncs, and approves other
devices of the same person. The password is in the keychain. Open the project and run it.

`swift test` runs the tests of this package on a Mac.

## When an app crashes

An error inside of the library names its place in the source and comes to the app as an error like any other. Something worse, such as too little memory, ends the
app, and the report of iOS or macOS has only addresses of this library. The files that turn them into functions and lines are
`mindoodb-swift-0.0.9-dSYMs.zip` at the [release](https://github.com/klehmann/mindoodb-sdk-swift/releases/tag/0.0.9): give them to Crashlytics, Sentry or whoever collects your
reports. For Xcode, put those of the platform into the folder `dSYMs` of the archive before you upload the app.

## Good to know

- The data is in the directory you name, as SQLite with SQLCipher. The password protects the private keys, from which the keys of
  the databases come. [Where it is, the format, another password, backups](GUIDE.md#your-data-on-the-device).
- The library adds about 22 MB to an app on the device, about 10 MB to its download.
- It is a dynamic framework, which Xcode puts into the app by itself. A project that was not made from a template of Xcode needs
  `@executable_path/Frameworks` in *Runpath Search Paths*.
- Everything is `async` and does its work on other threads.
- To find other devices without a server, an app needs two entries in its Info.plist, see
  [the guide](GUIDE.md#without-a-server-from-device-to-device).
