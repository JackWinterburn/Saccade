import Observation
import SwiftUI
import UIKit

/// How the app looks.
enum AppTheme: String, CaseIterable {
    case system, light, dark

    var label: String { rawValue.capitalized }

    var style: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

/// How notes look, which can differ from the app around them.
enum NoteTheme: String, CaseIterable {
    case app, light, dark

    var label: String { self == .app ? "Same as app" : rawValue.capitalized }

    func isDark(appIsDark: Bool) -> Bool { self == .app ? appIsDark : self == .dark }
}

/// The size of ordinary words in a document. The system's own text size setting is applied on top.
enum DocumentSize: Double, CaseIterable {
    case small = 15, standard = 17, large = 20

    var label: String {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        }
    }
}

enum NoteSort: String, CaseIterable {
    case edited, created, title

    var label: String {
        switch self {
        case .edited: "Last edited"
        case .created: "Date created"
        case .title: "Name"
        }
    }

    func sorted(_ notes: [Note]) -> [Note] {
        switch self {
        case .edited: notes.sorted { $0.lastEdited > $1.lastEdited }
        case .created: notes.sorted { $0.createdAt > $1.createdAt }
        case .title: notes.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.createdAt < $1.createdAt : order == .orderedAscending
        }
        }
    }
}

/// Choices about the app as a whole, kept on this device. What belongs to a tool, a reading mode or new paper is kept with
/// those (`ToolState`, `RSVPPlayer`, `Library.paper`), and Settings only shows it.
@MainActor @Observable
final class Preferences {
    var theme: AppTheme { didSet { defaults.set(theme.rawValue, forKey: "appTheme") } }
    /// Typed documents have no paper of their own, so this applies to all of them at once.
    var documentTheme: NoteTheme { didSet { defaults.set(documentTheme.rawValue, forKey: "documentTheme") } }
    var documentSize: DocumentSize { didSet { defaults.set(documentSize.rawValue, forKey: "documentSize") } }
    /// Whether documents list their headings beside them, unless one has a setting of its own.
    var floatingContents: Bool { didSet { defaults.set(floatingContents, forKey: "floatingContents") } }
    var sort: NoteSort { didSet { defaults.set(sort.rawValue, forKey: "noteSort") } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = defaults.string(forKey: "appTheme").flatMap(AppTheme.init) ?? .system
        documentTheme = defaults.string(forKey: "documentTheme").flatMap(NoteTheme.init) ?? .app
        documentSize = DocumentSize(rawValue: defaults.double(forKey: "documentSize")) ?? .standard
        floatingContents = defaults.object(forKey: "floatingContents") as? Bool ?? true
        sort = defaults.string(forKey: "noteSort").flatMap(NoteSort.init) ?? .edited
    }
}

/// Gives the window its theme. Set there and not in SwiftUI, so that sheets, menus and everything made with UIKit follow too.
struct WindowTheme: UIViewRepresentable {
    let theme: AppTheme

    final class Mark: UIView {
        var theme = AppTheme.system { didSet { apply() } }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() { if window?.overrideUserInterfaceStyle != theme.style { window?.overrideUserInterfaceStyle = theme.style } }
    }

    func makeUIView(context: Context) -> Mark {
        let mark = Mark()
        mark.isUserInteractionEnabled = false
        return mark
    }

    func updateUIView(_ mark: Mark, context: Context) { mark.theme = theme }
}
