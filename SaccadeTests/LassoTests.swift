import PencilKit
import Testing
import UIKit
@testable import Saccade

/// The app's own lasso: what it picks up, and turning what it picked up.
@MainActor struct LassoTests {
    private let style = ShapeStyle(PKInkingTool(.pen, color: .black, width: 3))
    private let square = ShapeGeometry(kind: .rectangle, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)])

    private func stroke(_ from: CGPoint, _ to: CGPoint) -> PKStroke {
        let points = (0...10).map { step in
            let t = CGFloat(step) / 10
            return PKStrokePoint(location: from + (to - from) * t, timeOffset: Double(t), size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }

    private func box(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    @Test func picksWhatIsMostlyInsideTheLoop() {
        let inside = stroke(CGPoint(x: 20, y: 20), CGPoint(x: 80, y: 20))
        let outside = stroke(CGPoint(x: 300, y: 300), CGPoint(x: 400, y: 300))
        let mostlyIn = stroke(CGPoint(x: 20, y: 50), CGPoint(x: 130, y: 50))
        let mostlyOut = stroke(CGPoint(x: 80, y: 80), CGPoint(x: 250, y: 80))
        let loop = box(CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(Lasso.picked([inside, outside, mostlyIn, mostlyOut], by: loop) == [0, 2])
    }

    @Test func picksInkWhereItWasMovedTo() {
        var moved = stroke(CGPoint(x: 300, y: 300), CGPoint(x: 360, y: 300))
        moved.transform = CGAffineTransform(translationX: -280, y: -250)
        #expect(Lasso.picked([moved], by: box(CGRect(x: 0, y: 0, width: 100, height: 100))) == [0])
    }

    @Test func aLoopNeedsThreePoints() {
        #expect(Lasso.picked([stroke(.zero, CGPoint(x: 10, y: 0))], by: [CGPoint(x: -5, y: -5), CGPoint(x: 20, y: 5)]).isEmpty)
    }

    @Test func turnsAboutTheMiddleAndThenMoves() {
        let turn = Lasso.transform(turning: .pi / 2, about: CGPoint(x: 50, y: 50), shift: CGPoint(x: 10, y: 0))
        #expect(CGPoint(x: 50, y: 50).applying(turn).distance(to: CGPoint(x: 60, y: 50)) < 0.001)
        #expect(CGPoint(x: 100, y: 50).applying(turn).distance(to: CGPoint(x: 60, y: 100)) < 0.001)
    }

    @Test func growsAboutTheMiddle() {
        let grow = Lasso.transform(turning: 0, scaling: 2, about: CGPoint(x: 50, y: 50), shift: .zero)
        #expect(CGPoint(x: 50, y: 50).applying(grow).distance(to: CGPoint(x: 50, y: 50)) < 0.001)
        #expect(CGPoint(x: 60, y: 50).applying(grow).distance(to: CGPoint(x: 70, y: 50)) < 0.001)
        let both = Lasso.transform(turning: .pi / 2, scaling: 0.5, about: .zero, shift: CGPoint(x: 5, y: 5))
        #expect(CGPoint(x: 10, y: 0).applying(both).distance(to: CGPoint(x: 5, y: 10)) < 0.001)
    }

    /// Ink that grows is drawn thicker too, as PencilKit scales the whole stroke.
    @Test func aGrownShapeIsFoundGrown() throws {
        let record = Shape(id: 812_345_678_902, geometry: square)
        let grown = Lasso.moved([style.stroke(square, id: record.id)], by: Lasso.transform(turning: 0, scaling: 1.5, about: .zero, shift: .zero))
        let found = try #require(PlacedShape.find(in: grown, records: [record]).first)
        #expect(found.geometry.points[2].distance(to: CGPoint(x: 150, y: 150)) < 0.01)
    }

    @Test func settlesBackOnTheSameSize() {
        #expect(Lasso.snapped(scale: 1.03) == 1)
        #expect(Lasso.snapped(scale: 0.97) == 1)
        #expect(Lasso.snapped(scale: 1.2) == 1.2)
    }

    /// A shape's record isn't touched when its ink turns: it is found turned, with its fill and words.
    @Test func aTurnedShapeIsFoundTurned() throws {
        let record = Shape(id: 812_345_678_901, geometry: square)
        let turn = Lasso.transform(turning: .pi / 6, about: CGPoint(x: 50, y: 50), shift: .zero)
        let turned = Lasso.moved([style.stroke(square, id: record.id)], by: turn)
        let found = try #require(PlacedShape.find(in: try PKDrawing(data: PKDrawing(strokes: turned).dataRepresentation()).strokes, records: [record]).first)
        for (point, original) in zip(found.geometry.points, square.points) {
            #expect(point.distance(to: original.rotated(.pi / 6, about: CGPoint(x: 50, y: 50))) < 0.01)
        }
    }

    @Test func snapsNearEighthsOfATurn() {
        #expect(Lasso.snapped(.pi / 2 + 0.03) == (.pi / 2, true))
        #expect(Lasso.snapped(-.pi / 4 - 0.05) == (-.pi / 4, true))
        #expect(Lasso.snapped(0.5).isSnapped == false)
        #expect(Lasso.snapped(0.5).angle == 0.5)
    }

    @Test func keepsTurnsBetweenMinusPiAndPi() {
        #expect(abs(Lasso.normalized(3 * .pi / 2) + .pi / 2) < 0.0001)
        #expect(abs(Lasso.normalized(-3 * .pi / 2) - .pi / 2) < 0.0001)
        #expect(abs(Lasso.normalized(0.25) - 0.25) < 0.0001)
    }

    @Test func theBoxTurnsWithTheInk() {
        var selection = InkSelection([stroke(CGPoint(x: 0, y: 50), CGPoint(x: 200, y: 50))])
        let middle = selection.center
        #expect(selection.contains(middle + CGPoint(x: 90, y: 0), slack: 0))
        #expect(!selection.contains(middle + CGPoint(x: 0, y: 90), slack: 0))
        selection.angle = .pi / 2
        #expect(!selection.contains(middle + CGPoint(x: 90, y: 0), slack: 0))
        #expect(selection.contains(middle + CGPoint(x: 0, y: 90), slack: 0))
        let grown = selection.corners(padding: 0, scaled: 2)
        #expect(abs(grown[0].distance(to: grown[1]) - selection.size.width * 2) < 0.01)
        let corners = selection.corners(padding: 0)
        #expect(corners.count == 4)
        for corner in corners {
            #expect(abs(abs(corner.x - middle.x) - selection.size.height / 2) < 0.01)
            #expect(abs(abs(corner.y - middle.y) - selection.size.width / 2) < 0.01)
        }
    }

    @Test func theClipKeepsInkAndShapes() throws {
        let record = Shape(id: 812_345_678_901, geometry: square, fill: ShapeFill(hex: "#2F6FDE"), text: "plan")
        let clip = Lasso.Clip(drawing: PKDrawing(strokes: [style.stroke(square, id: record.id)]).dataRepresentation(), shapes: [record])
        let back = try JSONDecoder().decode(Lasso.Clip.self, from: JSONEncoder().encode(clip))
        #expect(try PKDrawing(data: back.drawing).strokes.count == 1)
        #expect(back.shapes.first?.text == "plan")
        #expect(back.shapes.first?.fill?.hex == "#2F6FDE")
    }
}
