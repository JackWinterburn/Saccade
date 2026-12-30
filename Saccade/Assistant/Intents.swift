import AppIntents
import Foundation
import UIKit
import FormeModel

// What Shortcuts, Siri and Spotlight can do. They go through the same actions as AI apps, on any device, but it's the person
// themselves who is asking, so nothing is held back and there's nothing for them to go over afterwards.

@MainActor private func tools() async throws -> LibraryTools {
    let app = AppState.shared
    // The app may have been started only for this, or have been away while another device changed things.
    if !app.library.databases.isLoaded || UIApplication.shared.applicationState == .background { await app.library.reload() }
    return LibraryTools(library: app.library, openDocument: { app.document }, openNote: { app.open?.note.id })
}

struct DatabaseEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Database"
    static let defaultQuery = DatabaseQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", image: .init(systemName: "cylinder.split.1x2")) }

    struct DatabaseQuery: EntityStringQuery {
        @MainActor private func all() async throws -> [DatabaseEntity] { try await tools().library.databases.active.map { DatabaseEntity(id: $0.id, name: $0.title) } }
        func entities(for ids: [UUID]) async throws -> [DatabaseEntity] { try await all().filter { ids.contains($0.id) } }
        func entities(matching words: String) async throws -> [DatabaseEntity] { try await all().filter { $0.name.localizedStandardContains(words) } }
        func suggestedEntities() async throws -> [DatabaseEntity] { try await all() }
    }
}

/// Notes that can be written in from outside the app.
struct DocumentEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Document"
    static let defaultQuery = DocumentQuery()
    let id: UUID
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", image: .init(systemName: "text.alignleft")) }

    struct DocumentQuery: EntityStringQuery {
        @MainActor private func all() async throws -> [DocumentEntity] {
            try await tools().library.active.filter { $0.kind.isText && $0.database == nil }.sorted { $0.lastEdited > $1.lastEdited }.map { DocumentEntity(id: $0.id, name: $0.title) }
        }
        func entities(for ids: [UUID]) async throws -> [DocumentEntity] { try await all().filter { ids.contains($0.id) } }
        func entities(matching words: String) async throws -> [DocumentEntity] { try await all().filter { $0.name.localizedStandardContains(words) } }
        func suggestedEntities() async throws -> [DocumentEntity] { Array(try await all().prefix(30)) }
    }
}

struct AddToDatabaseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Database"
    static let description = IntentDescription("Adds an item to a database. Dates, choices and tags in what you write are understood, as they are in the app.")
    @Parameter(title: "Item", requestValueDialog: "What do you want to add?") var item: String
    @Parameter(title: "Database") var database: DatabaseEntity
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$item) to \(\.$database)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let tools = try await tools(), name = try tools.add(line: item, to: database.id)
        // The app can be put away again as soon as this is over.
        await tools.library.databases.flush()
        return .result(dialog: "Added \(name) to \(database.name).")
    }
}

struct NewDocumentIntent: AppIntent {
    static let title: LocalizedStringResource = "New Document"
    static let description = IntentDescription("Writes a new document. The text can be Markdown.")
    @Parameter(title: "Title") var name: String
    @Parameter(title: "Text", default: "", inputOptions: .init(multiline: true)) var text: String
    static var parameterSummary: some ParameterSummary { Summary("New document \(\.$name) saying \(\.$text)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<DocumentEntity> {
        let note = try await tools().library.createDocument(titled: name, Markdown.read(text), in: nil)
        return .result(value: DocumentEntity(id: note.id, name: note.title))
    }
}

struct AddToDocumentIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Document"
    static let description = IntentDescription("Adds text to the end of a document. The text can be Markdown.")
    @Parameter(title: "Text", inputOptions: .init(multiline: true), requestValueDialog: "What do you want to add?") var text: String
    @Parameter(title: "Document") var document: DocumentEntity
    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$text) to \(\.$document)") }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try await tools().edit(note: document.id.uuidString, [.init(action: .append, markdown: text)])
        return .result(dialog: "Added to \(document.name).")
    }
}

struct SearchNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Saccade"
    static let description = IntentDescription("Finds the documents that say something.")
    @Parameter(title: "Words", requestValueDialog: "What do you want to look for?") var words: String
    static var parameterSummary: some ParameterSummary { Summary("Search Saccade for \(\.$words)") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[DocumentEntity]> {
        .result(value: try await tools().library.search(words).filter { $0.kind.isText && $0.database == nil }.map { DocumentEntity(id: $0.id, name: $0.title) })
    }
}

struct SaccadeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddToDatabaseIntent(), phrases: ["Add to a database in \(.applicationName)", "Add to \(\.$database) in \(.applicationName)"], shortTitle: "Add to database", systemImageName: "cylinder.split.1x2")
        AppShortcut(intent: AddToDocumentIntent(), phrases: ["Add to a document in \(.applicationName)", "Add to \(\.$document) in \(.applicationName)"], shortTitle: "Add to document", systemImageName: "text.alignleft")
        AppShortcut(intent: SearchNotesIntent(), phrases: ["Search \(.applicationName)"], shortTitle: "Search", systemImageName: "magnifyingglass")
    }
}
