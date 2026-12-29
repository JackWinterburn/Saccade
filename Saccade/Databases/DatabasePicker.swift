import SwiftUI

/// Chooses a database to put in a document, or makes one with the name typed.
struct DatabasePicker: View {
    let library: Library
    let onPick: (UUID) -> Void
    let onCreate: (String) -> Void
    @State private var query = ""
    @FocusState private var isSearching: Bool
    @Environment(\.dismiss) private var dismiss

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var found: [Database] { library.databases.active.filter { typed.isEmpty || $0.title.localizedCaseInsensitiveContains(typed) } }

    var body: some View {
        NavigationStack {
            List {
                TextField("Search, or name a new database", text: $query)
                    .autocorrectionDisabled()
                    .focused($isSearching)
                    .submitLabel(.done)
                    .onSubmit { if let first = found.first, !typed.isEmpty { pick(first.id) } else { create() } }
                Section {
                    Button(action: create) { Label(typed.isEmpty ? "New database" : "New database “\(typed)”", systemImage: "plus") }
                    ForEach(found) { database in
                        Button { pick(database.id) } label: {
                            HStack {
                                Label { Text(database.title).foregroundStyle(Theme.ink) } icon: { Image(systemName: Place.database(database.id).symbol) }
                                Spacer()
                                Text("\(library.databases.items(in: database.id).values.count { !$0.isDeleted })").monospacedDigit().foregroundStyle(Theme.quiet)
                            }
                        }
                    }
                } footer: { Text("One that’s already there keeps the same items here as everywhere else.") }
            }
            .navigationTitle("Add a database")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .onAppear { isSearching = true }
        .presentationDetents([.medium, .large])
    }

    private func pick(_ id: UUID) { onPick(id); dismiss() }
    private func create() { onCreate(typed.isEmpty ? Database.untitled : typed); dismiss() }
}
