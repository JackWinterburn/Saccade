import FormeModel
import SwiftUI

/// Items one under another, each with a circle to tick it off if there's a field that says whether it's done.
struct ItemList: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]

    var body: some View {
        let shown = ShowAll.first(items, in: place)
        if place.isInline {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shown) { ItemRow(place: place, database: database, item: $0) }
                if items.isEmpty { NothingHere(place: place, database: database) }
                ShowAll(place: place, count: items.count)
                AddLine(place: place, database: database)
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { ItemRow(place: place, database: database, item: $0) }
                    if items.isEmpty { NothingHere(place: place, database: database) }
                }
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.interactively)
            .modifier(AddBar(place: place, database: database))
        }
    }
}

struct ItemRow: View {
    let place: DatabasePlace
    let database: Database
    let item: DatabaseItem

    var body: some View {
        let isDone = place.isDone(item), progress = database.progress
        // Done is said by the tick. Anything else about how it's going still has to be.
        let details = place.arrangement.fields(of: database).filter { !$0.isName && !item[$0.id].isBlank && !($0.id == progress?.id && ($0.kind == .tick || isDone)) }
        HStack(spacing: 4) {
            if progress != nil {
                Button { withAnimation(.snappy(duration: 0.2)) { place.finish(item) } } label: {
                    KitIcon(isDone ? "checkmark.circle.fill" : "circle", size: 22).foregroundStyle(isDone ? Theme.ink : Theme.edge).frame(width: 44, height: 44).contentShape(.rect)
                }
                .buttonStyle(KitBareStyle(radius: 12))
                .accessibilityLabel(isDone ? "Done" : "Not done")
            }
            Button { place.sheet = .item(item.id) } label: {
                Group {
                    if place.isNarrow {
                        stacked(isDone, details)
                    } else {
                        // Under the name when it won't all go on one line, rather than squeezed.
                        ViewThatFits(in: .horizontal) { inOneLine(isDone, details); stacked(isDone, details) }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            .accessibilityHint("Opens it")
        }
        .overlay(alignment: .bottom) { Theme.hairline.frame(height: 1) }
        .contentShape(.rect)
        .contextMenu { ItemMenu(place: place, item: item, database: database) }
        .dragsItem(item, in: place)
    }

    private func stacked(_ isDone: Bool, _ details: [Field]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            name(isDone).lineLimit(2)
            if !details.isEmpty {
                FlowRow(spacing: 8) { ForEach(details) { FieldText(place: place, item: item, field: $0) } }
                    .font(.kit(.detail))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 8)
    }

    private func inOneLine(_ isDone: Bool, _ details: [Field]) -> some View {
        HStack(spacing: 12) {
            name(isDone).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 12)
            ForEach(details) { FieldText(place: place, item: item, field: $0) }
        }
    }

    private func name(_ isDone: Bool) -> some View {
        Text(item.title).font(.kit(.body)).foregroundStyle(isDone || item.name.isEmpty ? Theme.inkThree : Theme.ink).strikethrough(isDone, color: Theme.inkThree).multilineTextAlignment(.leading)
    }
}
