import FormeModel
import SwiftUI

/// Items as cards, in a column for each choice of one field. Moving a card to another column makes that its choice.
struct ItemBoard: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]

    /// The column a line is open in, to add to.
    @State private var adding: String?

    private struct Column: Identifiable {
        /// Nil for items without a choice.
        var choice: Choice?
        var items: [DatabaseItem]
        var id: String { choice?.id ?? "" }
    }

    private func columns(_ field: Field) -> [Column] {
        let choices = field.choices, groups = Dictionary(grouping: items) { field.choice(id: $0[field.id]?.string)?.id ?? "" }
        let loose = groups[""] ?? []
        return (loose.isEmpty && !choices.isEmpty ? [] : [Column(items: loose)]) + choices.map { Column(choice: $0, items: groups[$0.id] ?? []) }
    }

    var body: some View {
        if let field = place.arrangement.columnField(in: database) {
            let columns = columns(field)
            if place.isNarrow { narrow(columns, field) } else { wide(columns, field) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("A board needs a choice field, such as a status. Each choice is a column.").foregroundStyle(Theme.inkThree)
                Button("Add a status") {
                    place.change("Add Field") { draft in
                        let id = draft.addField("Status", .choice)
                        for name in ["To do", "Doing", "Done"] { _ = draft.choice(named: name, in: id) }
                        if let done = draft.database[id]?.choice(named: "Done") { draft.editChoice(done.id, in: id) { $0.isDone = true } }
                    }
                }
                .buttonStyle(.kit())
            }
            .padding(.vertical, 12)
            .padding(.horizontal, place.isInline ? 0 : 20)
        }
    }

    // MARK: Side by side

    private func wide(_ columns: [Column], _ field: Field) -> some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(columns) { column in
                    wideColumn(column, field)
                        .padding(4)
                        .frame(width: 264)
                        .frame(maxHeight: place.isInline ? nil : .infinity, alignment: .top)
                        // The space between and below the cards takes drops too.
                        .contentShape(.rect)
                        .modifier(ItemDrop(place: place, fills: true) { move($0, to: column, field) })
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, place.isInline ? 0 : 20)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func wideColumn(_ column: Column, _ field: Field) -> some View {
        let shown = ShowAll.first(column.items, in: place)
        return VStack(alignment: .leading, spacing: 8) {
            heading(column)
            // At the top, where it's in sight however long the column is.
            if adding == column.id {
                AddLine(place: place, database: database, prompt: "Name", extra: extra(column, field), focusesAtOnce: true) { adding = nil }
            }
            if place.isInline {
                ForEach(shown) { card($0, field) }
                if shown.count < column.items.count || place.showsAll { ShowAll(place: place, count: column.items.count) }
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(shown) { card($0, field) }
                    }
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func heading(_ column: Column) -> some View {
        let name = column.choice?.name ?? "None"
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(name).kitText(.section)
                Text("\(column.items.count)").kitText(.body, color: Theme.inkThree).monospacedDigit()
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            KitIconButton("Add an item to \(name)", "plus") { adding = column.id }
        }
        .padding(.leading, 2)
    }

    // MARK: One at a time

    private func narrow(_ columns: [Column], _ field: Field) -> some View {
        let column = columns.first { $0.id == place.column } ?? columns.first { !$0.items.isEmpty } ?? columns[0]
        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(columns) { other in
                        tab(other, isOn: other.id == column.id)
                            // Cards can still be dragged to a column that isn't in view.
                            .modifier(ItemDrop(place: place, fills: true) { move($0, to: other, field) })
                    }
                }
                .padding(.horizontal, place.isInline ? 0 : 20)
            }
            if place.isInline { cards(column, field) } else { ScrollView { cards(column, field).padding(.horizontal, 20).padding(.bottom, 60) }.scrollDismissesKeyboard(.interactively) }
        }
        .padding(.top, 6)
    }

    private func tab(_ column: Column, isOn: Bool) -> some View {
        Button { place.column = column.id } label: {
            HStack(spacing: 6) {
                Text(column.choice?.name ?? "None")
                Text("\(column.items.count)").monospacedDigit()
            }
            .kitText(.button, color: isOn ? Theme.onInk : Theme.ink)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(isOn ? Theme.ink : Theme.card, in: .rect(cornerRadius: 12))
            .overlay { if !isOn { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.edge) } }
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func cards(_ column: Column, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(ShowAll.first(column.items, in: place)) { card($0, field) }
            ShowAll(place: place, count: column.items.count)
            AddCard(place: place, database: database, extra: extra(column, field))
        }
    }

    // MARK: Cards

    private func card(_ item: DatabaseItem, _ field: Field) -> some View {
        let details = place.arrangement.fields(of: database).filter { !$0.isName && $0.id != field.id && !item[$0.id].isBlank }, isDone = place.isDone(item)
        return Button { place.sheet = .item(item.id) } label: { cardFace(item, details, isDone: isDone) }
            .buttonStyle(KitBareStyle(radius: 12))
            .contextMenu { ItemMenu(place: place, item: item, database: database, moveTitle: "Move to") }
            .draggable(DraggedItem(database: place.id, item: item.id))
            .modifier(ItemDrop(place: place) { drop($0, before: item, field) })
            // Beside the card's own button, not inside it, so that each can be reached.
            .overlay(alignment: .topTrailing) { cardMenu(item) }
    }

    private func cardFace(_ item: DatabaseItem, _ details: [Field], isDone: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.kit(.button))
                .foregroundStyle(isDone || item.name.isEmpty ? Theme.inkThree : Theme.ink)
                .multilineTextAlignment(.leading)
                .lineLimit(4)
                .padding(.trailing, 36)
            if !details.isEmpty {
                FlowRow(spacing: 6) { ForEach(details) { FieldText(place: place, item: item, field: $0) } }
                    .font(.kit(.detail))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .kitCard(radius: 12)
        .contentShape(.rect(cornerRadius: 12))
    }

    private func cardMenu(_ item: DatabaseItem) -> some View {
        KitMenu {
            ItemMenu(place: place, item: item, database: database, moveTitle: "Move to", isKit: true)
        } label: {
            KitIconFace(icon: "ellipsis")
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel("More for \(item.title)")
    }

    private func extra(_ column: Column, _ field: Field) -> [String: JSONValue] { column.choice.map { [field.id: .string($0.id)] } ?? [:] }

    private func move(_ id: UUID, to column: Column, _ field: Field) {
        withAnimation(.snappy(duration: 0.25)) { _ = place.change("Move Item") { $0.set(column.choice.map { .string($0.id) }, field.id, of: id) } }
    }

    /// Onto another card, so into its column, and right above it if they're in an order of their own.
    private func drop(_ id: UUID, before other: DatabaseItem, _ field: Field) {
        guard id != other.id else { return }
        let all = place.databases.items(in: place.id).values.filter { !$0.isDeleted && $0.id != id }.sorted(by: Arrangement.inOrder)
        let index = all.firstIndex { $0.id == other.id } ?? 0
        withAnimation(.snappy(duration: 0.25)) {
            _ = place.change("Move Item") { draft in
                draft.set(other[field.id], field.id, of: id)
                if place.isInOwnOrder { draft.move(id, after: index > 0 ? all[index - 1].id : nil) }
            }
        }
    }
}

/// A button that becomes a line to write on, under the one column there's room for.
private struct AddCard: View {
    let place: DatabasePlace
    let database: Database
    let extra: [String: JSONValue]
    @State private var isAdding = false

    var body: some View {
        if isAdding {
            AddLine(place: place, database: database, prompt: "Name", extra: extra, focusesAtOnce: true) { isAdding = false }
        } else {
            Button("Add", kit: "plus") { isAdding = true }
                .buttonStyle(.kit(.quiet))
                .accessibilityLabel("Add an item here")
        }
    }
}
