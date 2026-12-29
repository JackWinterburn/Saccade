import FormeModel
import SwiftUI

/// Items as rows and fields as columns. Everything can be changed where it is.
struct ItemTable: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]

    private static let row: CGFloat = 40
    @State private var height: CGFloat = 0

    private var fields: [Field] { place.arrangement.fields(of: database) }

    private func natural(_ field: Field) -> CGFloat {
        if let width = place.widths?[field.id] ?? place.arrangement.widths[field.id] { return width }
        if field.isName { return place.isNarrow ? 190 : 240 }
        return switch field.kind {
        case .number: 100
        case .tick: 90
        case .choice: 130
        case .date: 140
        default: 180
        }
    }

    /// The names get whatever room is left, and give some up before anything goes over the edge.
    private var widths: [String: CGFloat] {
        var widths = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, natural($0)) })
        let spare = place.width - margin * 2 - widths.values.reduce(0, +) - 44
        if place.width > 0, place.widths == nil, place.arrangement.widths[Field.name] == nil { widths[Field.name] = max((widths[Field.name] ?? 0) + spare, 170) }
        return widths
    }

    /// On its own screen the rows start clear of the edge, and carry on under it.
    private var margin: CGFloat { place.isInline ? 0 : 20 }

    var body: some View {
        let widths = widths, shown = ShowAll.first(items, in: place)
        if place.isInline {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        header(widths)
                        ForEach(shown) { row($0, widths) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                if items.isEmpty { NothingHere(place: place, database: database) }
                ShowAll(place: place, count: items.count)
                AddLine(place: place, database: database)
            }
        } else {
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    Section {
                        ForEach(shown) { row($0, widths) }
                        // As wide as the screen, however wide the table is.
                        if items.isEmpty { NothingHere(place: place, database: database).frame(width: max(place.width - margin * 2, 0), alignment: .leading) }
                    } header: { header(widths).background(Color(.systemBackground)) }
                }
                .padding(.horizontal, margin)
                // Anything smaller than the screen would be in the middle of it.
                .frame(minWidth: place.width, minHeight: height, alignment: .topLeading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.topLeading)
            .modifier(AddBar(place: place, database: database))
        }
    }

    // MARK: Rows

    private func row(_ item: DatabaseItem, _ widths: [String: CGFloat]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields) { field in
                HStack(spacing: 0) {
                    FieldCell(place: place, item: item, field: field, prompt: field.isName ? "Untitled" : "")
                        .fontWeight(field.isName ? .medium : nil)
                    if field.isName {
                        Button { place.sheet = .item(item.id) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.caption).foregroundStyle(Theme.quiet).frame(width: 30, height: 36).contentShape(.rect) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(item.title)")
                            .help("Open")
                    }
                }
                .padding(.leading, field.isName ? 2 : 10)
                .padding(.trailing, 4)
                .frame(width: widths[field.id], height: Self.row, alignment: .leading)
                .clipped()
                .background { if place.editing == .init(item: item.id, field: field.id) { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.accent, lineWidth: 1.5) } }
                .overlay(alignment: .trailing) { Theme.hairline.opacity(0.5).frame(width: 0.5) }
            }
            Color.clear.frame(width: 44, height: Self.row)
        }
        .overlay(alignment: .bottom) { Theme.hairline.opacity(0.6).frame(height: 0.5) }
        .contentShape(.rect)
        .contextMenu { ItemMenu(place: place, item: item, database: database) }
        .dragsItem(item, in: place)
    }

    // MARK: Headings

    private func header(_ widths: [String: CGFloat]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields) { field in
                Menu { FieldMenu(place: place, field: field) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: field.kind?.symbol ?? "questionmark").font(.caption)
                        Text(field.name).lineLimit(1)
                        if let sort = place.arrangement.sort, sort.field == field.id { Image(systemName: sort.isDescending ? "arrow.down" : "arrow.up").font(.caption2.weight(.semibold)) }
                        Spacer(minLength: 0)
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.quiet)
                    .padding(.leading, field.isName ? 2 : 10)
                    .frame(width: widths[field.id], height: 34)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .overlay(alignment: .trailing) { handle(field, widths[field.id] ?? 0) }
            }
            Menu { AddFieldMenu(place: place) } label: { Image(systemName: "plus").foregroundStyle(Theme.quiet).frame(width: 44, height: 34).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a field")
        }
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 0.5) }
    }

    /// Makes a column wider or narrower.
    private func handle(_ field: Field, _ width: CGFloat) -> some View {
        Theme.hairline.opacity(0.5).frame(width: 0.5)
            .frame(width: 14, height: 34, alignment: .trailing)
            .contentShape(.rect)
            .hoverEffect(.highlight)
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag in
                let start = started ?? width
                started = start
                var new = place.widths ?? widths.mapValues { Double($0) }
                new[field.id] = min(max(start + drag.translation.width, 70), 700)
                place.widths = new
            }.onEnded { _ in
                if let width = place.widths?[field.id] { place.arrangement.widths[field.id] = width }
                (place.widths, started) = (nil, nil)
            })
            .accessibilityHidden(true)
    }

    /// How wide the column being dragged was to begin with.
    @State private var started: CGFloat?
}

/// What can be done to a field, from its heading.
struct FieldMenu: View {
    let place: DatabasePlace
    let field: Field

    var body: some View {
        Button("Edit field…", systemImage: "slider.horizontal.3") { place.sheet = .field(field.id) }
        Divider()
        Button("Sort forwards", systemImage: "arrow.up") { place.arrangement.sort = .init(field: field.id) }
        Button("Sort backwards", systemImage: "arrow.down") { place.arrangement.sort = .init(field: field.id, isDescending: true) }
        if place.arrangement.sort != nil { Button("Don’t sort", systemImage: "arrow.up.arrow.down") { place.arrangement.sort = nil } }
        if !field.isName, let database = place.database {
            let fields = place.arrangement.fields(of: database).filter { !$0.isName }, index = fields.firstIndex { $0.id == field.id } ?? 0
            Divider()
            if index > 0 { Button("Move left", systemImage: "arrow.left") { place.change("Move Field") { $0.moveField(field.id, before: fields[index - 1].id) } } }
            if index + 1 < fields.count { Button("Move right", systemImage: "arrow.right") { place.change("Move Field") { $0.moveField(field.id, before: index + 2 < fields.count ? fields[index + 2].id : nil) } } }
            Button("Hide here", systemImage: "eye.slash") { place.arrangement.hidden.insert(field.id) }
            Divider()
            Button("Delete field", systemImage: "trash", role: .destructive) { place.change("Delete Field") { $0.deleteField(field.id) } }
        }
    }
}

struct AddFieldMenu: View {
    let place: DatabasePlace

    var body: some View {
        Section("Add a field") {
            ForEach(Field.Kind.allCases, id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) {
                    var id = ""
                    place.change("Add Field") { id = $0.addField(kind.title, kind) }
                    place.sheet = .field(id)
                }
            }
        }
        if let database = place.database, database.shown.contains(where: { place.arrangement.hidden.contains($0.id) }) {
            Section("Hidden here") {
                ForEach(database.shown.filter { place.arrangement.hidden.contains($0.id) }) { field in Button(field.name, systemImage: "eye") { place.arrangement.hidden.remove(field.id) } }
            }
        }
    }
}
