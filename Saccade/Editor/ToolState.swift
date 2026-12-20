import Observation
import PencilKit
import UIKit

enum Tool: String, CaseIterable {
    case read, pen, highlighter, eraser, lasso, text

    var draws: Bool { self == .pen || self == .highlighter || self == .eraser || self == .lasso }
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
    var tool: Tool { didSet { if oldValue != tool { previous = oldValue }; defaults.set(tool.rawValue, forKey: "tool") } }
    var penStyle: PenStyle { didSet { defaults.set(penStyle.rawValue, forKey: "penStyle") } }
    var penColor: String { didSet { defaults.set(penColor, forKey: "penColor") } }
    var penWidth: Double { didSet { defaults.set(penWidth, forKey: "penWidth") } }
    var highlighterColor: String { didSet { defaults.set(highlighterColor, forKey: "highlighterColor") } }
    var highlighterWidth: Double { didSet { defaults.set(highlighterWidth, forKey: "highlighterWidth") } }
    var erasesWholeStrokes: Bool { didSet { defaults.set(erasesWholeStrokes, forKey: "erasesWholeStrokes") } }
    /// Off means only Apple Pencil draws, so a resting palm or a scrolling finger never leaves a mark.
    var fingerDraws: Bool { didSet { defaults.set(fingerDraws, forKey: "fingerDraws") } }

    @ObservationIgnored private var previous: Tool = .pen
    @ObservationIgnored private let defaults = UserDefaults.standard

    static let penColors = ["17211E", "1F4FD8", "D92D20", "0B6E55", "C76A00"]
    static let highlighterColors = ["FFD21F", "5FD38A", "6FB7FF", "FF8FB4"]

    init() {
        let d = UserDefaults.standard
        d.register(defaults: ["penWidth": 2.5, "highlighterWidth": 24.0, "erasesWholeStrokes": false, "fingerDraws": true])
        tool = d.string(forKey: "tool").flatMap(Tool.init) ?? .pen
        penStyle = d.string(forKey: "penStyle").flatMap(PenStyle.init) ?? .pen
        penColor = d.string(forKey: "penColor") ?? Self.penColors[0]
        penWidth = d.double(forKey: "penWidth")
        highlighterColor = d.string(forKey: "highlighterColor") ?? Self.highlighterColors[0]
        highlighterWidth = d.double(forKey: "highlighterWidth")
        erasesWholeStrokes = d.bool(forKey: "erasesWholeStrokes")
        fingerDraws = d.bool(forKey: "fingerDraws")
    }

    /// The first time a Pencil touches the screen, stop fingers drawing. The user can turn it back on.
    func pencilSeen() {
        guard !defaults.bool(forKey: "pencilSeen") else { return }
        defaults.set(true, forKey: "pencilSeen")
        fingerDraws = false
    }

    func toggleEraser() { tool = tool == .eraser ? (previous == .eraser ? .pen : previous) : .eraser }
    func switchToPrevious() { tool = previous }

    var pencilKitTool: PKTool? {
        switch tool {
        case .pen: PKInkingTool(penStyle.ink, color: UIColor(hex: penColor), width: penWidth * penStyle.widthFactor)
        case .highlighter: PKInkingTool(.marker, color: UIColor(hex: highlighterColor).withAlphaComponent(0.6), width: highlighterWidth)
        case .eraser: erasesWholeStrokes ? PKEraserTool(.vector) : PKEraserTool(.bitmap, width: 18)
        case .lasso: PKLassoTool()
        case .read, .text: nil
        }
    }
}
