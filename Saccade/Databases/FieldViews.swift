import Forme
import FormeModel
import SwiftUI

extension BlockColor {
    var tint: Color { Color(BlockTheme().color(self)) }
}

struct ChoiceChip: View {
    let choice: Choice

    var body: some View {
        Text(choice.name)
            .font(.subheadline)
            .lineLimit(1)
            .foregroundStyle(choice.color == .gray ? Theme.ink : choice.color.tint)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(choice.color.tint.opacity(0.16), in: .capsule)
    }
}

/// A field's value as it's read, and nothing if there isn't one.
struct FieldText: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let field: Field

    var body: some View {
        switch field.kind {
        case .choice, .choices:
            HStack(spacing: 4) { ForEach(item[field.id].choiceIDs.compactMap(field.choice(id:))) { ChoiceChip(choice: $0) } }
        case .date:
            let isLate = !place.isDone(item) && item[field.id]?.string.flatMap(DateStamp.init).map { $0.dateOnly.stored < DateStamp(Date.now).stored } == true
            Text(place.text(item, field)).foregroundStyle(isLate ? Color.red : Theme.ink).lineLimit(1)
                .accessibilityLabel(isLate ? "Late, \(place.text(item, field))" : place.text(item, field))
        case .tick: if item[field.id]?.bool == true { Image(systemName: "checkmark.square.fill").foregroundStyle(Theme.accent).accessibilityLabel(field.name) }
        case .link: Text(Self.short(place.text(item, field))).foregroundStyle(Theme.accent).lineLimit(1).truncationMode(.middle)
        case .note: Text(place.text(item, field)).foregroundStyle(Theme.accent).lineLimit(1)
        case .text, .number, nil: Text(place.text(item, field)).lineLimit(1)
        }
    }

    /// An address without what they all start with.
    static func short(_ address: String) -> String { address.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: "") }
}

/// A field's value that can be changed where it is. Words are typed in place, and everything else is chosen.
struct FieldCell: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let field: Field
    /// Shown when there's no value, where it isn't obvious that there could be one.
    var prompt = ""
    @State private var isPicking = false

    private var cell: DatabasePlace.Cell { .init(item: item.id, field: field.id) }
    private var isBlank: Bool { item[field.id].isBlank }

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .contentShape(.rect)
            .accessibilityElement(children: place.editing == cell ? .contain : .combine)
            .accessibilityLabel(field.name)
            .accessibilityValue(isBlank ? "Empty" : place.text(item, field))
    }

    @ViewBuilder private var content: some View {
        switch field.kind {
        case .tick:
            let isOn = item[field.id]?.bool == true
            Button { place.set(isOn ? nil : .bool(true), field, of: item.id) } label: {
                Image(systemName: isOn ? "checkmark.square.fill" : "square").font(.title3).foregroundStyle(isOn ? Theme.accent : Theme.quiet).fill()
            }
            .buttonStyle(.plain)
        case .choice, .choices:
            button { isPicking = true }.popover(isPresented: $isPicking) { ChoicePicker(place: place, item: item.id, field: field).presentationCompactAdaptation(.sheet) }
        case .date:
            button { isPicking = true }.popover(isPresented: $isPicking) { DayPicker(place: place, item: item.id, field: field).presentationCompactAdaptation(.sheet) }
        case .note:
            button { place.sheet = .note(item: item.id, field: field.id) }
                .contextMenu {
                    if let note = item[field.id]?.string.flatMap(UUID.init), place.title(note) != nil {
                        Button("Open", systemImage: "arrow.up.right") { AppState.shared.actions.follow(NoteLink(note: note)) }
                        Button("Take out", systemImage: "xmark") { place.set(nil, field, of: item.id) }
                    }
                }
        case .text, .number, .link:
            if place.editing == cell { WordsField(place: place, item: item, field: field) } else {
                HStack(spacing: 4) {
                    button { place.editing = cell }
                    if field.kind == .link, let url = item[field.id]?.string.flatMap(URL.init), ["http", "https"].contains(url.scheme?.lowercased()) {
                        Link(destination: url) { Image(systemName: "arrow.up.right.square").frame(width: 28, height: 28).contentShape(.rect) }.accessibilityLabel("Open \(field.name)")
                    }
                }
            }
        case nil: FieldText(place: place, item: item, field: field).foregroundStyle(Theme.quiet)
        }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group { if isBlank { Text(prompt).foregroundStyle(Theme.quiet) } else { FieldText(place: place, item: item, field: field) } }.fill()
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    /// Takes taps anywhere in the cell, and not only on what's in it.
    func fill() -> some View { frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(.rect) }
}

/// Where words are typed. It's there only while they are.
struct WordsField: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let field: Field
    @State private var words = ""
    @State private var isDone = false
    @FocusState private var hasFocus: Bool

    var body: some View {
        TextField(field.name, text: $words, prompt: Text(verbatim: ""))
            .textFieldStyle(.plain)
            .focused($hasFocus)
            .keyboardType(field.kind == .number ? .numbersAndPunctuation : field.kind == .link ? .URL : .default)
            .textInputAutocapitalization(field.kind == .link ? .never : .sentences)
            .autocorrectionDisabled(field.kind == .link)
            .submitLabel(.done)
            .onAppear {
                words = item[field.id]?.string ?? place.text(item, field)
                // Once it's in the window.
                DispatchQueue.main.async { hasFocus = true }
            }
            .onSubmit { finish(then: nil) }
            .onKeyPress(.escape) { isDone = true; place.editing = nil; return .handled }
            .onKeyPress(.tab, phases: .down) { press in finish(then: press.modifiers.contains(.shift) ? -1 : 1); return .handled }
            .onChange(of: hasFocus) { before, now in if before, !now { finish(then: nil) } }
            .onDisappear { save() }
    }

    private func save() {
        guard !isDone else { return }
        isDone = true
        place.set(words: words, field, of: item.id)
    }

    /// Saves, and goes on to the next cell with words, or the one before.
    private func finish(then step: Int?) {
        guard !isDone else { return }
        save()
        var next: DatabasePlace.Cell?
        if let step, let database = place.database {
            let fields = place.arrangement.fields(of: database).filter { [.text, .number, .link].contains($0.kind) }
            if let index = fields.firstIndex(where: { $0.id == field.id }), fields.indices.contains(index + step) { next = .init(item: item.id, field: fields[index + step].id) }
        }
        if place.editing == .init(item: item.id, field: field.id) { place.editing = next }
    }
}

// MARK: - Choosing

/// Chooses one or several, or makes a new one by typing its name.
struct ChoicePicker: View {
    let place: DatabasePlace
    let item: UUID
    let field: Field
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // As it is now, and not as it was when this opened.
        let field = place.database?[field.id] ?? field, chosen = place.item(item)?[field.id].choiceIDs ?? []
        let found = field.choices.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
        VStack(spacing: 0) {
            TextField(field.choices.isEmpty ? "Name a choice" : "Find or add", text: $query)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onSubmit { if let first = found.first(where: { $0.name.isSame(as: typed) }) ?? (typed.isEmpty ? nil : found.first) { toggle(first.id, field) } else { create(field) } }
                .padding(.horizontal, 14)
                .frame(height: 46)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(found) { choice in
                        let isOn = chosen.contains(choice.id)
                        Button { toggle(choice.id, field) } label: {
                            HStack {
                                ChoiceChip(choice: choice)
                                Spacer()
                                if isOn { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: 40)
                            .contentShape(.rect)
                        }
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                    if !typed.isEmpty, field.choice(named: typed) == nil {
                        Button { create(field) } label: { Label("Add “\(typed)”", systemImage: "plus").pickerRow() }.foregroundStyle(Theme.accent)
                    }
                    if typed.isEmpty {
                        if !chosen.isEmpty, field.kind == .choice { Button { place.set(nil, field, of: item); dismiss() } label: { Label("Clear", systemImage: "xmark").pickerRow() }.foregroundStyle(Theme.quiet) }
                        Button { dismiss(); DispatchQueue.main.async { place.sheet = .field(field.id) } } label: { Label("Edit choices…", systemImage: "slider.horizontal.3").pickerRow() }.foregroundStyle(Theme.quiet)
                    }
                }
                .buttonStyle(.plain)
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 320)
        }
        .frame(minWidth: 240)
        .presentationDetents([.medium])
    }

    private func toggle(_ choice: String, _ field: Field) {
        if field.kind == .choice {
            place.set(.string(choice), field, of: item)
            dismiss()
        } else {
            var ids = place.item(item)?[field.id].choiceIDs.filter { field.choice(id: $0) != nil } ?? []
            if ids.contains(choice) { ids.removeAll { $0 == choice } } else { ids.append(choice) }
            place.set(.array(ids.map(JSONValue.string)), field, of: item)
            query = ""
        }
    }

    private func create(_ field: Field) {
        guard !typed.isEmpty else { return dismiss() }
        let name = typed
        place.change("Change \(field.name)") { draft in
            guard let id = draft.choice(named: name, in: field.id) else { return }
            let others = field.kind == .choices ? draft.items[item]?[field.id].choiceIDs ?? [] : []
            draft.set(field.kind == .choices ? .array((others + [id]).map(JSONValue.string)) : .string(id), field.id, of: item)
        }
        query = ""
        if field.kind == .choice { dismiss() }
    }
}

private extension View {
    func pickerRow() -> some View { frame(maxWidth: .infinity, minHeight: 40, alignment: .leading).padding(.horizontal, 14).contentShape(.rect) }
}

struct DayPicker: View {
    let place: DatabasePlace
    let item: UUID
    let field: Field
    @Environment(\.dismiss) private var dismiss

    private var stamp: DateStamp? { place.item(item)?[field.id]?.string.flatMap(DateStamp.init) }

    var body: some View {
        let today = DateStamp(Date.now), hasTime = stamp?.minutes != nil
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                quick("Today", today)
                quick("Tomorrow", today.adding(days: 1))
                quick("Next week", today.startOfWeek.adding(days: 7))
            }
            DatePicker(field.name, selection: Binding { (stamp ?? today).date() } set: { save(DateStamp($0, hasTime: hasTime)) }, displayedComponents: hasTime ? [.date, .hourAndMinute] : .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                // Its own size, so it isn't squeezed as the popover opens.
                .frame(width: 300)
            HStack {
                Toggle("Time", isOn: Binding { hasTime } set: { save(DateStamp((stamp ?? today).date(), hasTime: $0)) }).fixedSize().disabled(stamp == nil)
                Spacer()
                Button("Clear", role: .destructive) { place.set(nil, field, of: item); dismiss() }.disabled(stamp == nil)
            }
            .padding(.horizontal, 4)
        }
        .font(.subheadline)
        .padding(14)
        .frame(width: 328)
        .presentationDetents([.large])
    }

    private func save(_ new: DateStamp) { place.set(.string(new.stored), field, of: item) }

    private func quick(_ title: LocalizedStringKey, _ day: DateStamp) -> some View {
        Button(title) {
            // Another day at the same time.
            save(DateStamp(year: day.year, month: day.month, day: day.day, minutes: stamp?.minutes) ?? day)
            dismiss()
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}
