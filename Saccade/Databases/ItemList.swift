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
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isDone ? Theme.accent : Theme.quiet).frame(width: 34, height: 40).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isDone ? "Done" : "Not done")
            }
            Button { place.sheet = .item(item.id) } label: {
                Group {
                    if place.isNarrow {
                        VStack(alignment: .leading, spacing: 4) {
                            name(isDone).lineLimit(2)
                            if !details.isEmpty { HStack(spacing: 8) { ForEach(details) { FieldText(place: place, item: item, field: $0) } }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).clipped() }
                        }
                        .padding(.vertical, 8)
                    } else {
                        HStack(spacing: 10) {
                            name(isDone).lineLimit(1).layoutPriority(1)
                            Spacer(minLength: 12)
                            ForEach(details) { FieldText(place: place, item: item, field: $0) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens it")
        }
        .overlay(alignment: .bottom) { Theme.hairline.opacity(0.6).frame(height: 0.5) }
        .contentShape(.rect)
        .contextMenu { ItemMenu(place: place, item: item, database: database) }
        .dragsItem(item, in: place)
    }

    private func name(_ isDone: Bool) -> some View {
        Text(item.title).font(.body).foregroundStyle(isDone || item.name.isEmpty ? Theme.quiet : Theme.ink).strikethrough(isDone, color: Theme.quiet).multilineTextAlignment(.leading)
    }
}
