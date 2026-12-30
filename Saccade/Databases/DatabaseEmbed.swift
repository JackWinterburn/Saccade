import Forme
import FormeModel
import SwiftUI
import UIKit

/// The databases that one open document shows.
@MainActor
final class DocumentDatabases {
    /// One place in the document.
    private final class Shown {
        let place: DatabasePlace
        let host: UIHostingController<AnyView>
        var measured: (width: CGFloat, height: CGFloat)?

        init(_ place: DatabasePlace) {
            self.place = place
            host = UIHostingController(rootView: AnyView(InlineDatabase(place: place).tint(Theme.ink)))
            host.view.backgroundColor = .clear
            // The document sees to the keyboard and the edges of the screen.
            host.safeAreaRegions = []
        }
    }

    let library: Library
    weak var editor: BlockEditor?
    private var shown: [UUID: Shown] = [:]
    private var stale: Set<UUID> = []
    private let watcher = UUID()

    init(_ library: Library) {
        self.library = library
        library.databases.watch(watcher) { [weak self] id in
            guard let self else { return }
            for (block, shown) in shown where shown.place.id == id { resized(block) }
        }
    }

    /// Stops keeping up, once the document is closed.
    func stop() { library.databases.stopWatching(watcher) }

    private func show(_ block: Block) -> Shown? {
        guard let database = block.databaseID else { return nil }
        if let known = shown[block.id], known.place.id == database {
            let chosen = block.props["view"] == nil ? nil : block.arrangement
            if known.place.chosen != chosen { known.place.chosen = chosen }
            return known
        }
        let id = block.id, place = DatabasePlace(database, in: library, isInline: true, chosen: block.props["view"] == nil ? nil : block.arrangement)
        place.keep = { [weak self] view in self?.editor?.change(id, name: "Change View") { $0.arrangement = view } }
        place.recordUndo = { [weak self] name, undo, redo in self?.editor?.recordUndo(name, undo: undo, redo: redo) }
        place.resized = { [weak self] in self?.resized(id) }
        let new = Shown(place)
        shown[id] = new
        return new
    }

    /// Measures it again, once whatever is changing has changed.
    private func resized(_ block: UUID) {
        shown[block]?.measured = nil
        guard stale.insert(block).inserted, stale.count == 1 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let blocks = stale
            stale = []
            editor?.remeasure(blocks)
        }
    }

    func height(_ block: Block, width: CGFloat) -> CGFloat {
        guard width > 0, let shown = show(block) else { return 60 }
        if let known = shown.measured, known.width == width { return known.height }
        if shown.place.width != width { shown.place.width = width }
        let height = max(shown.host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up), 60)
        // A resize asked for by measuring it is what has just been measured.
        shown.measured = (width, height)
        return height
    }

    func view(_ block: Block) -> UIView { show(block).map { HeldView($0.host) } ?? UIView() }
    func update(_ block: Block) { _ = show(block) }
}

/// Holds one of the app's own screens in a document, and makes it part of the screens around it, which is what lets it open sheets.
final class HeldView: UIView {
    private let host: UIViewController

    init(_ host: UIViewController) {
        self.host = host
        super.init(frame: .zero)
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// When a field is done, the system hands the caret to the first thing around it that would take it, which would be the
    /// document. The next thing typed isn't meant for that, so this offers first and then takes nothing.
    override var canBecomeFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { false }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Another view of the same place may have taken it.
        guard host.view.superview === self else { return }
        guard window != nil else {
            host.willMove(toParent: nil)
            host.removeFromParent()
            return
        }
        guard let parent = sequence(first: superview as UIResponder?, next: { $0?.next }).lazy.compactMap({ $0 as? UIViewController }).first, host.parent !== parent else { return }
        host.removeFromParent()
        parent.addChild(host)
        host.didMove(toParent: parent)
    }
}

struct DatabaseEmbed: BlockEmbed {
    let databases: DocumentDatabases

    var isInteractive: Bool { true }
    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat { databases.height(block, width: width) }
    func makeView(_ block: Block, editor: BlockEditor) -> UIView { databases.view(block) }
    func update(_ view: UIView, _ block: Block, editor: BlockEditor) { databases.update(block) }
    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) { PrintedDatabase(library: databases.library).draw(block, in: rect, theme: theme, image: image) }
}

/// A database among a document's words: its name, the ways to show it, and the items.
private struct InlineDatabase: View {
    let place: DatabasePlace

    var body: some View {
        if let database = place.database, !database.isDeleted {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    title(database)
                    Spacer(minLength: 4)
                    LayoutPicker(place: place)
                    FilterButton(place: place)
                    more
                }
                DatabaseContents(place: place)
            }
            // Its own height, whatever it has been given, and a word if that isn't what was measured.
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: { _ in place.resized() }
            .modifier(DatabaseSheets(place: place))
        } else {
            missing
        }
    }

    private func title(_ database: Database) -> some View {
        Button { AppState.shared.actions.go(to: .database(place.id)) } label: {
            HStack(spacing: 8) {
                KitIcon(Place.database(place.id).symbol)
                Text(database.title).kitText(.section).lineLimit(2).multilineTextAlignment(.leading)
            }
            .foregroundStyle(Theme.ink)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityHint("Opens the database")
    }

    private var more: some View {
        KitMenu {
            Button("Open database", kit: "arrow.up.right") { AppState.shared.actions.go(to: .database(place.id)) }
            Button("Fields…", kit: "slider.horizontal.3") { place.sheet = .fields }
        } label: { KitIconFace(icon: "ellipsis") }
        .buttonStyle(KitBareStyle(radius: 12))
        .accessibilityLabel("More")
    }

    private var missing: some View {
        HStack(spacing: 10) {
            KitIcon(Place.database(place.id).symbol)
            if let database = place.database {
                Text("“\(database.title)” has been deleted").frame(maxWidth: .infinity, alignment: .leading)
                Button("Put it back") { place.change("Restore Database") { $0.setDeleted(false) } }.buttonStyle(.kit())
            } else {
                Text(place.databases.isLoaded ? "This database isn’t here. It may still be on its way from another device." : "Loading…").frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .kitText(.description, color: Theme.inkTwo)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .background(Theme.well, in: .rect(cornerRadius: 12))
    }
}
