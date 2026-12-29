import FormeModel
import SwiftUI

/// Items as cards, in a column for each choice of one field. Moving a card to another column makes that its choice.
struct ItemBoard: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]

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
                Text("A board needs a choice field, such as a status. Each choice is a column.").foregroundStyle(Theme.quiet)
                Button("Add a status") {
                    place.change("Add Field") { draft in
                        let id = draft.addField("Status", .choice)
                        for name in ["To do", "Doing", "Done"] { _ = draft.choice(named: name, in: id) }
                        if let done = draft.database[id]?.choice(named: "Done") { draft.editChoice(done.id, in: id) { $0.isDone = true } }
                    }
                }
                .buttonStyle(.bordered)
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
                    let shown = ShowAll.first(column.items, in: place)
                    VStack(alignment: .leading, spacing: 8) {
                        heading(column)
                        if place.isInline {
                            ForEach(shown) { card($0, field) }
                            if shown.count < column.items.count || place.showsAll { ShowAll(place: place, count: column.items.count) }
                            AddCard(place: place, database: database, extra: extra(column, field))
                        } else {
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(shown) { card($0, field) }
                                    AddCard(place: place, database: database, extra: extra(column, field))
                                }
                                .padding(.bottom, 40)
                            }
                            .scrollIndicators(.never)
                        }
                    }
                    .padding(8)
                    .frame(width: 264)
                    .frame(maxHeight: place.isInline ? nil : .infinity, alignment: .top)
                    .background((column.choice?.color.tint ?? Color.gray).opacity(0.07), in: .rect(cornerRadius: 12))
                    .modifier(ItemDrop(place: place, fills: true) { move($0, to: column, field) })
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, place.isInline ? 0 : 20)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func heading(_ column: Column) -> some View {
        HStack(spacing: 8) {
            if let choice = column.choice { ChoiceChip(choice: choice) } else { Text("None").foregroundStyle(Theme.quiet).frame(height: 24) }
            Text("\(column.items.count)").monospacedDigit().foregroundStyle(Theme.quiet)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: One at a time

    private func narrow(_ columns: [Column], _ field: Field) -> some View {
        let column = columns.first { $0.id == place.column } ?? columns.first { !$0.items.isEmpty } ?? columns[0]
        return VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(columns) { other in
                        let isOn = other.id == column.id, tint = other.choice?.color.tint ?? .gray
                        Button { place.column = other.id } label: {
                            HStack(spacing: 6) {
                                Text(other.choice?.name ?? "None").fontWeight(isOn ? .semibold : .regular)
                                Text("\(other.items.count)").monospacedDigit().foregroundStyle(Theme.quiet)
                            }
                            .foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .background(tint.opacity(isOn ? 0.22 : 0.07), in: .capsule)
                            .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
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
        return Button { place.sheet = .item(item.id) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.title).fontWeight(.medium).foregroundStyle(isDone || item.name.isEmpty ? Theme.quiet : Theme.ink).multilineTextAlignment(.leading).lineLimit(4)
                if !details.isEmpty { FlowRow(spacing: 6) { ForEach(details) { FieldText(place: place, item: item, field: $0) } }.font(.footnote) }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5))
            .contentShape(.rect(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .contextMenu { ItemMenu(place: place, item: item, database: database) }
        .draggable(DraggedItem(database: place.id, item: item.id))
        .modifier(ItemDrop(place: place) { drop($0, before: item, field) })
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

/// A button that becomes a line to write on.
private struct AddCard: View {
    let place: DatabasePlace
    let database: Database
    let extra: [String: JSONValue]
    @State private var isAdding = false

    var body: some View {
        if isAdding {
            AddLine(place: place, database: database, prompt: "Name", extra: extra, focusesAtOnce: true) { isAdding = false }.padding(.horizontal, 8)
        } else {
            Button { isAdding = true } label: { Label("Add", systemImage: "plus").foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).padding(.horizontal, 8).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Add an item here")
        }
    }
}
