import Forme
import FormeModel
import SwiftUI

/// Items on the days of a month. A narrow one marks the days that have some, and lists the chosen day's beneath.
struct ItemCalendar: View {
    let place: DatabasePlace
    let database: Database
    let items: [DatabaseItem]
    /// The day an item is being added to, where there's room to do it on the calendar.
    @State private var adding: String?

    var body: some View {
        if let field = place.arrangement.dayField(in: database) {
            let days = Dictionary(grouping: items) { $0[field.id]?.string.flatMap(DateStamp.init)?.dateOnly.stored ?? "" }
            let content = VStack(alignment: .leading, spacing: 8) {
                heading
                grid(days, field)
                if place.isNarrow { chosenDay(days, field) }
                dateless(days[""] ?? [], field)
            }
            if place.isInline { content.padding(.top, 4) } else { ScrollView { content.padding(.horizontal, 20).padding(.bottom, 60) }.scrollDismissesKeyboard(.interactively) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("A calendar needs a date field.").foregroundStyle(Theme.inkThree)
                Button("Add a date") { place.change("Add Field") { $0.addField("Date", .date) } }.buttonStyle(.kit())
            }
            .padding(.vertical, 12)
            .padding(.horizontal, place.isInline ? 0 : 20)
        }
    }

    // MARK: The month

    private var first: DateStamp { DateStamp(year: place.month.year, month: place.month.month, day: 1) ?? place.month }

    private var weeks: [[DateStamp]] {
        let start = first.startOfWeek
        return (0..<6).map { week in (0..<7).map { start.adding(days: week * 7 + $0) } }.filter { week in week.contains { $0.month == first.month } }
    }

    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) {
                month.fixedSize()
                Spacer(minLength: 8)
                turns
            }
            VStack(alignment: .leading, spacing: 4) {
                month
                HStack(spacing: 4) { turns }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 44)
    }

    private var month: some View {
        Text(first.date().formatted(.dateTime.month(.wide).year())).kitText(.section).accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var turns: some View {
        Button("Today") { (place.month, place.day) = (DateStamp(Date.now), DateStamp(Date.now)) }.buttonStyle(.kit(.quiet))
        turn("Previous month", "chevron.left", first.adding(days: -1))
        turn("Next month", "chevron.right", first.adding(days: 32))
    }

    private func turn(_ title: LocalizedStringKey, _ symbol: String, _ month: DateStamp) -> some View {
        KitIconButton(title, symbol) { place.month = month }
    }

    private func grid(_ days: [String: [DatabaseItem]], _ field: Field) -> some View {
        let weeks = weeks, today = DateStamp(Date.now).stored
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(weeks[0], id: \.stored) { day in
                    Text(day.date().formatted(.dateTime.weekday(place.isNarrow ? .narrow : .abbreviated))).kitText(.detail, color: Theme.inkThree).lineLimit(1).frame(maxWidth: .infinity)
                }
            }
            .frame(minHeight: 24)
            .accessibilityHidden(true)
            ForEach(weeks, id: \.first?.stored) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.stored) { day in
                        let items = days[day.stored] ?? []
                        Group { if place.isNarrow { mark(day, items, isToday: day.stored == today) } else { cell(day, items, field, isToday: day.stored == today) } }
                            .modifier(ItemDrop(place: place, fills: true) { move($0, to: day, field) })
                    }
                }
                // As tall as the fullest day.
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .top) { Theme.hairline.frame(height: 1) }
            }
        }
    }

    /// Today is solid ink.
    private func number(_ day: DateStamp, isToday: Bool) -> some View {
        Text("\(day.day)")
            .font(.kit(.detail, weight: isToday ? .semibold : nil))
            .monospacedDigit()
            .foregroundStyle(isToday ? Theme.onInk : day.month == first.month ? Theme.ink : Theme.inkThree)
            // Kept inside today's solid ink at the largest text, or its ends would be lost on the paper.
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 4)
            .frame(minWidth: 28, minHeight: 28)
            .background(isToday ? Theme.ink : .clear, in: .capsule)
    }

    private func said(_ day: DateStamp, _ items: [DatabaseItem]) -> String { "\(day.words()), \(items.isEmpty ? "nothing" : items.count == 1 ? "1 item" : "\(items.count) items")" }

    // MARK: With room for names

    private static let shown = 3

    private func cell(_ day: DateStamp, _ items: [DatabaseItem], _ field: Field, isToday: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                number(day, isToday: isToday)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
            ForEach(items.prefix(items.count > Self.shown ? Self.shown - 1 : Self.shown)) { item in
                Button { place.sheet = .item(item.id) } label: { pill(item) }
                    .buttonStyle(KitBareStyle(radius: 10))
                    .contextMenu { ItemMenu(place: place, item: item, database: database) }
                    .draggable(DraggedItem(database: place.id, item: item.id))
            }
            if items.count > Self.shown { more(items) }
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .top)
        // Behind the items, so that a tap on one is only its own.
        .background { Color.clear.contentShape(.rect).onTapGesture { adding = day.stored } }
        .popover(isPresented: Binding { adding == day.stored } set: { if !$0 { adding = nil } }) {
            AddPopover(place: place, database: database, title: day.words(), extra: [field.id: .string(day.stored)]) { adding = nil }
        }
        .overlay(alignment: .trailing) { Theme.hairline.frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(said(day, items))
        .accessibilityAction(named: "Add an item") { adding = day.stored }
    }

    private func more(_ items: [DatabaseItem]) -> some View {
        KitMenu {
            ForEach(items.dropFirst(Self.shown - 1)) { item in Button(item.title) { place.sheet = .item(item.id) } }
        } label: {
            Text("\(items.count - Self.shown + 1) more")
                .kitText(.detail, color: Theme.inkThree)
                .padding(.leading, 4)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
    }

    private func pill(_ item: DatabaseItem) -> some View {
        let color = place.arrangement.columnField(in: database).flatMap { $0.choice(id: item[$0.id]?.string) }?.color.tint, isDone = place.isDone(item)
        return KitTag(item.title, color: color, isTight: true)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .strikethrough(isDone, color: Theme.inkThree)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
    }

    // MARK: Without

    private func mark(_ day: DateStamp, _ items: [DatabaseItem], isToday: Bool) -> some View {
        let isChosen = day.stored == place.day.stored
        return Button { place.day = day } label: {
            VStack(spacing: 2) {
                number(day, isToday: isToday)
                HStack(spacing: 3) { ForEach(items.prefix(3)) { item in Circle().fill(place.isDone(item) ? Theme.edge : Theme.ink).frame(width: 5, height: 5) } }.frame(height: 6)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            // A ring of ink, as today already has the solid one.
            .overlay { if isChosen { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.ink, lineWidth: 2) } }
            .contentShape(.rect)
        }
        .buttonStyle(KitBareStyle(radius: 10))
        .accessibilityLabel(said(day, items))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func chosenDay(_ days: [String: [DatabaseItem]], _ field: Field) -> some View {
        let items = days[place.day.stored] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            Text(place.day.brief).kitText(.section).padding(.top, 8).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            ForEach(items) { ItemRow(place: place, database: database, item: $0) }
            AddLine(place: place, database: database, prompt: "Add to this day", extra: [field.id: .string(place.day.stored)]).id(place.day.stored)
        }
    }

    // MARK: Without a date

    @ViewBuilder private func dateless(_ items: [DatabaseItem], _ field: Field) -> some View {
        if !items.isEmpty {
            Button { place.showsDateless.toggle() } label: {
                HStack(spacing: 6) {
                    KitIcon(place.showsDateless ? "chevron.down" : "chevron.right", size: 15)
                    Text("Without a date").foregroundStyle(Theme.ink)
                    Text("\(items.count)").monospacedDigit()
                }
                .foregroundStyle(Theme.inkThree)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(KitBareStyle(radius: 10))
            .accessibilityValue(place.showsDateless ? "Expanded" : "Collapsed")
            if place.showsDateless { VStack(spacing: 0) { ForEach(ShowAll.first(items, in: place)) { ItemRow(place: place, database: database, item: $0) } } }
        }
    }

    /// To another day, at the same time.
    private func move(_ id: UUID, to day: DateStamp, _ field: Field) {
        let minutes = place.item(id)?[field.id]?.string.flatMap(DateStamp.init)?.minutes
        place.set(.string((DateStamp(year: day.year, month: day.month, day: day.day, minutes: minutes) ?? day).stored), field, of: id)
    }
}
