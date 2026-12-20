import PencilKit
import Testing
@testable import Saccade

/// The same strokes every run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func ring(_ count: Int, _ radius: CGFloat, turn: CGFloat = -.pi / 2, stretch: CGFloat = 1) -> [CGPoint] {
    (0...count).map {
        let angle = CGFloat($0) / CGFloat(count) * 2 * .pi + turn
        return CGPoint(x: 300 + cos(angle) * radius * stretch, y: 300 + sin(angle) * radius)
    }
}

/// A hand drawing along a line: it wanders, rounds its corners and shakes a little.
private func hand(_ line: [CGPoint], seed: UInt64) -> [CGPoint] {
    var dice = Dice(state: seed)
    let dense = zip(line, line.dropFirst()).flatMap { a, b -> [CGPoint] in
        let steps = max(Int(a.distance(to: b) / 3), 1)
        return (0..<steps).map { a + (b - a) * (CGFloat($0) / CGFloat(steps)) }
    } + [line[line.count - 1]]
    let length = zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    let waves = (0..<3).map { _ in (CGFloat.random(in: 0...6, using: &dice), CGFloat.random(in: 0...6, using: &dice)) }
    return dense.enumerated().map { index, point in
        let t = CGFloat(index) / CGFloat(dense.count) * 2 * .pi
        var wander = CGPoint.zero
        for (number, wave) in waves.enumerated() {
            let pace = CGFloat(number) * 1.3 + 0.8
            wander = wander + CGPoint(x: sin(t * pace + wave.0), y: cos(t * pace + wave.1)) / pace
        }
        return point + wander * (length * 0.003) + CGPoint(x: .random(in: -0.3...0.3, using: &dice), y: .random(in: -0.3...0.3, using: &dice))
    }
}

struct ShapeRecognizerTests {
    private static let shapes: [(String, [CGPoint])] = [
        ("Line", [CGPoint(x: 100, y: 100), CGPoint(x: 280, y: 190)]),
        ("Circle", ring(60, 80)),
        ("Oval", ring(60, 60, stretch: 2)),
        ("Triangle", ring(3, 100)),
        ("Square", ring(4, 100, turn: .pi / 4)),
        ("Rectangle", [CGPoint(x: 100, y: 100), CGPoint(x: 340, y: 100), CGPoint(x: 340, y: 210), CGPoint(x: 100, y: 210), CGPoint(x: 100, y: 100)]),
        ("Pentagon", ring(5, 100)),
        ("Hexagon", ring(6, 120, turn: 0)),
        ("Star", [0, 2, 4, 1, 3, 0].map { ring(5, 110)[$0] }),
        ("Arrow", [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 100), CGPoint(x: 278, y: 84), CGPoint(x: 300, y: 100), CGPoint(x: 278, y: 116)]),
    ]

    @Test(arguments: shapes) func roughShapesAreRecognised(name: String, line: [CGPoint]) {
        let found = (1...40).map { ShapeRecognizer.recognize(hand(line, seed: $0))?.name }
        let right = found.count { $0 == name }
        #expect(right >= 34, "\(name): \(right) of 40, otherwise \(Set(found.filter { $0 != name }))")
    }

    @Test func handwritingIsLeftAlone() {
        let words: [[CGPoint]] = [
            // An S, a zigzag, a figure of eight, joined-up loops, an L and an N.
            (0...40).map { CGPoint(x: 300 + sin(CGFloat($0) / 40 * 6.28) * 30, y: 300 + CGFloat($0) * 2.5) },
            [CGPoint(x: 0, y: 0), CGPoint(x: 30, y: 60), CGPoint(x: 60, y: 0), CGPoint(x: 90, y: 60), CGPoint(x: 120, y: 0)],
            (0...60).map { let t = CGFloat($0) / 60 * 6.28; return CGPoint(x: 300 + sin(2 * t) * 25, y: 300 + cos(t) * 50) },
            (0...120).map { let t = CGFloat($0) / 120 * 18; return CGPoint(x: 300 + t * 6 + cos(t) * 15, y: 300 + sin(t) * 20) },
            [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 80), CGPoint(x: 50, y: 80)],
            [CGPoint(x: 0, y: 80), CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 80), CGPoint(x: 50, y: 0)],
        ]
        for (index, word) in words.enumerated() {
            for seed in 1...30 { #expect(ShapeRecognizer.recognize(hand(word, seed: UInt64(seed))) == nil, "pattern \(index), seed \(seed)") }
        }
    }

    @Test func nearlyLevelLinesAreLevelled() throws {
        let line = try #require(ShapeRecognizer.recognize([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 1), CGPoint(x: 200, y: 3)]))
        #expect(line.kind == .line)
        #expect(abs(line.points[0].y - line.points[1].y) < 0.01)
    }

    @Test func aVHasAPoint() throws {
        let tip = try #require(ShapeRecognizer.arrowhead(hand([CGPoint(x: 80, y: 80), CGPoint(x: 100, y: 100), CGPoint(x: 80, y: 120)], seed: 3)))
        #expect(tip.distance(to: CGPoint(x: 100, y: 100)) < 5)
        #expect(ShapeRecognizer.arrowhead([CGPoint(x: 0, y: 0), CGPoint(x: 50, y: 0), CGPoint(x: 100, y: 0)]) == nil)
    }
}

struct ShapeSnapTests {
    private let square = ShapeGeometry(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)])

    @Test func aRoofLandsOnBothCorners() {
        let roof = ShapeGeometry(kind: .polygon, points: [CGPoint(x: 5, y: -6), CGPoint(x: 52, y: -70), CGPoint(x: 112, y: -5)])
        let fit = ShapeSnap.fit(roof, to: square.anchors, reach: 12)
        #expect(fit.joints.count == 2)
        #expect(fit.geometry.points[0].distance(to: CGPoint(x: 0, y: 0)) < 0.01)
        #expect(fit.geometry.points[2].distance(to: CGPoint(x: 100, y: 0)) < 0.01)
    }

    @Test func nothingMovesWhenNothingIsNear() {
        let far = ShapeGeometry(kind: .line, points: [CGPoint(x: 300, y: 300), CGPoint(x: 400, y: 300)])
        let fit = ShapeSnap.fit(far, to: square.anchors, reach: 12)
        #expect(fit.geometry == far)
        #expect(fit.joints.isEmpty)
    }

    @Test func eachEndOfALineFindsItsOwnAnchor() {
        let line = ShapeGeometry(kind: .line, points: [CGPoint(x: 103, y: 48), CGPoint(x: 197, y: 4)])
        let fit = ShapeSnap.fit(line, to: square.anchors + [CGPoint(x: 200, y: 0)], reach: 12)
        #expect(fit.geometry.points == [CGPoint(x: 100, y: 50), CGPoint(x: 200, y: 0)])
    }

    @Test func attachedLinesFollowACorner() {
        let line = ShapeGeometry(kind: .line, points: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200)])
        let result = ShapeSnap.reshape([square, line], shape: 0, handle: 2, to: CGPoint(x: 150, y: 120))
        #expect(result[1].points[0].distance(to: CGPoint(x: 150, y: 120)) < 0.01)
        #expect(result[1].points[1] == CGPoint(x: 200, y: 200))
    }

    @Test func aHandleThatSnapsArrivesExactly() {
        // Close enough to square or round that a free drag would tidy it up and miss.
        let corner = CGPoint(x: 104, y: 100)
        #expect(square.moving(handle: 2, to: corner, exactly: true).handles[2].distance(to: corner) < 0.01)
        #expect(square.moving(handle: 2, to: corner).name == "Square")

        let circle = ShapeGeometry(kind: .ellipse, points: [CGPoint(x: 50, y: 50), CGPoint(x: 100, y: 50), CGPoint(x: 50, y: 100)])
        let edge = CGPoint(x: 130, y: 60), pulled = circle.moving(handle: 0, to: edge, exactly: true)
        #expect(pulled.handles[0].distance(to: edge) < 0.01)
        #expect(pulled.handles[2].distance(to: circle.handles[2]) < 0.01)
    }

    @Test(arguments: 0..<4) func pullingOneSideOfAnOvalLeavesTheOther(handle: Int) {
        let oval = ShapeGeometry(kind: .ellipse, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 0, y: 40)])
        let target = oval.handles[handle] * 1.5, result = oval.moving(handle: handle, to: target)
        #expect(result.handles[handle].distance(to: target) < 0.01)
        #expect(result.handles[(handle + 2) % 4].distance(to: oval.handles[(handle + 2) % 4]) < 0.01)
    }
}

@MainActor struct ShapeInkTests {
    private let style = ShapeStyle(PKInkingTool(.pen, color: .black, width: 3))
    private let square = ShapeGeometry(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)])
    private let line = ShapeGeometry(kind: .line, points: [CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100)])

    @Test func aShapeIsFoundAgainAfterItsInkIsMovedAndSaved() throws {
        let record = Shape(id: 812_345_678_901, geometry: square), stroke = style.stroke(square, id: record.id)
        let drawing = PKDrawing(strokes: [stroke]).transformed(using: CGAffineTransform(translationX: 30, y: 40))
        let found = PlacedShape.find(in: try PKDrawing(data: drawing.dataRepresentation()).strokes, records: [record])
        #expect(found.count == 1)
        #expect(try #require(found.first).geometry.points[0].distance(to: CGPoint(x: 30, y: 40)) < 0.01)
    }

    @Test func inkStaysOnTheLine() {
        let path = style.stroke(square, id: 1).path
        for point in path.interpolatedPoints(by: .distance(2)) { #expect(square.distance(to: point.location) < 0.1) }
        let circle = ShapeGeometry(kind: .ellipse, points: [.zero, CGPoint(x: 80, y: 0), CGPoint(x: 0, y: 80)])
        for point in style.stroke(circle, id: 2).path.interpolatedPoints(by: .distance(2)) { #expect(abs(point.location.length - 80) < 0.2) }
    }

    @Test func aPieceCarriedAwayLeavesTheGroup() {
        let group = UUID(), records = [Shape(id: 1, geometry: square, group: group), Shape(id: 2, geometry: line, group: group)]
        var strokes = [style.stroke(square, id: 1), style.stroke(line, id: 2)]
        #expect(PlacedShape.joined(to: 1, in: PlacedShape.find(in: strokes, records: records)).count == 2)
        strokes[1].transform = CGAffineTransform(translationX: 50, y: 0)
        #expect(PlacedShape.joined(to: 1, in: PlacedShape.find(in: strokes, records: records)).count == 1)
    }

    @Test func erasingCutsCleanlyThroughAShape() {
        let stroke = style.stroke(square, id: 1)
        var next: Int64 = 100
        let across = NeatCut.Pass(points: [CGPoint(x: 80, y: 50), CGPoint(x: 120, y: 50)], radius: 8)
        let pieces = NeatCut.pieces(of: stroke, eraser: [across]) { next += 1; return next }
        #expect(pieces.count == 2)
        #expect(Set(pieces.map(\.shapeID)).count == 2)
        for piece in pieces {
            #expect(piece.isNeat)
            for point in piece.path.interpolatedPoints(by: .distance(2)) {
                #expect(point.location.distance(to: CGPoint(x: 100, y: 50)) > 7)
                #expect(square.distance(to: point.location) < 0.1)
            }
        }
        #expect(PlacedShape.find(in: pieces, records: [Shape(id: 1, geometry: square)]).isEmpty)
    }

    @Test func inkChangesUndoAroundNewerInk() throws {
        let a = style.stroke(line, id: 1), b = style.stroke(square, id: 2), later = style.stroke(line.moved(by: CGPoint(x: 0, y: 50)), id: 3)
        let change = try #require(InkChange(from: [a], to: [a, b]))
        #expect(change.undone(in: [a, b, later]).map(\.shapeID) == [1, 3])
        #expect(InkChange(from: [a, b], to: [a, b]) == nil)
        let erased = try #require(InkChange(from: [a, b], to: [b]))
        #expect(erased.undone(in: [b]).map(\.shapeID) == [1, 2])
    }

    @Test func pagesFromBeforeShapesStillOpen() throws {
        let page = try JSONDecoder().decode(PageContent.self, from: Data(#"{"items":[],"marks":[]}"#.utf8))
        #expect(page.shapes.isEmpty)
    }

    @Test func shapesDrawnOnTwoDevicesAreBothKept() {
        let merged = Merge.content(PageContent(shapes: [Shape(id: 1, geometry: square)]), PageContent(shapes: [Shape(id: 1, geometry: square), Shape(id: 2, geometry: line)]))
        #expect(merged.shapes.map(\.id).sorted() == [1, 2])
    }
}
