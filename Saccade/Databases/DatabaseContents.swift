import FormeModel
import SwiftUI

/// A database's items, however they're shown in this place, and everything that opens from them.
struct DatabaseContents: View {
    @Bindable var place: DatabasePlace

    var body: some View {
        if let database = place.database {
            let items = place.items
            VStack(alignment: .leading, spacing: 0) {
                FilterRow(place: place, database: database)
                switch place.arrangement.layout {
                case .table: ItemTable(place: place, database: database, items: items)
                case .list: ItemList(place: place, database: database, items: items)
                case .board: ItemBoard(place: place, database: database, items: items)
                case .calendar: ItemCalendar(place: place, database: database, items: items)
                }
            }
            .font(.subheadline)
        }
    }
}

/// The sheets that items and fields open in. Goes on the outermost view of a place, once.
struct DatabaseSheets: ViewModifier {
    @Bindable var place: DatabasePlace

    func body(content: Content) -> some View {
        content.sheet(item: $place.sheet) { sheet in
            switch sheet {
            case .item(let id): ItemSheet(place: place, id: id)
            case .fields: FieldsSheet(place: place)
            case .field(let id): NavigationStack { FieldForm(place: place, id: id).toolbar { DoneButton() } }.presentationDetents([.medium, .large])
            case .note(let item, let id):
                NotePicker(library: place.library, title: "Link to note") { _ in true } onPick: { note in
                    if let field = place.database?[id] { place.set(.string(note.id.uuidString), field, of: item) }
                } onCreate: { title in
                    Task {
                        guard let note = try? await place.library.createDocument(titled: title, in: nil), let field = place.database?[id] else { return }
                        place.set(.string(note.id.uuidString), field, of: item)
                    }
                }
            }
        }
    }
}

struct DoneButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss
    var body: some ToolbarContent { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
}

// MARK: - Ways of showing it

struct LayoutPicker: View {
    let place: DatabasePlace

    var body: some View {
        let layout = place.arrangement.layout
        // On its own screen there's always room for all four.
        if place.isNarrow, place.isInline {
            Menu { Picker("Show as", selection: selection) { ForEach(Arrangement.Layout.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol) } } } label: {
                Image(systemName: layout.symbol).frame(width: 36, height: 36).contentShape(.rect)
            }
            .accessibilityLabel("Show as")
            .accessibilityValue(layout.title)
        } else {
            HStack(spacing: 2) {
                ForEach(Arrangement.Layout.allCases, id: \.self) { other in
                    let isOn = other == layout
                    Button { place.arrangement.layout = other } label: {
                        Image(systemName: other.symbol)
                            .foregroundStyle(isOn ? Theme.accent : Theme.quiet)
                            .frame(width: 34, height: 28)
                            .background(isOn ? Theme.accent.opacity(0.14) : .clear, in: .rect(cornerRadius: 7))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(other.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .help(other.title)
                }
            }
        }
    }

    private var selection: Binding<Arrangement.Layout> { Binding { place.arrangement.layout } set: { place.arrangement.layout = $0 } }
}

/// Opens the filters and the order.
struct FilterButton: View {
    let place: DatabasePlace
    @State private var isOpen = false

    var body: some View {
        let isOn = place.database.map { !place.arrangement.activeFilters(in: $0).isEmpty || place.arrangement.sort != nil } ?? false
        Button { isOpen = true } label: {
            Image(systemName: isOn ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease").foregroundStyle(isOn ? Theme.accent : Theme.ink).frame(width: 36, height: 36).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter and sort")
        .help("Filter and sort")
        .popover(isPresented: $isOpen) { FilterForm(place: place).frame(minWidth: 360, minHeight: 330).presentationDetents([.medium, .large]) }
    }
}

/// What's left out here, said where it can't be missed.
private struct FilterRow: View {
    let place: DatabasePlace
    let database: Database

    var body: some View {
        let filters = place.arrangement.activeFilters(in: database)
        if !filters.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(filters, id: \.self) { filter in
                        Button { place.arrangement.filters.removeAll { $0 == filter } } label: {
                            HStack(spacing: 5) {
                                Text(filter.words(in: database)).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.weight(.semibold))
                            }
                            .font(.footnote)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Theme.accent.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .accessibilityHint("Removes the filter")
                    }
                }
            }
            .frame(height: 34)
        }
    }
}

extension ItemFilter {
    @MainActor func words(in database: Database) -> String {
        guard let field = database[field] else { return "" }
        let what: String = switch value {
        case .array(let ids)?: ids.compactMap { field.choice(id: $0.string)?.name }.joined(separator: " or ")
        case .number(let number)?: number.formatted()
        case .string(let words)?: "“\(words)”"
        default: ""
        }
        return test.takesValue ? "\(field.name) \(test.title) \(what)" : "\(field.name) \(test.title)"
    }
}

/// The filters and the order, as a form.
private struct FilterForm: View {
    @Bindable var place: DatabasePlace

    var body: some View {
        let database = place.database, fields = database?.shown ?? []
        Form {
            Section("Only show items where") {
                ForEach(Array(place.arrangement.filters.enumerated()), id: \.offset) { index, filter in
                    if let database, let field = database[filter.field] { row(index, filter, field) }
                }
                Menu {
                    ForEach(fields) { field in
                        Button(field.name, systemImage: field.kind?.symbol ?? "questionmark") { place.arrangement.filters.append(ItemFilter(field.id, ItemFilter.tests(for: field.kind)[0])) }
                    }
                } label: { Label("Add a filter", systemImage: "plus") }
            }
            Section("Order") {
                Picker("Sort by", selection: Binding { database?[place.arrangement.sort?.field]?.id } set: { place.arrangement.sort = $0.map { .init(field: $0, isDescending: place.arrangement.sort?.isDescending ?? false) } }) {
                    Text("As arranged").tag(String?.none)
                    ForEach(fields) { Text($0.name).tag(Optional($0.id)) }
                }
                if place.arrangement.sort != nil {
                    Toggle("Reversed", isOn: Binding { place.arrangement.sort?.isDescending ?? false } set: { place.arrangement.sort?.isDescending = $0 })
                }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ index: Int, _ filter: ItemFilter, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(field.name)
                Picker("Test", selection: binding(index, filter).test) { ForEach(ItemFilter.tests(for: field.kind), id: \.self) { Text($0.title) } }.labelsHidden()
                Spacer(minLength: 0)
                Button("Remove filter", systemImage: "minus.circle.fill") { if place.arrangement.filters.indices.contains(index) { place.arrangement.filters.remove(at: index) } }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.quiet)
            }
            if filter.test.takesValue { value(binding(index, filter), field) }
        }
    }

    @ViewBuilder private func value(_ filter: Binding<ItemFilter>, _ field: Field) -> some View {
        switch field.kind {
        case .choice, .choices:
            let ids = filter.wrappedValue.value?.array?.compactMap(\.string) ?? []
            FlowRow(spacing: 6) {
                ForEach(field.choices) { choice in
                    let isOn = ids.contains(choice.id)
                    Button { filter.wrappedValue.value = .array((isOn ? ids.filter { $0 != choice.id } : ids + [choice.id]).map(JSONValue.string)) } label: {
                        ChoiceChip(choice: choice).opacity(isOn ? 1 : 0.55).overlay { if isOn { Capsule().strokeBorder(choice.color.tint, lineWidth: 1.5) } }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        case .number:
            TextField("Number", text: Binding { filter.wrappedValue.value?.number?.formatted(.number.grouping(.never)) ?? "" } set: { filter.wrappedValue.value = field.value(from: $0) }).keyboardType(.numbersAndPunctuation)
        default:
            TextField("Words", text: Binding { filter.wrappedValue.value?.string ?? "" } set: { filter.wrappedValue.value = $0.isEmpty ? nil : .string($0) }).autocorrectionDisabled()
        }
    }

    private func binding(_ index: Int, _ filter: ItemFilter) -> Binding<ItemFilter> {
        Binding { place.arrangement.filters.indices.contains(index) ? place.arrangement.filters[index] : filter } set: { if place.arrangement.filters.indices.contains(index) { place.arrangement.filters[index] = $0 } }
    }
}

/// Puts things side by side, and on another line when there's no more room.
struct FlowRow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = [], heights: [CGFloat] = [], start = 0
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        // What's on one line is level through the middle.
        func level() { for index in start..<points.count { points[index].y += (line - heights[index]) / 2 } }
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                level()
                (x, y, line, start) = (0, y + line + spacing, 0, points.count)
            }
            points.append(CGPoint(x: x, y: y))
            heights.append(size.height)
            x += size.width + spacing
            (line, widest) = (max(line, size.height), max(widest, x - spacing))
        }
        level()
        return (points, CGSize(width: min(widest, width), height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, places(bounds.width, subviews).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

// MARK: - Adding

/// Makes an item of one line, showing what it has understood before it's added.
struct AddLine: View {
    let place: DatabasePlace
    let database: Database
    var prompt: LocalizedStringKey = "Add an item, such as “Lab report fri #physics”"
    /// What goes with being added here, such as the column it's in.
    var extra: [String: JSONValue] = [:]
    var focusesAtOnce = false
    var onEnd: () -> Void = {}
    @State private var line = ""
    @State private var ignored: Set<String> = []
    @FocusState private var hasFocus: Bool

    var body: some View {
        let said = QuickAdd(line, for: database, ignoring: ignored)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(Theme.accent).accessibilityHidden(true)
                // One that grows keeps the caret after Return, where any other lets go of it, and the next item would be lost.
                TextField("New item", text: $line, prompt: Text(prompt), axis: .vertical)
                    .textFieldStyle(.plain)
                    .focused($hasFocus)
                    .submitLabel(.done)
                    .onChange(of: line) { _, new in
                        guard new.contains(where: \.isNewline) else { return }
                        let lines = new.split(whereSeparator: \.isNewline).map(String.init)
                        // Several pasted at once are an item each.
                        line = ""
                        if lines.isEmpty { hasFocus = false; onEnd() } else { add(lines.map { QuickAdd($0, for: database, ignoring: ignored) }) }
                    }
                    .onKeyPress(.escape) { line = ""; hasFocus = false; onEnd(); return .handled }
                    .accessibilityLabel("Add an item")
                if !line.isEmpty { Button("Add") { add([said]) }.buttonStyle(.plain).fontWeight(.semibold).foregroundStyle(Theme.accent).transition(.opacity) }
            }
            .frame(minHeight: 40)
            if !said.parts.isEmpty {
                FlowRow(spacing: 6) {
                    ForEach(said.parts) { part in
                        Button { ignored.insert(part.words) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: database[part.field]?.kind?.symbol ?? "tag")
                                Text(part.title)
                                Image(systemName: "xmark").font(.caption2.weight(.semibold)).foregroundStyle(Theme.quiet)
                            }
                            .font(.footnote)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Color(.tertiarySystemFill), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(database[part.field]?.name ?? ""), \(part.title)")
                        .accessibilityHint("Keeps it in the name instead")
                    }
                }
                .padding(.leading, 24)
                .padding(.bottom, 8)
            }
        }
        .onAppear { if focusesAtOnce { DispatchQueue.main.async { hasFocus = true } } }
        .onChange(of: said.parts.count) { place.resized() }
        .onChange(of: hasFocus) { before, now in if before, !now, line.isEmpty { onEnd() } }
    }

    private func add(_ said: [QuickAdd]) {
        place.add(said.filter { !$0.name.isEmpty || !$0.parts.isEmpty }, with: extra)
        (line, ignored) = ("", [])
        hasFocus = true
    }
}

/// Keeps the add line at the bottom of a database's own screen, above the keyboard and never a long scroll away, and brings
/// whatever it adds into view.
struct AddBar: ViewModifier {
    let place: DatabasePlace
    let database: Database

    func body(content: Content) -> some View {
        ScrollViewReader { scroll in
            content
                .onChange(of: place.added) { _, added in
                    guard let added else { return }
                    // Once it's one of the rows.
                    DispatchQueue.main.async { withAnimation(.snappy) { scroll.scrollTo(added, anchor: UnitPoint(x: 0, y: 0.6)) } }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    AddLine(place: place, database: database)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 4)
                        .background(.bar)
                        .overlay(alignment: .top) { Theme.hairline.opacity(0.6).frame(height: 0.5) }
                }
        }
    }
}

/// What can be done to an item, wherever it's shown.
struct ItemMenu: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let database: Database

    var body: some View {
        Button("Open", systemImage: "rectangle.expand.vertical") { place.sheet = .item(item.id) }
        Button("Open as a page", systemImage: "doc.text") { place.openPage(item.id) }
        if let field = place.arrangement.columnField(in: database) {
            Menu(field.name, systemImage: Field.Kind.choice.symbol) {
                Picker(field.name, selection: Binding { field.choice(id: item[field.id]?.string)?.id } set: { place.set($0.map(JSONValue.string), field, of: item.id) }) {
                    ForEach(field.choices) { Text($0.name).tag(Optional($0.id)) }
                    Text("None").tag(String?.none)
                }
            }
        }
        Button("Duplicate", systemImage: "plus.square.on.square") { place.duplicate(item) }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive) { place.delete([item.id]) }
    }
}

/// Opens the rest, when a document shows only the first few.
struct ShowAll: View {
    let place: DatabasePlace
    let count: Int

    /// Only those there's room for.
    @MainActor static func first<Item>(_ items: [Item], in place: DatabasePlace) -> ArraySlice<Item> {
        place.isInline ? items.prefix(place.showsAll ? DatabasePlace.many : DatabasePlace.few) : items[...]
    }

    var body: some View {
        if place.isInline, count > DatabasePlace.few {
            HStack(spacing: 16) {
                Button(place.showsAll ? "Show fewer" : "Show \(count <= DatabasePlace.many ? "all \(count)" : "more")") { place.showsAll.toggle() }
                if count > DatabasePlace.many, place.showsAll { Button("Open all \(count)") { AppState.shared.actions.go(to: .database(place.id)) } }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
            .frame(height: 38)
        }
    }
}

struct NothingHere: View {
    let place: DatabasePlace
    let database: Database

    var body: some View {
        let isFiltered = !place.arrangement.activeFilters(in: database).isEmpty && place.databases.items(in: place.id).values.contains { !$0.isDeleted }
        Text(isFiltered ? "Nothing matches the filter" : "Nothing here yet").foregroundStyle(Theme.quiet).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

// MARK: - Dragging

extension View {
    /// Lets an item be picked up, and others be put in its place.
    @ViewBuilder func dragsItem(_ item: DatabaseItem, in place: DatabasePlace, reorders: Bool = true) -> some View {
        let dragged = DraggedItem(database: place.id, item: item.id)
        if reorders, place.isInOwnOrder {
            draggable(dragged) { DragPreview(item: item) }.modifier(ItemDrop(place: place) { place.move($0, before: item.id) })
        } else {
            draggable(dragged) { DragPreview(item: item) }
        }
    }
}

private struct DragPreview: View {
    let item: DatabaseItem
    var body: some View { Text(item.title).font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 8).background(Theme.surface, in: .rect(cornerRadius: 8)) }
}

/// Takes items dropped on it, and says where they'd go.
struct ItemDrop: ViewModifier {
    let place: DatabasePlace
    var fills = false
    let drop: (UUID) -> Void
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isOver { if fills { RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.12)).allowsHitTesting(false) } else { Theme.accent.frame(height: 2).allowsHitTesting(false) } }
            }
            .dropDestination(for: DraggedItem.self) { items, _ in
                let ours = items.filter { $0.database == place.id }
                ours.forEach { drop($0.item) }
                return !ours.isEmpty
            } isTargeted: { isOver = $0 }
    }
}
