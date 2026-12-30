import FormeModel
import SwiftUI

/// Items as rows and fields as columns. Everything can be changed where it is.
struct ItemTable: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]

    private static let row: CGFloat = 54
    @State private var height: CGFloat = 0
    /// How much bigger the text is than usual.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1
    /// How far it's been scrolled sideways.
    @State private var scrolled = Scrolled()

    @Observable final class Scrolled { var x: CGFloat = 0 }

    /// Holds the names where they are while the other columns pass under them.
    private struct Pinned: ViewModifier {
        let scrolled: Scrolled
        let isOn: Bool
        /// The space to their left, which is covered as well.
        let margin: CGFloat

        func body(content: Content) -> some View {
            content
                .background { if isOn { Theme.paper.padding(.leading, -margin).padding(.bottom, 1) } }
                .offset(x: isOn ? scrolled.x : 0)
                .zIndex(isOn ? 1 : 0)
        }
    }

    private var fields: [Field] { place.arrangement.fields(of: database) }

    private func natural(_ field: Field) -> CGFloat {
        if let width = place.widths?[field.id] ?? place.arrangement.widths[field.id] { return width }
        if field.isName { return roomy(place.isNarrow ? 190 : 240) }
        let usual: CGFloat = switch field.kind {
        case .number: 100
        case .tick: 116
        case .choice: 130
        case .date: 140
        default: 180
        }
        return roomy(usual)
    }

    /// Wider for larger text so that words can still be told apart, though never so wide that the names, which stay put, leave no room for the rest.
    private func roomy(_ width: CGFloat) -> CGFloat {
        let wider = width * min(max(textScale, 1), 1.8)
        return place.width > 0 ? min(wider, max(place.width * 0.6, width)) : wider
    }

    /// The names get whatever room is left, and give some up before anything goes over the edge.
    private var widths: [String: CGFloat] {
        var widths = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, natural($0)) })
        let spare = place.width - margin * 2 - widths.values.reduce(0, +) - 44
        if place.width > 0, place.widths == nil, place.arrangement.widths[Field.name] == nil { widths[Field.name] = max((widths[Field.name] ?? 0) + spare, roomy(170)) }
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
                .onScrollGeometryChange(for: CGFloat.self) { max($0.contentOffset.x + $0.contentInsets.leading, 0) } action: { scrolled.x = $1 }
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
                    } header: { header(widths).background(Theme.paper) }
                }
                .padding(.horizontal, margin)
                // Anything smaller than the screen would be in the middle of it.
                .frame(minWidth: place.width, minHeight: height, alignment: .topLeading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .onScrollGeometryChange(for: CGFloat.self) { max($0.contentOffset.x + $0.contentInsets.leading, 0) } action: { scrolled.x = $1 }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.topLeading)
            .modifier(AddBar(place: place, database: database))
        }
    }

    // MARK: Rows

    private func row(_ item: DatabaseItem, _ widths: [String: CGFloat]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields) { field in cell(item, field, widths[field.id]) }
            Color.clear.frame(width: 44, height: 1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
        .contentShape(.rect)
        .contextMenu { ItemMenu(place: place, item: item, database: database) }
        .dragsItem(item, in: place)
    }

    private func cell(_ item: DatabaseItem, _ field: Field, _ width: CGFloat?) -> some View {
        HStack(spacing: 0) {
            FieldCell(place: place, item: item, field: field, prompt: field.isName ? "Untitled" : "", inset: 8)
                .font(.kit(.body, weight: field.isName ? .medium : nil))
            if field.isName {
                Button { place.sheet = .item(item.id) } label: {
                    KitIcon("arrow.up.left.and.arrow.down.right", size: 15).foregroundStyle(Theme.inkThree).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 10))
                .accessibilityLabel("Open \(item.title)")
                .help("Open")
            }
        }
        .padding(.leading, field.isName ? 2 : 12)
        .padding(.trailing, 4)
        .frame(width: width, alignment: .leading)
        // As tall as the row, so that a pinned name covers all of what passes under it.
        .frame(minHeight: Self.row, maxHeight: .infinity)
        .clipped()
        .overlay { if place.editing == .init(item: item.id, field: field.id) { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.ink, lineWidth: 2).allowsHitTesting(false) } }
        .modifier(Pinned(scrolled: scrolled, isOn: field.isName, margin: margin))
    }

    // MARK: Headings

    private func header(_ widths: [String: CGFloat]) -> some View {
        HStack(spacing: 0) {
            ForEach(fields) { field in
                heading(field, widths[field.id])
                    .overlay(alignment: .trailing) { handle(field, widths[field.id] ?? 0) }
                    .modifier(Pinned(scrolled: scrolled, isOn: field.isName, margin: margin))
            }
            KitMenu { AddFieldMenu(place: place) } label: { KitIcon("plus").foregroundStyle(Theme.inkThree).frame(width: 44, height: 44).contentShape(.rect) }
                .buttonStyle(KitBareStyle(radius: 10))
                .accessibilityLabel("Add a field")
        }
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
    }

    private func heading(_ field: Field, _ width: CGFloat?) -> some View {
        let sort = place.arrangement.sort.flatMap { $0.field == field.id ? $0 : nil }
        let order: String = sort.map { $0.isDescending ? "Sorted backwards" : "Sorted forwards" } ?? ""
        return KitMenu { FieldMenu(place: place, field: field) } label: {
            HStack(spacing: 6) {
                KitIcon(field.kind?.symbol ?? "questionmark", size: 15)
                Text(field.name).lineLimit(1)
                if let sort { KitIcon(sort.isDescending ? "arrow.down" : "arrow.up", size: 13) }
                Spacer(minLength: 0)
            }
            .font(.kit(.description, weight: .medium))
            .foregroundStyle(Theme.inkThree)
            .padding(.leading, field.isName ? 2 : 12)
            .frame(width: width)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 8))
        .accessibilityValue(order)
    }

    /// Makes a column wider or narrower.
    private func handle(_ field: Field, _ width: CGFloat) -> some View {
        // No line, as a table has none down it. The pointer shows where to take hold.
        Color.clear
            .frame(width: 14, height: 44)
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
        Button("Edit field…", kit: "slider.horizontal.3") { place.sheet = .field(field.id) }
        Divider()
        Button("Sort forwards", kit: "arrow.up") { place.arrangement.sort = .init(field: field.id) }
        Button("Sort backwards", kit: "arrow.down") { place.arrangement.sort = .init(field: field.id, isDescending: true) }
        if place.arrangement.sort != nil { Button("Don’t sort", kit: "arrow.up.arrow.down") { place.arrangement.sort = nil } }
        if !field.isName, let database = place.database {
            let fields = place.arrangement.fields(of: database).filter { !$0.isName }, index = fields.firstIndex { $0.id == field.id } ?? 0
            Divider()
            if index > 0 { Button("Move left", kit: "arrow.left") { place.change("Move Field") { $0.moveField(field.id, before: fields[index - 1].id) } } }
            if index + 1 < fields.count { Button("Move right", kit: "arrow.right") { place.change("Move Field") { $0.moveField(field.id, before: index + 2 < fields.count ? fields[index + 2].id : nil) } } }
            Button("Hide here", kit: "eye.slash") { place.arrangement.hidden.insert(field.id) }
            Divider()
            Button("Delete field", kit: "trash", role: .destructive) { place.change("Delete Field") { $0.deleteField(field.id) } }
        }
    }
}

struct AddFieldMenu: View {
    let place: DatabasePlace

    var body: some View {
        Section("Add a field") {
            ForEach(Field.Kind.allCases, id: \.self) { kind in
                Button(kind.title, kit: kind.symbol) {
                    var id = ""
                    place.change("Add Field") { id = $0.addField(kind.title, kind) }
                    place.sheet = .field(id)
                }
            }
        }
        if let database = place.database, database.shown.contains(where: { place.arrangement.hidden.contains($0.id) }) {
            Section("Hidden here") {
                ForEach(database.shown.filter { place.arrangement.hidden.contains($0.id) }) { field in Button(field.name, kit: "eye") { place.arrangement.hidden.remove(field.id) } }
            }
        }
    }
}
