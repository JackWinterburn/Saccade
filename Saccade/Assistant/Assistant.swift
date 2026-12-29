import Foundation
import Observation

/// Lets AI apps on this Mac use the library, once it's been turned on.
@MainActor @Observable
final class Assistant {
    static let port: UInt16 = 7352

    var access: AssistantAccess {
        didSet {
            guard access != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(access), forKey: "assistantAccess")
            if access.isOn != oldValue.isOn { update() }
        }
    }
    private(set) var key: String
    private(set) var state = AssistantServer.State.off
    let history: AssistantHistory
    /// Closes the note on screen, and waits until it's saved.
    @ObservationIgnored var putAway: () async -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var server: AssistantServer?
    @ObservationIgnored private let makeTools: (_ access: AssistantAccess, _ by: String, _ history: AssistantHistory) -> LibraryTools

    init(defaults: UserDefaults = .standard, history: AssistantHistory, tools: @escaping (_ access: AssistantAccess, _ by: String, _ history: AssistantHistory) -> LibraryTools) {
        (self.defaults, self.history, makeTools) = (defaults, history, tools)
        access = defaults.data(forKey: "assistantAccess").flatMap { try? JSONDecoder().decode(AssistantAccess.self, from: $0) } ?? AssistantAccess()
        key = defaults.string(forKey: "assistantKey") ?? ""
    }

    var address: String { "http://127.0.0.1:\(Self.port)/mcp" }
    /// What to type in Terminal to add it to Claude Code.
    var command: String { "claude mcp add --transport http saccade \(address) --header \"Authorization: Bearer \(key)\"" }
    /// What most other apps want in their settings.
    var configuration: String {
        """
        {
          "mcpServers": {
            "saccade": {
              "type": "http",
              "url": "\(address)",
              "headers": { "Authorization": "Bearer \(key)" }
            }
          }
        }
        """
    }

    func tools(by name: String = "You") -> LibraryTools { makeTools(access, name, history) }

    /// Starts or stops answering, as the settings say.
    func update() {
        #if targetEnvironment(macCatalyst)
        server?.stop()
        server = nil
        state = .off
        guard access.isOn else { return }
        if key.isEmpty { changeKey() }
        let server = AssistantServer(key: key) { [weak self] name in
            // Asked each time, so that a change in Settings counts from then on.
            self?.tools(by: name) ?? LibraryTools(library: Library(), access: AssistantAccess(canChange: false, seesDatabases: false, seesAllNotes: false))
        }
        server.onChange = { [weak self, weak server] state in if let self, let server, server === self.server { self.state = state } }
        self.server = server
        server.start(port: Self.port)
        #endif
    }

    /// Every app that has the old one is shut out.
    func newKey() {
        changeKey()
        update()
    }

    private func changeKey() {
        key = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        defaults.set(key, forKey: "assistantKey")
    }

    // MARK: Going over changes

    func keep(_ changes: [AssistantChange]) { history.mark(changes.map(\.id), .kept) }
    func undo(_ change: AssistantChange) async throws {
        // Undoing a new note takes it away, so it can't stay on screen.
        if case .note(let what) = change.what, what.isNew, tools().openNote() == what.note { await putAway() }
        try await tools().undo(change)
    }
}
