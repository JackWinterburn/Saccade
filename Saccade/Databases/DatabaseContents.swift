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
            .font(.kit(.body))
            .foregroundStyle(Theme.ink)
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
            case .field(let id): FieldForm(place: place, id: id).presentationDetents([.medium, .large])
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

// MARK: - Ways of showing it

struct LayoutPicker: View {
    let place: DatabasePlace

    var body: some View {
        let layout = place.arrangement.layout
        // Among a document's words on a phone there's only room for the icon.
        if place.isNarrow, place.isInline {
            KitMenu { choices } label: { KitIconFace(icon: layout.symbol) }
                .buttonStyle(KitBareStyle(radius: 12))
                .accessibilityLabel("Show as")
                .accessibilityValue(layout.title)
        } else {
            KitMenu { choices } label: {
                HStack(spacing: 8) {
                    Text("View: \(layout.title)")
                    KitIcon("chevron.down", size: 16)
                }
            }
            .buttonStyle(.kit())
            .accessibilityLabel("Show as")
            .accessibilityValue(layout.title)
        }
    }

    private var choices: some View {
        KitMenuChoice("Show as", selection: selection, options: Arrangement.Layout.allCases, name: { $0.title }, icon: { $0.symbol })
    }

    private var selection: Binding<Arrangement.Layout> { Binding { place.arrangement.layout } set: { place.arrangement.layout = $0 } }
}

/// Opens the filters, the order or both, and says when they're on.
struct FilterButton: View {
    enum Part { case filters, order, both }

    let place: DatabasePlace
    var part = Part.both
    @State private var isOpen = false

    var body: some View {
        button.popover(isPresented: $isOpen) {
            FilterForm(place: place, part: part)
                .frame(minWidth: 360, idealHeight: 440)
                .presentationDetents([.medium, .large])
        }
    }

    private var count: Int { place.database.map { place.arrangement.activeFilters(in: $0).count } ?? 0 }
    private var orderTitle: String {
        guard let field = place.database?[place.arrangement.sort?.field] else { return "Sort" }
        return "Sort: \(field.name)"
    }

    @ViewBuilder private var button: some View {
        switch part {
        case .filters:
            Button(count == 0 ? "Filter" : "Filter: \(count)") { isOpen = true }.buttonStyle(.kit())
        case .order:
            Button(orderTitle) { isOpen = true }.buttonStyle(.kit())
        case .both:
            KitIconButton("Filter and sort", "line.3.horizontal.decrease", isOn: count > 0 || place.arrangement.sort != nil) { isOpen = true }
        }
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
                HStack(spacing: 8) {
                    ForEach(filters, id: \.self) { filter in
                        Button { place.arrangement.filters.removeAll { $0 == filter } } label: { RemovableChip(title: filter.words(in: database)) }
                            .buttonStyle(KitBareStyle(radius: 10))
                            .accessibilityHint("Removes the filter")
                    }
                }
            }
            .contentMargins(.horizontal, place.isInline ? 0 : 20, for: .scrollContent)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Something that a press takes away: a filter, or what the add line has understood.
private struct RemovableChip: View {
    var icon: String?
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            if let icon { KitIcon(icon, size: 15) }
            Text(title).kitText(.label)
            KitIcon("xmark", size: 13).foregroundStyle(Theme.inkThree)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 32)
        .background(Theme.well, in: .rect(cornerRadius: 10))
        .frame(minHeight: 44)
        .contentShape(.rect)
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
    let part: FilterButton.Part
    @Environment(\.dismiss) private var dismiss

    private var title: LocalizedStringKey {
        switch part {
        case .filters: "Filter"
        case .order: "Sort"
        case .both: "Filter and sort"
        }
    }

    var body: some View {
        KitSheet(title, done: ("Done", true, { dismiss() })) {
            KitForm {
                if part != .order { filters }
                if part != .filters { order }
            }
        }
    }

    private var filters: some View {
        let database = place.database, fields = database?.shown ?? []
        return KitSection("Only show items where") {
            ForEach(Array(place.arrangement.filters.enumerated()), id: \.offset) { index, filter in
                if let database, let field = database[filter.field] { row(index, filter, field) }
            }
            KitMenu {
                ForEach(fields) { field in
                    Button(field.name, kit: field.kind?.symbol ?? "questionmark") { place.arrangement.filters.append(ItemFilter(field.id, ItemFilter.tests(for: field.kind)[0])) }
                }
            } label: {
                HStack(spacing: 12) {
                    KitIcon("plus")
                    Text("Add a filter")
                }
                .kitText(.body)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
        }
    }

    private var order: some View {
        let fields = place.database?.shown ?? []
        let options: [String?] = [nil] + fields.map { Optional($0.id) }
        let sorted = Binding<String?> { place.database?[place.arrangement.sort?.field]?.id } set: { new in
            place.arrangement.sort = new.map { .init(field: $0, isDescending: place.arrangement.sort?.isDescending ?? false) }
        }
        return KitSection("Order") {
            KitChoice("Sort by", selection: sorted, options: options, name: { id in fields.first { $0.id == id }?.name ?? "As arranged" })
            if place.arrangement.sort != nil {
                Toggle("Reversed", isOn: Binding { place.arrangement.sort?.isDescending ?? false } set: { place.arrangement.sort?.isDescending = $0 }).toggleStyle(.kit)
            }
        }
    }

    private func row(_ index: Int, _ filter: ItemFilter, _ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(field.name).kitText(.section)
                Spacer(minLength: 0)
                KitIconButton("Remove filter", "minus.circle") { if place.arrangement.filters.indices.contains(index) { place.arrangement.filters.remove(at: index) } }
            }
            KitChoice("Test", selection: binding(index, filter).test, options: ItemFilter.tests(for: field.kind), name: { $0.title })
            if filter.test.takesValue { value(binding(index, filter), field) }
        }
    }

    @ViewBuilder private func value(_ filter: Binding<ItemFilter>, _ field: Field) -> some View {
        switch field.kind {
        case .choice, .choices:
            chips(filter, field)
        case .number:
            TextField("Number", text: Binding { filter.wrappedValue.value?.number?.formatted(.number.grouping(.never)) ?? "" } set: { filter.wrappedValue.value = field.value(from: $0) })
                .keyboardType(.numbersAndPunctuation)
                .kitFieldLook()
        default:
            TextField("Words", text: Binding { filter.wrappedValue.value?.string ?? "" } set: { filter.wrappedValue.value = $0.isEmpty ? nil : .string($0) })
                .autocorrectionDisabled()
                .kitFieldLook()
        }
    }

    private func chips(_ filter: Binding<ItemFilter>, _ field: Field) -> some View {
        let ids = filter.wrappedValue.value?.array?.compactMap(\.string) ?? []
        return FlowRow(spacing: 12) {
            ForEach(field.choices) { choice in
                let isOn = ids.contains(choice.id)
                Button { filter.wrappedValue.value = .array((isOn ? ids.filter { $0 != choice.id } : ids + [choice.id]).map(JSONValue.string)) } label: {
                    HStack(spacing: 6) {
                        KitCheck(isOn: isOn)
                        ChoiceChip(choice: choice)
                    }
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 10))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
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
            // A point to spare: placed in the very width it asked for, rounded to pixels, it mustn't wrap once more than it was measured.
            if x > 0, x + size.width > width + 1 {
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
    var prompt = "Add an item, such as “Lab report fri #physics”"
    /// What goes with being added here, such as the column it's in.
    var extra: [String: JSONValue] = [:]
    var focusesAtOnce = false
    var onEnd: () -> Void = {}
    @State private var line = ""
    @State private var ignored: Set<String> = []
    @State private var isFocused = false

    var body: some View {
        let said = QuickAdd(line, for: database, ignoring: ignored)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    KitIcon("plus").foregroundStyle(Theme.inkThree)
                    LineField(text: $line, prompt: prompt, label: "Add an item", focusesAtOnce: focusesAtOnce) { lines in
                        add(lines.map { QuickAdd($0, for: database, ignoring: ignored) })
                    } onEnd: { onEnd() } onFocus: { isFocused = $0 }
                }
                .kitFieldLook(isFocused: isFocused)
                if !line.isEmpty { Button("Add") { add([said]) }.buttonStyle(.kit(.quiet)).transition(.opacity) }
            }
            if !said.parts.isEmpty {
                FlowRow(spacing: 8) {
                    ForEach(said.parts) { part in
                        Button { ignored.insert(part.words) } label: { RemovableChip(icon: database[part.field]?.kind?.symbol ?? "tag", title: part.title) }
                            .buttonStyle(KitBareStyle(radius: 10))
                            .accessibilityLabel("\(database[part.field]?.name ?? ""), \(part.title)")
                            .accessibilityHint("Keeps it in the name instead")
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: said.parts.count) { place.resized() }
    }

    private func add(_ said: [QuickAdd]) {
        place.add(said.filter { !$0.name.isEmpty || !$0.parts.isEmpty }, with: extra)
        (line, ignored) = ("", [])
    }
}

/// The add line on its own, over a button or a day.
struct AddPopover: View {
    let place: DatabasePlace
    let database: Database
    var title: String?
    var extra: [String: JSONValue] = [:]
    let onEnd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title { Text(title).kitText(.label, color: Theme.inkThree) }
            AddLine(place: place, database: database, prompt: "New item", extra: extra, focusesAtOnce: true, onEnd: onEnd)
        }
        .padding(14)
        .frame(width: 320)
        .presentationCompactAdaptation(.popover)
        .presentationBackground(Theme.card)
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
                        .background(Theme.paper)
                        .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
                }
        }
    }
}

/// What can be done to an item, wherever it's shown.
struct ItemMenu: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let database: Database
    /// What moving it to another column is called, if not the field's name.
    var moveTitle: String?
    /// In one of the kit's menus, and not the one that holding opens.
    var isKit = false

    var body: some View {
        Button("Open", kit: "rectangle.expand.vertical") { place.sheet = .item(item.id) }
        Button("Open as a page", kit: "doc.text") { place.openPage(item.id) }
        if let field = place.arrangement.columnField(in: database) { move(field) }
        Button("Duplicate", kit: "plus.square.on.square") { place.duplicate(item) }
        Divider()
        Button("Delete", kit: "trash", role: .destructive) { place.delete([item.id]) }
    }

    @ViewBuilder private func move(_ field: Field) -> some View {
        let title = moveTitle ?? field.name
        let chosen = Binding<String?> { field.choice(id: item[field.id]?.string)?.id } set: { place.set($0.map(JSONValue.string), field, of: item.id) }
        if isKit {
            let options: [String?] = field.choices.map { Optional($0.id) } + [nil]
            KitSubmenu("\(title)", icon: Field.Kind.choice.symbol) {
                ForEach(options, id: \.self) { option in
                    Toggle(isOn: Binding { chosen.wrappedValue == option } set: { _ in chosen.wrappedValue = option }) { Text(field.choice(id: option)?.name ?? "None") }
                }
            }
        } else {
            Menu {
                Picker(title, selection: chosen) {
                    ForEach(field.choices) { Text($0.name).tag(Optional($0.id)) }
                    Text("None").tag(String?.none)
                }
            } label: { Label(title, kit: Field.Kind.choice.symbol) }
        }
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
            FlowRow(spacing: 8) {
                Button(place.showsAll ? "Show fewer" : "Show \(count <= DatabasePlace.many ? "all \(count)" : "more")") { place.showsAll.toggle() }
                if count > DatabasePlace.many, place.showsAll { Button("Open all \(count)") { AppState.shared.actions.go(to: .database(place.id)) } }
            }
            .buttonStyle(.kit(.quiet))
        }
    }
}

struct NothingHere: View {
    let place: DatabasePlace
    let database: Database

    var body: some View {
        let isFiltered = !place.arrangement.activeFilters(in: database).isEmpty && place.databases.items(in: place.id).values.contains { !$0.isDeleted }
        Text(isFiltered ? "Nothing matches the filter" : "Nothing here yet").kitText(.body, color: Theme.inkThree).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
    var body: some View { Text(item.title).kitText(.button).padding(.horizontal, 12).padding(.vertical, 8).kitCard(radius: 10) }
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
                if isOver {
                    if fills {
                        Theme.ink.opacity(0.08).clipShape(.rect(cornerRadius: 10))
                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink, lineWidth: 2) }
                            .allowsHitTesting(false)
                    } else {
                        Theme.ink.frame(height: 2).allowsHitTesting(false)
                    }
                }
            }
            .dropDestination(for: DraggedItem.self) { items, _ in
                let ours = items.filter { $0.database == place.id }
                ours.forEach { drop($0.item) }
                return !ours.isEmpty
            } isTargeted: { isOver = $0 }
    }
}
