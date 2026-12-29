import SwiftUI
import UIKit

/// The design kit's colours. Each has a light and a dark value, and `docs/design-kit.md` says what each is for.
///
/// Chosen is solid ink, never colour alone. Red is only for the letter your eye rests on, reading progress and deleting for good.
enum Theme {
    static let uiPaper = UIColor(light: "FBFBF9", dark: "141413")
    static let uiCard = UIColor(light: "FFFFFF", dark: "1E1E1C")
    static let uiWell = UIColor(light: "F1F1ED", dark: "2A2A27")
    static let uiSelected = UIColor(light: "ECECE7", dark: "33332F")
    static let uiHairline = UIColor(light: "E3E3DD", dark: "34342F")
    static let uiEdge = UIColor(light: "85857E", dark: "8A8A82")
    static let uiInk = UIColor(light: "1C1C1A", dark: "F2F2EC")
    static let uiInkTwo = UIColor(light: "53534D", dark: "C4C4BD")
    static let uiInkThree = UIColor(light: "65655E", dark: "A6A69E")
    static let uiOnInk = UIColor(light: "FFFFFF", dark: "141413")
    static let uiRed = UIColor(light: "BF2F17", dark: "FF7A62")
    static let uiRedFill = UIColor(light: "BF2F17", dark: "FF8D78")
    static let uiProgress = UIColor(light: "D93A20", dark: "FF6A4F")
    static let uiMark = UIColor(light: "2F6BFF", dark: "6E9BFF")
    static let uiHighlight = UIColor(light: "FFE99A", dark: "6B5A1E")
    static let uiDatabase = UIColor(light: "D2347F", dark: "FF7DB8")
    static let uiDone = UIColor(light: "1B8A4C", dark: "4FD98A")
    static let uiSyncing = UIColor(light: "2F6BFF", dark: "6E9BFF")
    static let uiWaiting = UIColor(light: "C96E00", dark: "FFB14A")

    static let paper = Color(uiPaper)
    static let card = Color(uiCard)
    static let well = Color(uiWell)
    static let selected = Color(uiSelected)
    static let hairline = Color(uiHairline)
    static let edge = Color(uiEdge)
    static let ink = Color(uiInk)
    static let inkTwo = Color(uiInkTwo)
    static let inkThree = Color(uiInkThree)
    static let onInk = Color(uiOnInk)
    static let red = Color(uiRed)
    static let redFill = Color(uiRedFill)
    static let progress = Color(uiProgress)
    static let mark = Color(uiMark)
    static let highlight = Color(uiHighlight)
    static let database = Color(uiDatabase)
    static let done = Color(uiDone)
    static let syncing = Color(uiSyncing)
    static let waiting = Color(uiWaiting)

    // Goes in the sweep.
    static let uiAccent = uiMark
    // Goes in the sweep.
    static let uiDesk = uiPaper
    // Goes in the sweep.
    static let uiFixation = uiRed
    // Goes in the sweep.
    static let accent = ink
    // Goes in the sweep.
    static let desk = paper
    // Goes in the sweep.
    static let surface = card
    // Goes in the sweep.
    static let quiet = inkThree
    // Goes in the sweep.
    static let fixation = red
}

extension UIColor {
    /// Follows the appearance of whatever it's drawn in.
    convenience init(light: String, dark: String) {
        let light = UIColor(hex: light), dark = UIColor(hex: dark)
        self.init { $0.userInterfaceStyle == .dark ? dark : light }
    }
}

extension NoteKind {
    var uiColor: UIColor {
        switch self {
        case .document: UIColor(light: "2F6BFF", dark: "6E9BFF")
        case .notebook: UIColor(light: "1B8A4C", dark: "4FD98A")
        case .whiteboard: UIColor(light: "8A4FE0", dark: "B892FF")
        case .pdf: UIColor(light: "C96E00", dark: "FFB14A")
        }
    }

    var color: Color { Color(uiColor) }
}

extension FolderColor {
    var uiColor: UIColor {
        switch self {
        case .blue: UIColor(light: "2F6BFF", dark: "6E9BFF")
        case .indigo: UIColor(light: "5A54C8", dark: "9A95FF")
        case .purple: UIColor(light: "8A4FE0", dark: "B892FF")
        case .pink: UIColor(light: "D2347F", dark: "FF7DB8")
        case .red: UIColor(light: "CF3F2B", dark: "FF8470")
        case .orange: UIColor(light: "C96E00", dark: "FFA04D")
        case .yellow: UIColor(light: "997800", dark: "EBC23F")
        case .green: UIColor(light: "1B8A4C", dark: "4FD98A")
        case .teal: UIColor(light: "0F8585", dark: "45CFCF")
        case .gray: UIColor(light: "75756E", dark: "A6A69E")
        }
    }

    var color: Color { Color(uiColor) }
}

extension View {
    /// The floating bars over the canvas.
    func floatingBar() -> some View { kitFloating(radius: 17) }
}

/// An icon button with a comfortable touch target.
struct BarButton: View {
    let title: LocalizedStringKey
    let symbol: String
    var isOn = false
    var size: CGFloat
    let action: () -> Void

    init(_ title: LocalizedStringKey, _ symbol: String, isOn: Bool = false, size: CGFloat = 44, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.size = size
        self.action = action
    }

    var body: some View { KitIconButton(title, symbol, isOn: isOn, size: size, action: action) }
}

/// The face of a `BarButton`, for a menu that opens from the same bar.
struct BarIcon: View {
    let symbol: String
    var isOn = false
    var size: CGFloat = 44

    var body: some View { KitIconFace(icon: symbol, isOn: isOn, size: size) }
}
