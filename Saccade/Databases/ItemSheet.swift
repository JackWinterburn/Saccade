import FormeModel
import SwiftUI

/// Everything about one item, over whatever it was opened from.
struct ItemSheet: View {
    @Bindable var place: DatabasePlace
    let id: UUID
    @State private var name = ""
    @FocusState private var isNaming: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            if let item = place.item(id), !item.isDeleted, let database = place.database {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        TextField("Name", text: $name, axis: .vertical)
                            .font(.title2.weight(.semibold))
                            .textFieldStyle(.plain)
                            .focused($isNaming)
                            .submitLabel(.done)
                            // Return ends it, as a name is one line however many it takes up.
                            .onChange(of: name) { _, new in if new.contains(where: \.isNewline) { name = new.split(whereSeparator: \.isNewline).joined(separator: " "); isNaming = false } }
                            .onChange(of: isNaming) { _, isNaming in if !isNaming { save() } }
                            .onChange(of: item.name) { _, new in if !isNaming { name = new } }
                        FieldRows(place: place, id: id)
                        ItemPageLink(place: place, item: item)
                    }
                    .font(.subheadline)
                    .padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .navigationTitle(database.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Menu("More", systemImage: "ellipsis") {
                            Button("Duplicate", systemImage: "plus.square.on.square") { save(); if let item = place.item(id) { place.duplicate(item) } }
                            Button("Edit fields…", systemImage: "slider.horizontal.3") { save(); dismiss(); DispatchQueue.main.async { place.sheet = .fields } }
                            Divider()
                            Button("Delete", systemImage: "trash", role: .destructive) { place.delete([id]) }
                        }
                    }
                    DoneButton()
                }
                .onAppear {
                    name = item.name
                    if item.name.isEmpty { DispatchQueue.main.async { isNaming = true } }
                }
                .onDisappear { save() }
            } else {
                ContentUnavailableView("This item has been deleted", systemImage: "trash").toolbar { DoneButton() }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let item = place.item(id), !item.isDeleted, let field = place.database?[Field.name], name != item.name else { return }
        place.set(words: name, field, of: id)
    }
}

/// An item's fields, one under another. In its sheet, and at the top of its page.
struct FieldRows: View {
    let place: DatabasePlace
    let id: UUID

    var body: some View {
        if let item = place.item(id), let database = place.database {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(database.shown.filter { !$0.isName }) { field in
                    HStack(spacing: 8) {
                        Label(field.name, systemImage: field.kind?.symbol ?? "questionmark")
                            .labelStyle(QuietLabel())
                            .lineLimit(1)
                            .frame(width: 124, alignment: .leading)
                            .contextMenu { Button("Edit field…", systemImage: "slider.horizontal.3") { place.sheet = .field(field.id) } }
                            .accessibilityHidden(true)
                        FieldCell(place: place, item: item, field: field, prompt: "Empty")
                    }
                    .frame(minHeight: 38)
                }
            }
            .font(.subheadline)
        }
    }

    private struct QuietLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 7) {
                configuration.icon.font(.footnote).frame(width: 18)
                configuration.title
            }
            .foregroundStyle(Theme.quiet)
        }
    }
}

/// The way to the item's page, with the start of what's on it.
private struct ItemPageLink: View {
    let place: DatabasePlace
    let item: DatabaseItem

    var body: some View {
        let words = place.library.words[item.id]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        Button { place.openPage(item.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: "doc.text").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(words.isEmpty ? "Write on its page" : "Open its page").foregroundStyle(Theme.accent).fontWeight(.medium)
                    Text(words.isEmpty ? "Notes, photos, drawings and anything else" : words).font(.footnote).foregroundStyle(Theme.quiet).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.quiet)
            }
            .padding(14)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
