import SwiftUI
import UIKit

/// Lets a scroll carry on in a note that opens under it.
///
/// The system picks what a wheel or trackpad scrolls when the scrolling starts, and holds to that until it pauses, which a
/// free-spinning wheel may not do for a long time. Someone who scrolls the library, clicks a note and goes on scrolling
/// would still be moving the library, out of sight, while the note stood still.
struct ScrollHandover: UIViewRepresentable {
    /// Whether what's on top is there to stay, and not still opening or closing.
    let isSettled: Bool

    func makeUIView(context: Context) -> Watcher { Watcher() }
    func updateUIView(_ view: Watcher, context: Context) { view.isSettled = isSettled }

    /// What should take a scroll at a point: the nearest thing under it that can move that way.
    static func scroller(at point: CGPoint, upright: Bool, in window: UIView) -> UIScrollView? {
        var view = window.hitTest(point, with: nil)
        while let next = view {
            if let scroll = next as? UIScrollView, scroll.isScrollEnabled, scroll.panGestureRecognizer.isEnabled, canMove(scroll, upright: upright) { return scroll }
            view = next.superview
        }
        return nil
    }

    private static func canMove(_ scroll: UIScrollView, upright: Bool) -> Bool {
        let inset = scroll.adjustedContentInset, size = scroll.contentSize
        return upright ? size.height + inset.top + inset.bottom > scroll.bounds.height + 1 : size.width + inset.left + inset.right > scroll.bounds.width + 1
    }

    static func move(_ scroll: UIScrollView, by distance: CGPoint) {
        let inset = scroll.adjustedContentInset, size = scroll.contentSize, start = scroll.contentOffset
        let target = CGPoint(x: min(max(start.x - distance.x, -inset.left), max(size.width + inset.right - scroll.bounds.width, -inset.left)),
                             y: min(max(start.y - distance.y, -inset.top), max(size.height + inset.bottom - scroll.bounds.height, -inset.top)))
        if target != start { scroll.contentOffset = target }
    }

    final class Watcher: UIView, UIGestureRecognizerDelegate {
        var isSettled = true
        /// Everything else the scroll under way goes to.
        private let receivers = NSHashTable<UIGestureRecognizer>.weakObjects()
        private lazy var pan: UIPanGestureRecognizer = {
            let pan = UIPanGestureRecognizer(target: self, action: #selector(scrolled))
            pan.allowedTouchTypes = [] // only wheels and trackpads
            pan.allowedScrollTypesMask = .all
            pan.cancelsTouchesInView = false
            pan.delegate = self
            return pan
        }()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pan.view?.removeGestureRecognizer(pan)
            window?.addGestureRecognizer(pan)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
            receivers.removeAllObjects()
            return true
        }

        // The system asks these about every recognizer that gets the same scroll, which is the only way to know what does.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            receivers.add(other)
            return false
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            receivers.add(other)
            return true
        }

        @objc private func scrolled() {
            guard let window else { return }
            let distance = pan.translation(in: window)
            pan.setTranslation(.zero, in: window)
            guard pan.state == .changed, isSettled, distance != .zero,
                  !receivers.allObjects.contains(where: { $0 is UIPanGestureRecognizer && ($0.state == .began || $0.state == .changed) }),
                  let next = ScrollHandover.scroller(at: pan.location(in: window), upright: abs(distance.y) >= abs(distance.x), in: window),
                  !receivers.contains(next.panGestureRecognizer) else { return }
            ScrollHandover.move(next, by: distance)
        }
    }
}
