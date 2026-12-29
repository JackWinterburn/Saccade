import Testing
import UIKit
@testable import Saccade

@MainActor struct ScrollTests {
    private func scroll(_ content: CGSize) -> UIScrollView {
        let view = UIScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        view.contentInsetAdjustmentBehavior = .never
        view.contentSize = content
        return view
    }

    /// The library is still there under an open note, and a row of buttons can scroll sideways over it.
    @Test func whatIsOnTopTakesTheScroll() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let library = scroll(CGSize(width: 300, height: 2000)), note = scroll(CGSize(width: 300, height: 2000))
        let buttons = scroll(CGSize(width: 900, height: 50))
        buttons.frame.size.height = 50
        window.addSubview(library)
        window.addSubview(note)
        note.addSubview(buttons)
        window.isHidden = false
        let point = CGPoint(x: 100, y: 20)
        #expect(ScrollHandover.scroller(at: point, upright: true, in: window) === note)
        #expect(ScrollHandover.scroller(at: point, upright: false, in: window) === buttons)
        note.isHidden = true
        #expect(ScrollHandover.scroller(at: point, upright: true, in: window) === library)
    }

    @Test func scrollingStopsAtTheEnds() {
        let view = scroll(CGSize(width: 300, height: 1000))
        view.contentInset = UIEdgeInsets(top: 100, left: 0, bottom: 50, right: 0)
        view.contentOffset = .zero
        ScrollHandover.move(view, by: CGPoint(x: 0, y: -200))
        #expect(view.contentOffset.y == 200)
        ScrollHandover.move(view, by: CGPoint(x: 0, y: -5000))
        #expect(view.contentOffset.y == 650)
        ScrollHandover.move(view, by: CGPoint(x: 0, y: 5000))
        #expect(view.contentOffset.y == -100)
    }
}
