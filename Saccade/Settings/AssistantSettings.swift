import SwiftUI
import UIKit

/// Who else may use the library, how to let them in, and what they've done.
struct AssistantSettings: View {
    @Bindable var assistant: Assistant
    let library: Library
    @State private var copied: String?
    @State private var asksForNewKey = false
    @State private var problem: String?

    var body: some View {
        KitForm {
            KitSection(footer: "AI apps on this Mac, such as Claude Code, can then search your notes, add to them and keep your databases up to date. Only apps with your key get in, and nothing outside this Mac can. What an app reads is sent to whichever AI it uses.") {
                Toggle("Let AI apps use Saccade", isOn: $assistant.access.isOn)
                if assistant.access.isOn { statusRow }
            }
            if assistant.access.isOn {
                connect
                allowed
            }
            if !assistant.history.changes.isEmpty { changes }
        }
        .toggleStyle(.kit)
        .animation(.kitOpen, value: assistant.access.isOn)
        .kitDialog("Make a new key?", isPresented: $asksForNewKey) {
            Button("Make a new key", role: .destructive) { assistant.newKey() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Apps you’ve already connected will stop working until you give them the new one.") }
        .kitDialog("That couldn’t be undone", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { Text(problem ?? "") }
    }

    private var statusRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Status").kitText(.body)
            status
        }
    }

    @ViewBuilder private var status: some View {
        switch assistant.state {
        case .on:
            HStack(spacing: 8) {
                KitIcon("checkmark.circle.fill").foregroundStyle(Theme.done)
                Text("Ready").kitText(.body)
            }
        case .failed(let why):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                KitIcon("exclamationmark.triangle").foregroundStyle(Theme.red)
                Text(why).kitText(.body, color: Theme.red)
            }
            Button("Try again") { assistant.update() }.buttonStyle(.kit())
        case .off, .starting: Text("Starting").kitText(.body, color: Theme.inkThree)
        }
    }

    // MARK: Connecting

    private var connect: some View {
        KitSection("Connect an app", footer: "Paste the command into Terminal, or the settings into any app that connects to MCP servers over HTTP. Both have your key in them, so don’t share them. Saccade has to be open for it to work.") {
            copy("Copy command for Claude Code", assistant.command)
            copy("Copy settings for other apps", assistant.configuration)
            Button("Make a new key", role: .destructive) { asksForNewKey = true }.buttonStyle(.kit())
        }
    }

    private func copy(_ title: String, _ text: String) -> some View {
        Button(copied == title ? "Copied" : title, kit: copied == title ? "checkmark" : "doc.on.doc") {
            UIPasteboard.general.string = text
            copied = title
            Task { try? await Task.sleep(for: .seconds(2)); if copied == title { copied = nil } }
        }
        .buttonStyle(.kit())
    }

    // MARK: What's allowed

    private var allowed: some View {
        KitSection("What they can do", footer: LocalizedStringKey(allowedFooter)) {
            Toggle("Make changes", isOn: $assistant.access.canChange)
            Toggle("Use databases", isOn: $assistant.access.seesDatabases)
            Toggle("See all notes", isOn: $assistant.access.seesAllNotes)
            if !assistant.access.seesAllNotes {
                if library.tree.isEmpty { Text("You have no folders yet, so no notes can be seen.").kitText(.body, color: Theme.inkThree) }
                ForEach(library.tree.rows()) { row in folder(row) }
            }
        }
    }

    private var allowedFooter: String {
        (assistant.access.seesAllNotes ? "" : "Choosing a folder includes the folders in it. ") + "Nothing is ever deleted for good. Notes and items go to Recently deleted."
    }

    private func folder(_ row: FolderTree.Row) -> some View {
        // One inside a chosen folder comes with it.
        let isIncluded = library.tree.path(to: row.id).dropLast().contains { assistant.access.folders.contains($0.id) }
        return Toggle(isOn: Binding { isIncluded || assistant.access.folders.contains(row.id) } set: { if $0 { assistant.access.folders.insert(row.id) } else { assistant.access.folders.remove(row.id) } }) {
            Label(row.folder.name, kit: "folder").padding(.leading, CGFloat(row.depth) * 18)
        }
        .disabled(isIncluded)
    }

    // MARK: What they've done

    private var changes: some View {
        KitSection("Recent changes", footer: "Undoing leaves alone anything you’ve changed since. Changes in this list can’t be undone from here once it’s cleared.") {
            ForEach(assistant.history.changes.prefix(50)) { change in row(change) }
            Button("Clear this list") { assistant.history.clear() }.buttonStyle(.kit())
        }
    }

    private func row(_ change: AssistantChange) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(change.summary).strikethrough(change.state == .undone).kitText(.body)
                Text("\(change.by), \(change.at.formatted(.relative(presentation: .named)))\(change.state == .undone ? ", undone" : "")").kitText(.detail, color: Theme.inkThree)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if change.state != .undone {
                Button("Undo") { Task { do { try await assistant.undo(change) } catch { problem = error.localizedDescription } } }
                    .buttonStyle(.kit(.quiet))
                    .accessibilityLabel("Undo \(change.summary)")
            }
        }
    }
}

/// Says that an AI app has changed what's on screen, until someone says what they think of it.
struct AssistantNotice: View {
    let assistant: Assistant
    let changes: [AssistantChange]
    @State private var problem: String?
    @Environment(\.dynamicTypeSize) private var textSize

    /// - Parameter id: A note or a database.
    init(_ assistant: Assistant, of id: UUID) {
        self.assistant = assistant
        changes = assistant.history.new.filter { $0.target == id }
    }

    var body: some View {
        if let last = changes.first {
            notice(last)
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .frame(minHeight: 56)
                .kitFloating(radius: 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityElement(children: .contain)
                .kitDialog("That couldn’t be undone", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { Text(problem ?? "") }
        }
    }

    private func notice(_ last: AssistantChange) -> some View {
        // One under another for very large text, or the words are squeezed out by the buttons.
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            KitIcon("sparkles").foregroundStyle(Theme.ink)
            Text(changes.count == 1 ? "\(last.by): \(last.summary)" : "\(last.by) made \(changes.count) changes here")
                .kitText(.body)
                .lineLimit(textSize.isAccessibilitySize ? nil : 2)
            Button("Undo", action: undo).buttonStyle(.kit(.quiet)).accessibilityLabel(changes.count == 1 ? "Undo the change" : "Undo the changes")
            Button("Keep") { assistant.keep(changes) }.buttonStyle(.kit())
        }
    }

    private func undo() {
        Task {
            // The latest first, as each was made on top of the one before.
            do { for change in changes { try await assistant.undo(change) } } catch { problem = error.localizedDescription }
        }
    }
}
