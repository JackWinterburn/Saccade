import SwiftUI
import UniformTypeIdentifiers

struct SyncSheet: View {
    let library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Notes are stored", value: library.usesChosenFolder ? "In your sync folder" : "On this device only")
                    if library.usesChosenFolder {
                        LabeledContent("Folder", value: library.folderName)
                    }
                }
                Section {
                    Button(library.usesChosenFolder ? "Choose a different folder" : "Choose a sync folder") { picking = true }
                    if library.usesChosenFolder { Button("Stop syncing on this device") { run { await library.useThisDevice() } } }
                } footer: {
                    Text("Pick iCloud Drive on each of your devices. Your notes are copied into a Saccade folder there and stay in step. Originals are left where they are.")
                }
                if working { ProgressView("Copying notes") }
            }
            .disabled(working)
            .navigationTitle("Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { run { await library.useFolder(url) } }
            }
            .libraryErrors(library)
        }
    }

    private func run(_ work: @escaping () async -> Void) {
        working = true
        Task {
            await work()
            working = false
        }
    }
}
