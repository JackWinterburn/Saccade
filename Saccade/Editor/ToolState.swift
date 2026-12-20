import Observation
import PencilKit
import UIKit

enum Tool: String, CaseIterable {
    case read, pen, highlighter, eraser, lasso, text, laser

    var draws: Bool { ![.read, .text].contains(self) }
}

enum PenStyle: String, CaseIterable {
    case pen, fountain, pencil, monoline

    var label: String {
        switch self {
        case .pen: "Pen"
        case .fountain: "Fountain"
        case .pencil: "Pencil"
        case .monoline: "Fineliner"
        }
    }

    var ink: PKInkingTool.InkType {
        switch self {
        case .pen: .pen
        case .fountain: .fountainPen
        case .pencil: .pencil
        case .monoline: .monoline
        }
    }

    /// Multiplies the chosen width, so the same setting looks similar across pens.
    var widthFactor: CGFloat { self == .fountain ? 2 : 1 }
}

/// The current tool and its settings, remembered on this device.
@MainActor @Observable
final class ToolState {
    var tool: Tool {
        didSet {
            if oldValue != tool { previous = oldValue }
            eraserIsBorrowed = false
            defaults.set(tool.rawValue, forKey: "tool")
        }
    }
    var penStyle: PenStyle { didSet { defaults.set(penStyle.rawValue, forKey: "penStyle") } }
    var penColor: String { didSet { defaults.set(penColor, forKey: "penColor") } }
    var penWidth: Double { didSet { defaults.set(penWidth, forKey: "penWidth") } }
    var highlighterColor: String { didSet { defaults.set(highlighterColor, forKey: "highlighterColor") } }
    var highlighterWidth: Double { didSet { defaults.set(highlighterWidth, forKey: "highlighterWidth") } }
    var erasesWholeStrokes: Bool { didSet { defaults.set(erasesWholeStrokes, forKey: "erasesWholeStrokes") } }
    /// Across, in points on screen: zooming in makes it finer, which is how PencilKit measures it.
    var eraserWidth: Double { didSet { defaults.set(eraserWidth, forKey: "eraserWidth") } }
    /// Off means only Apple Pencil draws, so a resting palm or a scrolling finger never leaves a mark.
    var fingerDraws: Bool { didSet { defaults.set(fingerDraws, forKey: "fingerDraws") } }

    /// Draw a rough shape and hold still to make it neat.
    var neatShapes: Bool { didSet { defaults.set(neatShapes, forKey: "neatShapes") } }

    /// Calms shaky strokes as they're finished.
    var stabilisation: Stabilisation { didSet { defaults.set(stabilisation.rawValue, forKey: "stabilisation") } }

    var laserColor: String { didSet { defaults.set(laserColor, forKey: "laserColor") } }
    /// How long what it drew stays, in seconds.
    var laserTime: Double { didSet { defaults.set(laserTime, forKey: "laserTime") } }

    /// The eraser was picked up with the Pencil itself, so it goes back once it has rubbed something out.
    @ObservationIgnored private(set) var eraserIsBorrowed = false
    @ObservationIgnored private var previous: Tool = .pen
    @ObservationIgnored private let defaults = UserDefaults.standard

    static let penColors = [InkColor.black, InkColor.white, "1F4FD8", "D92D20", "0B6E55", "C76A00"]
    static let highlighterColors = ["FFD21F", "5FD38A", "6FB7FF", "FF8FB4"]

    static let laserColors = ["FF2D20", "FF9500", "20D04A", "1E90FF", "D63CFF"]
    static let laserTimes = [1.0, 2, 4]

    static let eraserWidths = 6.0...60.0

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["penWidth": 2.5, "highlighterWidth": 24.0, "eraserWidth": 18.0, "erasesWholeStrokes": false, "fingerDraws": true, "neatShapes": true, "laserTime": 2.0])
        tool = d.string(forKey: "tool").flatMap(Tool.init) ?? .pen
        penStyle = d.string(forKey: "penStyle").flatMap(PenStyle.init) ?? .pen
        penColor = d.string(forKey: "penColor") ?? Self.penColors[0]
        penWidth = d.double(forKey: "penWidth")
        highlighterColor = d.string(forKey: "highlighterColor") ?? Self.highlighterColors[0]
        highlighterWidth = d.double(forKey: "highlighterWidth")
        erasesWholeStrokes = d.bool(forKey: "erasesWholeStrokes")
        eraserWidth = d.double(forKey: "eraserWidth")
        fingerDraws = d.bool(forKey: "fingerDraws")
        neatShapes = d.bool(forKey: "neatShapes")
        stabilisation = d.string(forKey: "stabilisation").flatMap(Stabilisation.init) ?? .off
        laserColor = d.string(forKey: "laserColor") ?? Self.laserColors[0]
        laserTime = d.double(forKey: "laserTime")
    }

    /// The first time a Pencil touches the screen, stop fingers drawing. The user can turn it back on.
    func pencilSeen() {
        guard !defaults.bool(forKey: "pencilSeen") else { return }
        defaults.set(true, forKey: "pencilSeen")
        fingerDraws = false
    }

    /// The Pencil was double-tapped or squeezed.
    func pencilSwitched(toPrevious: Bool) {
        tool = toPrevious && tool != .eraser ? previous : tool == .eraser ? beforeEraser : .eraser
        eraserIsBorrowed = tool == .eraser
    }

    /// Choosing the eraser on screen means wanting to keep it.
    func keepEraser() { eraserIsBorrowed = false }

    func returnEraser() { if eraserIsBorrowed { tool = beforeEraser } }

    private var beforeEraser: Tool { previous == .eraser ? .pen : previous }

    var pencilKitTool: PKTool? {
        switch tool {
        case .pen: PKInkingTool(penStyle.ink, color: UIColor(hex: penColor), width: penWidth * penStyle.widthFactor)
        case .highlighter: PKInkingTool(.marker, color: UIColor(hex: highlighterColor).withAlphaComponent(0.6), width: highlighterWidth)
        case .eraser: erasesWholeStrokes ? PKEraserTool(.vector) : PKEraserTool(.fixedWidthBitmap, width: eraserWidth)
        case .lasso: PKLassoTool()
        case .read, .text, .laser: nil
        }
    }
}
