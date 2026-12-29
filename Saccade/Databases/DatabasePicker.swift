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
        KitSheet("Add a database", cancel: { dismiss() }) {
            KitForm {
                search
                KitSection(footer: "One that’s already there keeps the same items here as everywhere else.") {
                    KitRow(newTitle, icon: "plus") { create() }
                    ForEach(found) { database in
                        KitRow(database.title, detail: count(database), icon: Place.database(database.id).symbol) { pick(database.id) }
                    }
                }
            }
        }
        .onAppear { isSearching = true }
        .presentationDetents([.medium, .large])
    }

    private var search: some View {
        TextField("Search, or name a new database", text: $query)
            .autocorrectionDisabled()
            .focused($isSearching)
            .submitLabel(.done)
            .onSubmit { if let first = found.first, !typed.isEmpty { pick(first.id) } else { create() } }
            .kitFieldLook(isFocused: isSearching)
    }

    private var newTitle: String { typed.isEmpty ? "New database" : "New database “\(typed)”" }

    private func count(_ database: Database) -> String {
        let count = library.databases.items(in: database.id).values.count { !$0.isDeleted }
        return count == 1 ? "1 item" : "\(count) items"
    }

    private func pick(_ id: UUID) { onPick(id); dismiss() }
    private func create() { onCreate(typed.isEmpty ? Database.untitled : typed); dismiss() }
}
