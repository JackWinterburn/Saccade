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
        Group {
            if let item = place.item(id), !item.isDeleted, let database = place.database {
                KitSheet(database.title, done: ("Done", true, { dismiss() })) { details(item) }
                    .onAppear {
                        name = item.name
                        if item.name.isEmpty { DispatchQueue.main.async { isNaming = true } }
                    }
                    .onDisappear { save() }
            } else {
                KitSheet("Item", done: ("Done", true, { dismiss() })) {
                    KitEmpty("This item has been deleted", icon: "trash", text: "It’s in Recently deleted.")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func details(_ item: DatabaseItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 8) {
                    nameField(item)
                    more
                }
                FieldRows(place: place, id: id)
                ItemPageLink(place: place, item: item)
            }
            .font(.kit(.body))
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func nameField(_ item: DatabaseItem) -> some View {
        TextField("Name", text: $name, axis: .vertical)
            .font(.kit(.panel))
            .foregroundStyle(Theme.ink)
            .textFieldStyle(.plain)
            .focused($isNaming)
            .submitLabel(.done)
            // Return ends it, as a name is one line however many it takes up.
            .onChange(of: name) { _, new in if new.contains(where: \.isNewline) { name = new.split(whereSeparator: \.isNewline).joined(separator: " "); isNaming = false } }
            .onChange(of: isNaming) { _, isNaming in if !isNaming { save() } }
            .onChange(of: item.name) { _, new in if !isNaming { name = new } }
            .frame(minHeight: 44)
            .overlay { if isNaming { KitRing(radius: 8) } }
    }

    private var more: some View {
        KitMenu {
            Button("Duplicate", kit: "plus.square.on.square") { save(); if let item = place.item(id) { place.duplicate(item) } }
            Button("Edit fields…", kit: "slider.horizontal.3") { save(); dismiss(); DispatchQueue.main.async { place.sheet = .fields } }
            Divider()
            Button("Delete", kit: "trash", role: .destructive) { place.delete([id]) }
        } label: {
            KitIconFace(icon: "ellipsis")
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel("More")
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
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric(relativeTo: .body) private var labelWidth: CGFloat = 132

    var body: some View {
        if let item = place.item(id), let database = place.database {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(database.shown.filter { !$0.isName }) { field in row(item, field) }
            }
            .font(.kit(.body))
            .foregroundStyle(Theme.ink)
        }
    }

    private func row(_ item: DatabaseItem, _ field: Field) -> some View {
        // The name goes above very large words.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            HStack(spacing: 8) {
                KitIcon(field.kind?.symbol ?? "questionmark", size: 17)
                Text(field.name).kitText(.description, color: Theme.inkThree)
            }
            .foregroundStyle(Theme.inkThree)
            .frame(width: textSize.isAccessibilitySize ? nil : labelWidth, alignment: .leading)
            .contextMenu { Button("Edit field…", kit: "slider.horizontal.3") { place.sheet = .field(field.id) } }
            .accessibilityHidden(true)
            FieldCell(place: place, item: item, field: field, prompt: "Empty")
                .overlay { if place.editing == .init(item: item.id, field: field.id) { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.ink, lineWidth: 2).padding(.horizontal, -6).allowsHitTesting(false) } }
        }
        .frame(minHeight: 44)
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
                KitIcon("doc.text")
                VStack(alignment: .leading, spacing: 2) {
                    Text(words.isEmpty ? "Write on its page" : "Open its page").kitText(.button)
                    Text(words.isEmpty ? "Notes, photos, drawings and anything else" : words).kitText(.detail, color: Theme.inkThree).lineLimit(3).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                KitIcon("chevron.right", size: 17).foregroundStyle(Theme.inkThree)
            }
            .foregroundStyle(Theme.ink)
            .padding(14)
            .kitCard(radius: 12)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 12))
    }
}
