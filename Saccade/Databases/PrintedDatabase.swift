import Forme
import FormeModel
import UIKit

/// A database on paper. Whatever it is on screen, it's a table here, with the items and fields that show in that document.
struct PrintedDatabase: BlockEmbed {
    let library: Library
    private static let row: CGFloat = 22, title: CGFloat = 26, most = 500

    private struct Table {
        var title: String, fields: [Field], rows: [[String]], left: Int
    }

    private func table(_ block: Block) -> Table? {
        guard let id = block.databaseID, let database = library.databases[id], !database.isDeleted else { return nil }
        let view = block.arrangement, titles = Dictionary(library.active.map { ($0.id, $0.title) }) { first, _ in first }
        let fields = view.fields(of: database), items = view.items(of: database, from: library.databases.items(in: id).values) { titles[$0] }
        return Table(title: database.title, fields: fields, rows: items.prefix(Self.most).map { item in fields.map { $0.text(item[$0.id]) { titles[$0] } } }, left: max(items.count - Self.most, 0))
    }

    func height(_ block: Block, width: CGFloat, theme: BlockTheme) -> CGFloat {
        guard let table = table(block) else { return Self.row }
        return Self.title + CGFloat(table.rows.count + 1 + (table.left > 0 ? 1 : 0)) * Self.row
    }

    func makeView(_ block: Block, editor: BlockEditor) -> UIView { UIView() }

    func cuts(_ block: Block, width: CGFloat, theme: BlockTheme) -> [CGFloat] {
        guard let table = table(block), !table.rows.isEmpty else { return [] }
        return (1...table.rows.count).map { Self.title + CGFloat($0 + 1) * Self.row }
    }

    func draw(_ block: Block, in rect: CGRect, theme: BlockTheme, image: (String) -> URL?) {
        guard let table = table(block) else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        func write(_ words: String, _ font: UIFont, _ color: UIColor, in box: CGRect) {
            (words as NSString).draw(with: CGRect(x: box.minX, y: box.minY + (box.height - font.lineHeight) / 2, width: box.width, height: font.lineHeight), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                     attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style], context: nil)
        }
        // Paper is black on white whatever the screen is; only a dark cover takes the theme's colours.
        let ink: UIColor = theme.isDark ? theme.text : .black, quiet: UIColor = theme.isDark ? theme.quiet : .darkGray
        write(table.title, .systemFont(ofSize: 14, weight: .semibold), ink, in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: Self.title))
        // Names have twice the room of anything else.
        let part = rect.width / CGFloat(table.fields.count + 1), widths = table.fields.map { $0.isName ? part * 2 : part }
        func line(_ index: Int, _ words: [String], _ font: UIFont, _ color: UIColor) {
            var x = rect.minX
            let y = rect.minY + Self.title + CGFloat(index) * Self.row
            for (words, width) in zip(words, widths) {
                write(words, font, color, in: CGRect(x: x, y: y, width: width - 8, height: Self.row))
                x += width
            }
            (theme.isDark ? theme.hairline : UIColor(white: 0.85, alpha: 1)).setFill()
            UIRectFill(CGRect(x: rect.minX, y: y + Self.row - 0.5, width: rect.width, height: 0.5))
        }
        line(0, table.fields.map(\.name), .systemFont(ofSize: 10, weight: .medium), quiet)
        for (index, row) in table.rows.enumerated() { line(index + 1, row, .systemFont(ofSize: 11), ink) }
        if table.left > 0 { line(table.rows.count + 1, ["\(table.left) more"], .systemFont(ofSize: 11), quiet) }
    }

    /// The same as ordinary blocks, for Markdown and anything else that can't show a database.
    func blocks(_ block: Block) -> [Block] {
        guard let table = table(block) else { return [] }
        let cells = [table.fields.map(\.name)] + table.rows + (table.left > 0 ? [["\(table.left) more"]] : [])
        let count = table.fields.count
        var result = [Block(.paragraph, RichText([.init(table.title, [.bold])])), Block.table(BlockTable(cells.map { row in (0..<count).map { RichText(row.indices.contains($0) ? row[$0] : "") } }))]
        for index in result.indices { result[index].place = block.place }
        return result
    }
}
