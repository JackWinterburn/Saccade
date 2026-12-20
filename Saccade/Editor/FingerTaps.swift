import CoreGraphics
import Foundation

/// Tells a quick tap of two or three fingers from a hand that is only resting on the page.
///
/// UIKit's own recogniser counts every touch, so a palm left on the screen spoils each tap until it lifts. Here a touch
/// counts only if it lands after the Pencil has left the page, is as small as a fingertip, and is brief and still.
struct FingerTaps {
    private struct Finger { var start: CGPoint, landed: TimeInterval }

    /// How long a finger may stay down, how far apart in time they may land, and how far they may slide.
    static let longest = 0.6, spread = 0.3, slide: CGFloat = 24
    /// Wider than this, in points, is the side of a hand.
    static let widest: CGFloat = 70

    private var fingers: [ObjectIdentifier: Finger] = [:]
    private var tapped: [Finger] = []
    private var isSpoiled = false
    private var pencilIsDown = false

    /// A tap in progress may still be completed by waiting, once a touch beside it has proved to be a resting hand.
    var isUndecided: Bool { !tapped.isEmpty && !isSpoiled }

    /// Whatever is on the page as the Pencil comes down is the hand holding it.
    mutating func pencilLanded() {
        pencilIsDown = true
        (fingers, tapped, isSpoiled) = ([:], [], false)
    }

    mutating func pencilLifted() { pencilIsDown = false }

    mutating func landed(_ id: ObjectIdentifier, at point: CGPoint, radius: CGFloat, time: TimeInterval) {
        guard !pencilIsDown, radius < Self.widest else { return }
        fingers[id] = Finger(start: point, landed: time)
    }

    mutating func moved(_ id: ObjectIdentifier, to point: CGPoint, radius: CGFloat, time: TimeInterval) {
        guard let finger = fingers[id] else { return }
        if radius >= Self.widest || time - finger.landed > Self.longest {
            fingers[id] = nil
        } else if hypot(point.x - finger.start.x, point.y - finger.start.y) > Self.slide {
            // Scrolling or pinching, so none of the others are tapping either.
            isSpoiled = true
        }
    }

    /// How many fingers tapped, once the last of them is up.
    mutating func lifted(_ id: ObjectIdentifier, time: TimeInterval) -> Int? {
        if let finger = fingers.removeValue(forKey: id), time - finger.landed <= Self.longest { tapped.append(finger) }
        return result(time: time)
    }

    mutating func cancelled(_ id: ObjectIdentifier, time: TimeInterval) -> Int? {
        fingers[id] = nil
        return result(time: time)
    }

    mutating func result(time: TimeInterval) -> Int? {
        fingers = fingers.filter { time - $0.value.landed <= Self.longest }
        guard fingers.isEmpty else { return nil }
        defer { (tapped, isSpoiled) = ([], false) }
        let times = tapped.map(\.landed)
        guard !isSpoiled, let first = times.min(), let last = times.max(), last - first <= Self.spread else { return nil }
        return tapped.count
    }
}
