import MindooDB
import SwiftUI

@main
struct NotesApp: App {
    @State private var store = NoteStore()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                switch store.state {
                case .loading: ProgressView()
                case .empty: SetupView()
                case .waiting(let code): WaitingView(code: code)
                case .ready: NotesView()
                }
            }
            .environment(store)
            .alert("That did not work", isPresented: $store.hasProblem) {} message: { Text(store.problem ?? "") }
        }
        .onChange(of: phase) { if phase == .background { store.pause() } }
    }
}

struct SetupView: View {
    @Environment(NoteStore.self) private var store
    @State private var name = UserDefaults.standard.string(forKey: "name") ?? ""
    @State private var link = UserDefaults.standard.string(forKey: "link") ?? ""

    var body: some View {
        NavigationStack {
            Form {
                Section("You") {
                    TextField("Name/Organization, such as Anna Smith/Acme", text: $name).textContentType(.name).accessibilityIdentifier("name")
                }
                Section {
                    Button("Start on this device") { store.create(name: name) }.disabled(name.isEmpty)
                } footer: { Text("Your notes stay on this iPhone, encrypted. No account, no server.") }
                Section {
                    TextField("Invitation link", text: $link, axis: .vertical)
                        .lineLimit(3).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Ask to join") { store.join(link: link, name: name) }.disabled(name.isEmpty || link.isEmpty)
                } header: { Text("Work with others") }
            }
            .navigationTitle("MindooDB Notes")
        }
    }
}

struct WaitingView: View {
    @Environment(NoteStore.self) private var store
    let code: String

    var body: some View {
        ContentUnavailableView {
            Label("Waiting to be let in", systemImage: "person.badge.clock")
        } description: {
            Text("Compare this code with your administrator:\n\(code)").monospaced()
        } actions: { ProgressView() }
        .task {
            while !Task.isCancelled {
                store.enter()
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }
}

struct NotesView: View {
    @Environment(NoteStore.self) private var store
    @State private var new = ""

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
                if let code = store.unapproved {
                    Label("Approve this device on your other one to see the notes. Its code is \(code).", systemImage: "lock.iphone")
                }
                ForEach(store.devices, id: \.id) { device in
                    VStack(alignment: .leading) {
                        Text("Is \(device.label) your device?").bold()
                        Text("Code \(device.code)").font(.caption).monospaced().foregroundStyle(.secondary)
                        HStack {
                            Button("Approve") { store.decide(device, approve: true) }.buttonStyle(.borderedProminent)
                            Button("No", role: .destructive) { store.decide(device, approve: false) }.buttonStyle(.bordered)
                        }
                    }
                }
                HStack {
                    TextField("New note", text: $new).onSubmit(add).accessibilityIdentifier("new")
                    Button("Add", systemImage: "plus.circle.fill", action: add).labelStyle(.iconOnly).disabled(new.isEmpty)
                }
                .disabled(store.unapproved != nil)
                ForEach(store.notes) { note in
                    Button { store.toggle(note) } label: {
                        HStack {
                            Image(systemName: note.fields.done ? "checkmark.circle.fill" : "circle").foregroundStyle(.tint)
                            VStack(alignment: .leading) {
                                Text(note.fields.title).strikethrough(note.fields.done).foregroundStyle(note.fields.done ? .secondary : .primary)
                                Text(note.fields.author).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .onDelete { $0.map { store.notes[$0] }.forEach(store.delete) }
            }
            .overlay { if store.notes.isEmpty && !store.search.isEmpty { ContentUnavailableView.search(text: store.search) } }
            .searchable(text: $store.search)
            .refreshable { await store.sync() }
            .navigationTitle("Notes")
            .toolbar {
                if store.hasServer {
                    Button("Sync", systemImage: "arrow.triangle.2.circlepath") { Task { await store.sync() } }.disabled(store.isSyncing)
                }
            }
            .safeAreaInset(edge: .bottom) { Text(store.status).font(.caption).foregroundStyle(.secondary) }
        }
        .task {
            while !Task.isCancelled && store.hasServer {
                await store.sync()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
    private func add() {
        guard !new.isEmpty else { return }
        store.add(new)
        new = ""
    }
}
