import FormeModel
import SwiftUI

/// All of a database's fields: which there are, in which order, and which show in this place.
struct FieldsSheet: View {
    let place: DatabasePlace

    var body: some View {
        NavigationStack {
            List {
                if let database = place.database {
                    Section {
                        ForEach(database.shown) { field in
                            NavigationLink { FieldForm(place: place, id: field.id) } label: {
                                HStack {
                                    Label(field.name, systemImage: field.kind?.symbol ?? "questionmark")
                                    Spacer()
                                    if !field.isName {
                                        let isHidden = place.arrangement.hidden.contains(field.id)
                                        Button(isHidden ? "Show \(field.name)" : "Hide \(field.name)", systemImage: isHidden ? "eye.slash" : "eye") { place.arrangement.hidden.formSymmetricDifference([field.id]) }
                                            .labelStyle(.iconOnly)
                                            .buttonStyle(.borderless)
                                            .foregroundStyle(isHidden ? Theme.quiet : Theme.accent)
                                    }
                                }
                            }
                            .moveDisabled(field.isName)
                        }
                        .onMove { from, to in
                            let fields = database.shown
                            guard let from = from.first, to > 0 else { return }
                            place.change("Move Field") { $0.moveField(fields[from].id, before: to < fields.count ? fields[to].id : nil) }
                        }
                        Menu { AddFieldMenu(place: place) } label: { Label("Add a field", systemImage: "plus") }
                    } footer: { Text(place.isInline ? "Hiding a field only hides it in this document." : "Hiding a field only hides it on this screen.") }
                }
            }
            .navigationTitle("Fields")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { DoneButton() }
        }
        .presentationDetents([.medium, .large])
    }
}

/// One field: its name, what kind of thing it holds, and its choices.
struct FieldForm: View {
    let place: DatabasePlace
    let id: String
    @State private var name = ""
    @State private var newChoice = ""
    @FocusState private var isAdding: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let field = place.database?[id] {
                Section {
                    TextField("Name", text: $name).onSubmit(rename)
                    if !field.isName {
                        Picker("Kind", selection: Binding { field.kind ?? .text } set: { kind in place.change("Change Kind") { $0.changeKind(id, to: kind, title: place.title) } }) {
                            ForEach(Field.Kind.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                        .disabled(field.kind == nil)
                    }
                } footer: { if !field.isName { Text("Another kind keeps whatever can be read that way. Undo brings the rest back.") } }
                if field.kind?.hasChoices == true { choices(field) }
                if !field.isName {
                    Section { Button("Delete field", role: .destructive) { place.change("Delete Field") { $0.deleteField(id) }; dismiss() } }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(place.database?[id]?.name ?? "Field")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = place.database?[id]?.title ?? "" }
        .onDisappear(perform: rename)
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
            HStack {
                Image(systemName: "plus").foregroundStyle(Theme.accent)
                TextField("Add a choice", text: $newChoice).focused($isAdding).onSubmit {
                    let name = newChoice
                    newChoice = ""
                    guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
                    place.change("Add Choice") { _ = $0.choice(named: name, in: id) }
                    DispatchQueue.main.async { isAdding = true }
                }
            }
        } header: { Text("Choices") } footer: { if field.kind == .choice { Text("Items with a ticked choice count as done: they’re crossed off, and never late.") } }
    }
}

private struct ChoiceRow: View {
    let place: DatabasePlace
    let field: String
    let choice: Choice
    let canBeDone: Bool
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Colour", selection: Binding { choice.color } set: { color in edit { $0.colorName = color.rawValue } }) {
                    ForEach(BlockColor.allCases, id: \.self) { color in Label { Text(color.title) } icon: { Image(uiImage: Self.dot(color)) }.tag(color) }
                }
            } label: { Circle().fill(choice.color.tint).frame(width: 18, height: 18).frame(width: 30, height: 30).contentShape(.rect) }
                .accessibilityLabel("Colour of \(choice.name)")
                .accessibilityValue(choice.color.title)
            TextField("Name", text: $name)
                .focused($isFocused)
                .onSubmit(rename)
                .onChange(of: isFocused) { _, isFocused in if !isFocused { rename() } }
                .onChange(of: choice.name, initial: true) { _, new in if !isFocused { name = new } }
            if canBeDone {
                Button { edit { $0.isDone = $0.isDone == true ? nil : true } } label: { Image(systemName: choice.isDone == true ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(choice.isDone == true ? Theme.accent : Theme.quiet) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(choice.name) counts as done")
                    .accessibilityAddTraits(choice.isDone == true ? .isSelected : [])
            }
            Button { edit("Delete Choice") { $0.deleted = true } } label: { Image(systemName: "minus.circle").foregroundStyle(Theme.quiet) }.buttonStyle(.borderless).accessibilityLabel("Delete \(choice.name)")
        }
    }

    private func edit(_ what: String = "Change Choice", _ change: (inout Choice) -> Void) { place.change(what) { $0.editChoice(choice.id, in: field, change) } }

    private func rename() {
        let new = name.trimmingCharacters(in: .whitespaces)
        if new.isEmpty { name = choice.name } else if new != choice.name { edit("Rename Choice") { $0.name = new } }
    }

    /// Menus show pictures in one colour unless they're told not to.
    private static func dot(_ color: BlockColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { context in
            UIColor(color.tint).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 1, y: 1, width: 14, height: 14))
        }.withRenderingMode(.alwaysOriginal)
    }
}
