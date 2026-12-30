import CoreGraphics
import Foundation

/// Works out where notes go: linked ones near each other, and all of them apart.
///
/// The same graph always comes out the same. Notes that have a place keep it, so the map someone knows doesn't move when a note
/// is added to it.
enum GraphLayout {
    /// How far apart linked notes would like to be, which leaves room for a name under each.
    static let gap: CGFloat = 130
    /// The least there is between any two.
    static let least: CGFloat = 72

    static func places(for graph: NoteGraph, keeping known: [UUID: CGPoint] = [:]) -> [UUID: CGPoint] {
        // The most linked are in the middle to begin with, and those with no links around the outside.
        let ids = graph.nodes.map(\.id).sorted { (-graph.count(of: $0), $0.uuidString) < (-graph.count(of: $1), $1.uuidString) }
        let index = Dictionary(ids.enumerated().map { ($1, $0) }) { first, _ in first }
        let near = ids.map { graph.linked(to: $0).compactMap { index[$0] } }
        let isNew = ids.map { known[$0] == nil }
        guard isNew.contains(true) else { return Dictionary(ids.map { ($0, known[$0] ?? .zero) }) { first, _ in first } }

        let settled = ids.compactMap { known[$0] }
        let middle = settled.isEmpty ? .zero : settled.reduce(CGPoint.zero) { $0 + $1 } * (1 / CGFloat(settled.count))
        let edge = settled.map { ($0 - middle).length }.max() ?? 0
        var at = ids.map { known[$0] ?? middle }
        var placed = isNew.map { !$0 }, outside = 0
        for i in ids.indices where isNew[i] {
            let angle = CGFloat(i) * 2.399963, beside = near[i].filter { placed[$0] && !settled.isEmpty }
            if beside.isEmpty {
                outside += 1
                let far = settled.isEmpty ? gap * 0.7 * CGFloat(outside).squareRoot() : edge + gap * (1 + CGFloat(outside).squareRoot() * 0.3)
                at[i] = middle + CGPoint(x: cos(angle), y: sin(angle)) * far
            } else {
                at[i] = beside.reduce(CGPoint.zero) { $0 + at[$1] } * (1 / CGFloat(beside.count)) + CGPoint(x: cos(angle), y: sin(angle)) * gap * 0.8
            }
            placed[i] = true
        }

        let rounds = 240
        for round in 0..<rounds {
            // Smaller and smaller steps, so that it comes to rest.
            let step = gap * 0.5 * (1 - CGFloat(round) / CGFloat(rounds)) + 1
            var push = [CGPoint](repeating: .zero, count: ids.count)
            pairs(at, within: gap * 2.5) { i, j, away, distance in
                let force = away * (gap * gap / (distance * distance))
                push[i] = push[i] + force
                push[j] = push[j] - force
            }
            for i in ids.indices {
                for j in near[i] where j > i {
                    let away = at[i] - at[j], force = away * (away.length / gap)
                    push[i] = push[i] - force
                    push[j] = push[j] + force
                }
                // Keeps what isn't linked to the rest from drifting off.
                push[i] = push[i] - (at[i] - middle) * 0.06
            }
            for i in ids.indices where isNew[i] {
                let length = push[i].length
                if length > 0.01 { at[i] = at[i] + push[i] * (min(length, step) / length) }
            }
        }
        // Many links can pull notes on top of each other. In a place that's full, even the last few may have to give way.
        for _ in 0..<60 {
            var moved = false
            var push = [CGPoint](repeating: .zero, count: ids.count)
            pairs(at, within: least) { i, j, away, distance in
                guard isNew[i] || isNew[j] else { return }
                moved = true
                let short = away * ((least - distance + 1) / distance)
                let share: (CGFloat, CGFloat) = isNew[i] && isNew[j] ? (0.5, 0.5) : isNew[i] ? (1, 0) : (0, 1)
                push[i] = push[i] + short * share.0
                push[j] = push[j] - short * share.1
            }
            guard moved else { break }
            for i in ids.indices { at[i] = at[i] + push[i] }
        }
        return Dictionary(zip(ids, at)) { first, _ in first }
    }

    /// Goes through every two that are close, by way of a grid, as going through every two there are takes too long in a large library.
    private static func pairs(_ at: [CGPoint], within reach: CGFloat, _ body: (Int, Int, _ away: CGPoint, _ distance: CGFloat) -> Void) {
        struct Cell: Hashable { let x: Int, y: Int }
        func cell(_ point: CGPoint) -> Cell { Cell(x: Int((point.x / reach).rounded(.down)), y: Int((point.y / reach).rounded(.down))) }
        var cells: [Cell: [Int]] = [:]
        for i in at.indices { cells[cell(at[i]), default: []].append(i) }
        // In order, or adding up would come out a little different each time.
        for i in at.indices {
            let home = cell(at[i])
            for x in -1...1 {
                for y in -1...1 {
                    for j in cells[Cell(x: home.x + x, y: home.y + y)] ?? [] where j > i {
                        var away = at[i] - at[j]
                        // On the very same spot, any way will do as long as it's always the same.
                        if away.length < 0.5 { away = CGPoint(x: cos(CGFloat(j)), y: sin(CGFloat(j))) }
                        let distance = away.length
                        if distance < reach { body(i, j, away, distance) }
                    }
                }
            }
        }
    }
}
