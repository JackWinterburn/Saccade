import Forme
import UIKit

/// The design kit's look for Forme, which knows nothing of it by itself.
extension BlockTheme {
    /// Documents on screen: the kit's colours, typefaces and drawings.
    static var app: BlockTheme {
        var theme = printed
        theme.icon = { UIImage.kit($0, size: $1) }
        theme.accent = Theme.uiInk
        theme.text = Theme.uiInk
        theme.quiet = Theme.uiInkTwo
        theme.faint = Theme.uiInkThree
        theme.background = Theme.uiPaper
        theme.fill = Theme.uiWell
        theme.highlight = Theme.uiHighlight
        theme.card = Theme.uiCard
        theme.edge = Theme.uiEdge
        theme.hairline = Theme.uiHairline
        theme.selected = Theme.uiSelected
        theme.onAccent = Theme.uiOnInk
        theme.danger = Theme.uiRed
        theme.caret = Theme.uiMark
        theme.callout = UIColor(light: "FBF7E6", dark: "2A2618")
        // Of the typeface's own lines, which makes 18 on 30 in Source Serif.
        theme.lineHeight = 1.22
        return theme
    }

    /// For paper, where only the typefaces are the app's, so a PDF is otherwise as it was.
    static var printed: BlockTheme {
        var theme = BlockTheme()
        theme.fonts = { font, _, size, weight, isItalic in
            BlockTheme.faceName(font, weight, isItalic).flatMap { UIFont(name: $0, size: size) }
        }
        return theme
    }

    /// For a document's cover in the library: laid out as `printed` is, and in the dark with the colours the document has.
    static func cover(isDark: Bool) -> BlockTheme {
        guard isDark else { return printed }
        var theme = app
        theme.lineHeight = printed.lineHeight
        theme.isDark = true
        return theme
    }

    /// The font file for some words. Each is a face of its own, so none is slanted or thickened by the system.
    /// Nil where there's no such file, as for monospaced italics, and the system's is used.
    private static func faceName(_ font: DocumentFont, _ weight: UIFont.Weight, _ isItalic: Bool) -> String? {
        // Italics come in regular and bold only, so a slanted heading is bold.
        let isBold = weight.rawValue >= UIFont.Weight.bold.rawValue, isSemibold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        let italic = isSemibold ? "BoldItalic" : "Italic", upright = isBold ? "Bold" : isSemibold ? "SemiBold" : "Regular"
        switch font {
        case .standard: return "Inter-" + (isItalic ? italic : weight == .medium ? "Medium" : upright)
        case .serif: return "SourceSerif4-" + (isItalic ? italic : upright)
        case .mono: return isItalic ? nil : "JetBrainsMono-" + upright
        }
    }
}
