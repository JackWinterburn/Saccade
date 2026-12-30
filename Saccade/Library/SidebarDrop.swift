import SwiftUI
import UniformTypeIdentifiers

/// Where in the sidebar something can be dropped.
enum DropTarget: Hashable {
    /// Beside the topmost folders.
    case top
    case place(Place)
}

extension Library {
    /// Whether dropping something would change anything.
    func canDrop(_ item: LibraryItem, on target: DropTarget) -> Bool {
        switch item {
        case .note(let id):
            guard let note = notes.first(where: { $0.id == id }), case .place(let place) = target else { return false }
            switch place {
            case .all, .graph: return false
            case .favourites: return !note.favourite
            case .unsorted: return tree[note.folder] != nil
            case .trash: return note.deletedAt == nil
            case .folder(let folder): return tree[folder] != nil && note.folder != folder
            case .database: return false
            }
        case .folder(let id):
            guard tree[id] != nil else { return false }
            let home = tree.path(to: id).dropLast().last?.id
            switch target {
            case .top, .place(.unsorted): return home != nil
            case .place(.folder(let folder)): return tree[folder] != nil && home != folder && canMove(folder: id, to: folder)
            case .place(.trash): return true
            case .place(.all), .place(.graph), .place(.favourites), .place(.database): return false
            }
        }
    }
}

/// Takes drops for the whole sidebar and works out which row they're over.
///
/// A list keeps drops from SwiftUI's own modifiers, on its rows and on itself, so this stands in as the delegate of the
/// collection view behind it. That also scrolls the list when something is held near its edge.
@MainActor @Observable
final class SidebarDrops: NSObject, UICollectionViewDropDelegate {
    /// What something being dragged would go into if it were let go now.
    private(set) var target: DropTarget?
    @ObservationIgnored var dragging: () -> LibraryItem? = { nil }
    @ObservationIgnored var canDrop: (LibraryItem, DropTarget) -> Bool = { _, _ in false }
    @ObservationIgnored var drop: (LibraryItem, DropTarget) -> Void = { _, _ in }
    @ObservationIgnored fileprivate let marks = NSHashTable<MarkView>.weakObjects()

    fileprivate final class MarkView: UIView {
        var target: DropTarget?
        weak var drops: SidebarDrops?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            drops?.attach(to: self)
        }
    }

    /// The list sets a delegate of its own whenever it likes, so this is checked again as anything is picked up.
    func attach() { if let mark = marks.allObjects.first(where: { $0.window != nil }) { attach(to: mark) } }

    fileprivate func attach(to mark: UIView) {
        var view = mark.superview
        while let next = view, !(next is UICollectionView) { view = next.superview }
        if let list = view as? UICollectionView, list.dropDelegate !== self { list.dropDelegate = self }
    }

    /// The row at a height in the list. Rows don't quite touch, so the nearest will do.
    private func row(at y: CGFloat, in list: UICollectionView) -> MarkView? {
        marks.allObjects.filter { $0.window != nil && $0.isDescendant(of: list) }
            .map { mark -> (MarkView, CGFloat) in
                let frame = mark.convert(mark.bounds, to: list)
                return (mark, max(frame.minY - y, y - frame.maxY, 0))
            }
            .min { $0.1 < $1.1 }.flatMap { $0.1 < 20 ? $0.0 : nil }
    }

    private func find(_ session: UIDropSession, in list: UICollectionView) -> MarkView? {
        guard let item = dragging(), let mark = row(at: session.location(in: list).y, in: list),
              let target = mark.target, canDrop(item, target) else { return nil }
        return mark
    }

    private func set(_ new: DropTarget?) { if target != new { target = new } }

    func collectionView(_ list: UICollectionView, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [LibraryItem.type.identifier])
    }

    func collectionView(_ list: UICollectionView, dropSessionDidUpdate session: UIDropSession, withDestinationIndexPath: IndexPath?) -> UICollectionViewDropProposal {
        set(find(session, in: list)?.target)
        return UICollectionViewDropProposal(operation: target == nil ? .cancel : .move, intent: .unspecified)
    }

    func collectionView(_ list: UICollectionView, dropSessionDidExit session: UIDropSession) { set(nil) }
    func collectionView(_ list: UICollectionView, dropSessionDidEnd session: UIDropSession) { set(nil) }

    func collectionView(_ list: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
        defer { set(nil) }
        guard let mark = find(coordinator.session, in: list), let found = mark.target else { return }
        let middle = mark.convert(CGPoint(x: min(mark.bounds.width, 60) / 2, y: mark.bounds.midY), to: list)
        // There can be several, as more can be added to a drag with another finger.
        for item in coordinator.items {
            coordinator.drop(item.dragItem, to: UIDragPreviewTarget(container: list, center: middle, transform: CGAffineTransform(scaleX: 0.1, y: 0.1)))
            _ = item.dragItem.itemProvider.loadTransferable(type: LibraryItem.self) { [weak self] result in
                guard case .success(let item) = result else { return }
                Task { @MainActor in
                    guard let self, self.canDrop(item, found) else { return }
                    withAnimation(.snappy(duration: 0.25)) { self.drop(item, found) }
                }
            }
        }
    }
}

/// Goes behind a row, to say where it is and what it stands for.
struct DropMark: UIViewRepresentable {
    let drops: SidebarDrops
    let target: DropTarget

    func makeUIView(context: Context) -> UIView {
        let view = SidebarDrops.MarkView()
        view.isUserInteractionEnabled = false
        view.drops = drops
        drops.marks.add(view)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { (view as? SidebarDrops.MarkView)?.target = target }
}

extension View {
    /// Lets a note or folder be picked up and dragged.
    func libraryDrag(_ item: LibraryItem, _ browser: LibraryBrowser) -> some View {
        onDrag {
            browser.dragging = item
            browser.drops.attach()
            let provider = NSItemProvider()
            provider.register(item)
            return provider
        }
    }
}
