// Builds the bundled guide PDF and the app icon.
// Run from the project folder: swift Tools/make-assets.swift
import AppKit
import CoreText

let pageSize = CGSize(width: 420, height: 595)
let ink = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)

func paragraph(_ text: String, _ size: CGFloat, weight: NSFont.Weight = .regular, after: CGFloat = 10, hyphens: Bool = true) -> NSAttributedString {
    let style = NSMutableParagraphStyle()
    style.lineHeightMultiple = 1.28
    style.paragraphSpacing = after
    style.hyphenationFactor = hyphens ? 0.9 : 0
    let font = hyphens ? NSFont(name: "Charter-Roman", size: size)! : NSFont(name: "Charter-Bold", size: size)!
    return NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: ink, .paragraphStyle: style])
}

let chapters: [(String, [String])] = [
    ("Why your eyes jump", [
        "When you read a line of print, your eyes do not glide along it. They leap. Each leap is called a saccade, and between leaps the eye rests for about a quarter of a second while the brain takes in a word or two.",
        "Those leaps take time, and so do the return sweeps from the end of one line to the start of the next. Sometimes the eye lands in the wrong place and has to go back.",
        "Rapid serial visual presentation, or RSVP, takes the leaps away. Words arrive one after another at a single point, and your eyes stay still. One letter in each word is red. Rest your gaze there and let the words come to you.",
    ]),
    ("Starting and stopping", [
        "You can read this like any other PDF. If you would like to be paced, press the book button and choose how. Word by word shows one word at a time. Follow along moves a red marker down the page. Press the button again to start, or hold it to change how you read.",
        "Tap to pause. Reading word by word, the whole sentence appears so you can see how it fits together, and a swipe takes you back to the page. Following along, tap any word to move the marker there. A red mark shows where you stopped.",
        "Now the page is yours. Scroll, draw, check a figure, or write in the margin. When you are ready, press the button and you will pick up at the start of the sentence you left. To start somewhere else, double-tap a word.",
        "Begin slowly. Long words get a little longer, and there is a short rest at the end of every sentence.",
    ]),
    ("Keeping what matters", [
        "While a reading mode is on, press the highlighter and the current sentence is marked without stopping.",
        "On the page, press and hold a word and then drag to select a passage. With Apple Pencil or a mouse you can drag straight away. Choose a colour to highlight it, or add a note.",
        "Choose the pen to draw anywhere on the page. Once you have used Apple Pencil, your palm and fingers will no longer leave marks, so you can rest your hand on the screen as you would on paper.",
        "Need more room? Open the menu in the corner and add a note page after this one. It sits between the pages of the PDF, ready for ink, text and photos.",
    ]),
]

let guide = URL(filePath: "Saccade/Resources/Reading with Saccade.pdf")
var box = CGRect(origin: .zero, size: pageSize)
let pdf = CGContext(guide as CFURL, mediaBox: &box, [kCGPDFContextTitle: "Reading with Saccade"] as CFDictionary)!
for (index, chapter) in chapters.enumerated() {
    pdf.beginPDFPage(nil)
    let text = NSMutableAttributedString()
    text.append(paragraph(chapter.0, 22, after: 12, hyphens: false))
    chapter.1.forEach { text.append(paragraph($0, 12.5)) }
    let setter = CTFramesetterCreateWithAttributedString(text)
    let frame = CTFramesetterCreateFrame(setter, CFRange(), CGPath(rect: CGRect(x: 48, y: 56, width: pageSize.width - 96, height: pageSize.height - 124), transform: nil), nil)
    CTFrameDraw(frame, pdf)
    let small: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Charter-Roman", size: 9)!, .foregroundColor: ink.withAlphaComponent(0.6)]
    func line(_ string: String, x: (CGFloat) -> CGFloat, y: CGFloat) {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: small))
        pdf.textPosition = CGPoint(x: x(CTLineGetTypographicBounds(line, nil, nil, nil)), y: y)
        CTLineDraw(line, pdf)
    }
    line("Reading with Saccade", x: { _ in 48 }, y: pageSize.height - 40)
    line("\(index + 1)", x: { (pageSize.width - $0) / 2 }, y: 30)
    pdf.endPDFPage()
}
pdf.closePDF()

// Icon: a page of text lines, with the eye held at one red point.
let side = 1024
let icon = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
icon.setFillColor(CGColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1))
icon.fill(CGRect(x: 0, y: 0, width: side, height: side))
func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor) {
    icon.setFillColor(color)
    icon.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
    icon.fillPath()
}
let faint = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4)
bar(212, 742, 600, 44, faint); bar(212, 238, 600, 44, faint)
bar(152, 452, 250, 120, CGColor(gray: 1, alpha: 1)); bar(592, 452, 280, 120, CGColor(gray: 1, alpha: 1))
icon.setFillColor(CGColor(srgbRed: 1, green: 0.27, blue: 0.22, alpha: 1))
icon.fillEllipse(in: CGRect(x: 422, y: 437, width: 150, height: 150))
let image = NSBitmapImageRep(cgImage: icon.makeImage()!).representation(using: .png, properties: [:])!
try! image.write(to: URL(filePath: "Saccade/Resources/Assets.xcassets/AppIcon.appiconset/icon.png"))
