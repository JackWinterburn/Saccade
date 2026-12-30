import FormeModel
import SwiftUI

/// All of a database's fields: which there are, in which order, and which show in this place.
struct FieldsSheet: View {
    let place: DatabasePlace
    /// The field being edited, in place of the list.
    @State private var open: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let open {
                FieldForm(place: place, id: open, back: { self.open = nil })
            } else {
                KitSheet("Fields", done: ("Done", true, { dismiss() })) { list }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var list: some View {
        List {
            if let database = place.database {
                Section {
                    ForEach(database.shown) { field in row(field).moveDisabled(field.isName) }
                        .onMove { from, to in
                            let fields = database.shown
                            guard let from = from.first, to > 0 else { return }
                            place.change("Move Field") { $0.moveField(fields[from].id, before: to < fields.count ? fields[to].id : nil) }
                        }
                    adder
                } footer: { Text(place.isInline ? "Hiding a field only hides it in this document." : "Hiding a field only hides it on this screen.").kitText(.detail, color: Theme.inkThree) }
                .listRowBackground(Theme.card)
                .listRowSeparatorTint(Theme.hairline)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func row(_ field: Field) -> some View {
        HStack(spacing: 8) {
            Button { open = field.id } label: {
                HStack(spacing: 12) {
                    KitIcon(field.kind?.symbol ?? "questionmark")
                    Text(field.name).kitText(.body)
                    Spacer(minLength: 0)
                    KitIcon("chevron.right", size: 17).foregroundStyle(Theme.inkThree)
                }
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            if !field.isName {
                let isHidden = place.arrangement.hidden.contains(field.id)
                KitIconButton(isHidden ? "Show \(field.name)" : "Hide \(field.name)", isHidden ? "eye.slash" : "eye") { place.arrangement.hidden.formSymmetricDifference([field.id]) }
            }
        }
    }

    private var adder: some View {
        KitMenu { AddFieldMenu(place: place) } label: {
            HStack(spacing: 12) {
                KitIcon("plus")
                Text("Add a field")
            }
            .kitText(.body)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
    }
}

/// One field: its name, what kind of thing it holds, and its choices.
struct FieldForm: View {
    let place: DatabasePlace
    let id: String
    /// Back to all the fields, when it was opened from them.
    var back: (() -> Void)?
    @State private var name = ""
    @State private var newChoice = ""
    @State private var isAdding = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        KitSheet(place.database?[id]?.name ?? "Field", done: ("Done", true, { dismiss() })) {
            VStack(alignment: .leading, spacing: 0) {
                if let back {
                    Button("Fields", kit: "chevron.left") { back() }.buttonStyle(.kit(.quiet)).padding(.horizontal, 8)
                }
                list
            }
        }
        .onAppear { name = place.database?[id]?.title ?? "" }
        .onDisappear(perform: rename)
    }

    private var list: some View {
        List {
            if let field = place.database?[id] {
                general(field)
                if field.kind?.hasChoices == true { choices(field) }
                if !field.isName { deletion }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private func general(_ field: Field) -> some View {
        Section {
            KitField("Name", text: $name).onSubmit(rename)
            if !field.isName {
                KitChoice("Kind", selection: kind(field), options: Field.Kind.allCases, name: { $0.title })
                    .disabled(field.kind == nil)
            }
        } footer: { if !field.isName { Text("Another kind keeps whatever can be read that way. Undo brings the rest back.").kitText(.detail, color: Theme.inkThree) } }
        .listRowBackground(Theme.card)
        .listRowSeparatorTint(Theme.hairline)
    }

    private func kind(_ field: Field) -> Binding<Field.Kind> {
        Binding { field.kind ?? .text } set: { kind in place.change("Change Kind") { $0.changeKind(id, to: kind, title: place.title) } }
    }

    private var deletion: some View {
        Section {
            // Drawn here, as the kit's buttons have no quiet one with red words.
            Button(role: .destructive) {
                place.change("Delete Field") { $0.deleteField(id) }
                if let back { back() } else { dismiss() }
            } label: {
                HStack(spacing: 12) {
                    KitIcon("trash")
                    Text("Delete field")
                }
                .kitText(.button, color: Theme.red)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
        }
        .listRowBackground(Theme.card)
    }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespaces)
        guard let field = place.database?[id], !new.isEmpty, new != field.title else { return }
        place.change("Rename Field") { $0.renameField(id, to: new) }
    }

    private func choices(_ field: Field) -> some View {
        Section {
            ForEach(field.choices) { choice in ChoiceRow(place: place, field: id, choice: choice, canBeDone: field.kind == .choice) }
                .onMove { from, to in
                    let choices = field.choices
                    guard let from = from.first else { return }
                    place.change("Move Choice") { $0.moveChoice(choices[from].id, in: id, before: to < choices.count ? choices[to].id : nil) }
                }
                .onDelete { at in
                    let choices = field.choices
                    place.change("Delete Choice") { draft in for index in at { draft.editChoice(choices[index].id, in: id) { $0.deleted = true } } }
                }
            HStack(spacing: 8) {
                KitIcon("plus").foregroundStyle(Theme.inkThree)
                LineField(text: $newChoice, prompt: "Add a choice") { names in
                    place.change("Add Choice") { draft in for name in names { _ = draft.choice(named: name, in: id) } }
                } onFocus: { isAdding = $0 }
            }
            .kitFieldLook(isFocused: isAdding)
        } header: {
            Text("Choices").kitText(.label, color: Theme.inkThree).textCase(nil)
        } footer: {
            if field.kind == .choice { Text("Items with a ticked choice count as done: they’re crossed off, and never late.").kitText(.detail, color: Theme.inkThree) }
        }
        .listRowBackground(Theme.card)
        .listRowSeparatorTint(Theme.hairline)
    }
}

private struct ChoiceRow: View {
    let place: DatabasePlace
    let field: String
    let choice: Choice
    let canBeDone: Bool
    @State private var name = ""
    @State private var picksColour = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            colour
            TextField("Name", text: $name)
                .focused($isFocused)
                .onSubmit(rename)
                .onChange(of: isFocused) { _, isFocused in if !isFocused { rename() } }
                .onChange(of: choice.name, initial: true) { _, new in if !isFocused { name = new } }
                .kitFieldLook(isFocused: isFocused)
            if canBeDone { tick }
            KitIconButton("Delete \(choice.name)", "minus.circle") { edit("Delete Choice") { $0.deleted = true } }
        }
    }

    private var colour: some View {
        Button { picksColour = true } label: {
            Circle().fill(choice.color.tint).frame(width: 18, height: 18).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel("Colour of \(choice.name)")
        .accessibilityValue(choice.color.title)
        .popover(isPresented: $picksColour) {
            KitColorDots(selection: chosenColour, options: Array(BlockColor.allCases), color: { $0.tint }, name: { $0.title })
                .padding(16)
                .presentationCompactAdaptation(.popover)
                .presentationBackground(Theme.card)
        }
    }

    private var chosenColour: Binding<BlockColor?> {
        Binding { choice.color } set: { new in
            guard let new else { return }
            edit { $0.colorName = new.rawValue }
            picksColour = false
        }
    }

    private var tick: some View {
        Button { edit { $0.isDone = $0.isDone == true ? nil : true } } label: { KitCheck(isOn: choice.isDone == true).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(KitBareStyle(radius: 12))
            .help("Counts as done")
            .accessibilityLabel("\(choice.name) counts as done")
            .accessibilityAddTraits(choice.isDone == true ? .isSelected : [])
    }

    private func edit(_ what: String = "Change Choice", _ change: (inout Choice) -> Void) { place.change(what) { $0.editChoice(choice.id, in: field, change) } }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespaces)
        if new.isEmpty { name = choice.name } else if new != choice.name { edit("Rename Choice") { $0.name = new } }
    }
}
