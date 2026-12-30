import Forme
import FormeModel
import SwiftUI

extension BlockColor {
    var tint: Color { Color(BlockTheme().color(self)) }
}

/// A choice as a tag. The dot has its colour and the words are ink.
struct ChoiceChip: View {
    let choice: Choice

    var body: some View { KitTag(choice.name, color: choice.color.tint).lineLimit(1) }
}

/// A field's value as it's read, and nothing if there isn't one.
struct FieldText: View {
    let place: DatabasePlace
    let item: DatabaseItem
    let field: Field

    var body: some View {
        switch field.kind {
        case .choice, .choices:
            // Onto another line rather than squeezed to dots.
            FlowRow(spacing: 4) { ForEach(item[field.id].choiceIDs.compactMap(field.choice(id:))) { ChoiceChip(choice: $0) } }
        case .date:
            let isLate = !place.isDone(item) && item[field.id]?.string.flatMap(DateStamp.init).map { $0.dateOnly.stored < DateStamp(Date.now).stored } == true
            // Said by a sign as well as by VoiceOver, as red is kept for other things.
            HStack(spacing: 4) {
                if isLate { KitIcon("exclamationmark.triangle", size: 15) }
                Text(place.text(item, field)).lineLimit(1)
            }
            .foregroundStyle(Theme.ink)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isLate ? "Late, \(place.text(item, field))" : place.text(item, field))
        case .tick:
            if item[field.id]?.bool == true {
                HStack { KitIcon("checkmark.square.fill") }.accessibilityElement(children: .ignore).accessibilityLabel(field.name)
            }
        case .link: Text(Self.short(place.text(item, field))).underline().lineLimit(1).truncationMode(.middle)
        case .note: Text(place.text(item, field)).underline().lineLimit(1)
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
    /// Kept clear above and below words and tags, so that those on two lines don't touch a row's lines. One line still fits in 44.
    var inset: CGFloat = 0
    @State private var isPicking = false

    private var cell: DatabasePlace.Cell { .init(item: item.id, field: field.id) }
    private var isBlank: Bool { item[field.id].isBlank }

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
            .accessibilityElement(children: place.editing == cell ? .contain : .combine)
            .accessibilityLabel(field.name)
            .accessibilityValue(isBlank ? "Empty" : place.text(item, field))
    }

    @ViewBuilder private var content: some View {
        switch field.kind {
        case .tick:
            let isOn = item[field.id]?.bool == true
            Button { place.set(isOn ? nil : .bool(true), field, of: item.id) } label: { KitCheck(isOn: isOn).fill() }
                .buttonStyle(KitBareStyle(radius: 8))
                .accessibilityLabel(field.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
        case .choice, .choices:
            button { isPicking = true }.popover(isPresented: $isPicking) { ChoicePicker(place: place, item: item.id, field: field).presentationCompactAdaptation(.sheet).presentationBackground(Theme.card) }
        case .date:
            button { isPicking = true }.popover(isPresented: $isPicking) { DayPicker(place: place, item: item.id, field: field).presentationCompactAdaptation(.sheet).presentationBackground(Theme.card) }
        case .note:
            button { place.sheet = .note(item: item.id, field: field.id) }
                .contextMenu {
                    if let note = item[field.id]?.string.flatMap(UUID.init), place.title(note) != nil {
                        Button("Open", kit: "arrow.up.right") { AppState.shared.actions.follow(NoteLink(note: note)) }
                        Button("Take out", kit: "xmark") { place.set(nil, field, of: item.id) }
                    }
                }
        case .text, .number, .link:
            if place.editing == cell { WordsField(place: place, item: item, field: field) } else {
                HStack(spacing: 4) {
                    button { place.editing = cell }
                    if field.kind == .link, let url = item[field.id]?.string.flatMap(URL.init), ["http", "https"].contains(url.scheme?.lowercased()) {
                        Link(destination: url) { KitIcon("arrow.up.right.square").foregroundStyle(Theme.ink).frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("Open \(field.name)")
                    }
                }
            }
        case nil: FieldText(place: place, item: item, field: field).foregroundStyle(Theme.inkThree)
        }
    }

    private func button(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group { if isBlank { Text(prompt).foregroundStyle(Theme.inkThree) } else { FieldText(place: place, item: item, field: field) } }.padding(.vertical, inset).fill()
        }
        .buttonStyle(KitBareStyle(radius: 8))
    }
}

private extension View {
    /// Takes taps anywhere in the cell, and not only on what's in it.
    func fill() -> some View { frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect) }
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
    @State private var isTyping = false

    private var typed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // As it is now, and not as it was when this opened.
        let field = place.database?[field.id] ?? field, chosen = place.item(item)?[field.id].choiceIDs ?? []
        let found = field.choices.filter { typed.isEmpty || $0.name.localizedCaseInsensitiveContains(typed) }
        VStack(spacing: 0) {
            line(field)
            Theme.hairline.frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(found) { choice in row(choice, field, isOn: chosen.contains(choice.id)) }
                    others(field, hasChosen: !chosen.isEmpty)
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 320)
        }
        .frame(minWidth: 260)
        .background(Theme.card)
        .presentationDetents([.medium])
    }

    private func line(_ field: Field) -> some View {
        LineField(text: $query, prompt: field.choices.isEmpty ? "Name a choice" : "Find or add", corrects: false) { names in
            for name in names {
                let known = field.choice(named: name) ?? field.choices.first { $0.name.localizedCaseInsensitiveContains(name) }
                if let known { toggle(known.id, field) } else { create(name, field) }
            }
        } onDone: { dismiss() } onFocus: { isTyping = $0 }
            .kitFieldLook(isFocused: isTyping)
            .padding(12)
    }

    private func row(_ choice: Choice, _ field: Field, isOn: Bool) -> some View {
        Button { toggle(choice.id, field) } label: {
            HStack {
                ChoiceChip(choice: choice)
                Spacer()
                if isOn { KitIcon("checkmark").foregroundStyle(Theme.ink) }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    @ViewBuilder private func others(_ field: Field, hasChosen: Bool) -> some View {
        if !typed.isEmpty, field.choice(named: typed) == nil {
            action("Add “\(typed)”", icon: "plus") { create(typed, field) }
        }
        if typed.isEmpty {
            if hasChosen, field.kind == .choice { action("Clear", icon: "xmark") { place.set(nil, field, of: item); dismiss() } }
            action("Edit choices…", icon: "slider.horizontal.3") { dismiss(); DispatchQueue.main.async { place.sheet = .field(field.id) } }
        }
    }

    private func action(_ title: LocalizedStringKey, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 12) {
                KitIcon(icon)
                Text(title).multilineTextAlignment(.leading)
            }
            .kitText(.body)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 14)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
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

    private func create(_ name: String, _ field: Field) {
        place.change("Change \(field.name)") { draft in
            guard let id = draft.choice(named: name, in: field.id) else { return }
            let others = field.kind == .choices ? draft.items[item]?[field.id].choiceIDs ?? [] : []
            draft.set(field.kind == .choices ? .array((others + [id]).map(JSONValue.string)) : .string(id), field.id, of: item)
        }
        query = ""
        if field.kind == .choice { dismiss() }
    }
}

struct DayPicker: View {
    let place: DatabasePlace
    let item: UUID
    let field: Field
    @Environment(\.dismiss) private var dismiss

    private var stamp: DateStamp? { place.item(item)?[field.id]?.string.flatMap(DateStamp.init) }

    var body: some View {
        // As tall as what's in it, and scrolling only where the screen can't hold that.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .background(Theme.card)
        .presentationDetents([.large])
    }

    private var content: some View {
        let today = DateStamp(Date.now), hasTime = stamp?.minutes != nil
        return VStack(spacing: 10) {
            FlowRow(spacing: 8) {
                quick("Today", today)
                quick("Tomorrow", today.adding(days: 1))
                quick("Next week", today.startOfWeek.adding(days: 7))
            }
            DatePicker(field.name, selection: Binding { (stamp ?? today).date() } set: { save(DateStamp($0, hasTime: hasTime)) }, displayedComponents: hasTime ? [.date, .hourAndMinute] : .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(Theme.ink)
                // Its own size, so it isn't squeezed as the popover opens.
                .frame(width: 300)
            Toggle("Time", isOn: Binding { hasTime } set: { save(DateStamp((stamp ?? today).date(), hasTime: $0)) })
                .toggleStyle(.kit)
                .disabled(stamp == nil)
            Button("Clear") { place.set(nil, field, of: item); dismiss() }
                .buttonStyle(.kit(.quiet))
                .disabled(stamp == nil)
        }
        .font(.kit(.body))
        .padding(10)
        // Room for the three days on one line.
        .frame(width: 368)
    }

    private func save(_ new: DateStamp) { place.set(.string(new.stored), field, of: item) }

    private func quick(_ title: LocalizedStringKey, _ day: DateStamp) -> some View {
        Button(title) {
            // Another day at the same time.
            save(DateStamp(year: day.year, month: day.month, day: day.day, minutes: stamp?.minutes) ?? day)
            dismiss()
        }
        .buttonStyle(.kit())
    }
}
