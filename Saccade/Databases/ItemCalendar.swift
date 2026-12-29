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
                Text("A calendar needs a date field.").foregroundStyle(Theme.quiet)
                Button("Add a date") { place.change("Add Field") { $0.addField("Date", .date) } }.buttonStyle(.bordered)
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
        HStack(spacing: 4) {
            Text(first.date().formatted(.dateTime.month(.wide).year())).font(.headline).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Today") { (place.month, place.day) = (DateStamp(Date.now), DateStamp(Date.now)) }.buttonStyle(.plain).foregroundStyle(Theme.accent).padding(.horizontal, 6)
            turn("Previous month", "chevron.left", first.adding(days: -1))
            turn("Next month", "chevron.right", first.adding(days: 32))
        }
        .frame(height: 40)
    }

    private func turn(_ title: String, _ symbol: String, _ month: DateStamp) -> some View {
        Button(title, systemImage: symbol) { place.month = month }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Theme.accent).frame(width: 36, height: 36).contentShape(.rect)
    }

    private func grid(_ days: [String: [DatabaseItem]], _ field: Field) -> some View {
        let weeks = weeks, today = DateStamp(Date.now).stored
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(weeks[0], id: \.stored) { day in
                    Text(day.date().formatted(.dateTime.weekday(place.isNarrow ? .narrow : .abbreviated))).font(.caption).foregroundStyle(Theme.quiet).frame(maxWidth: .infinity)
                }
            }
            .frame(height: 24)
            .accessibilityHidden(true)
            ForEach(weeks, id: \.first?.stored) { week in
                HStack(spacing: 0) {
                    ForEach(week, id: \.stored) { day in
                        let items = days[day.stored] ?? []
                        Group { if place.isNarrow { mark(day, items, isToday: day.stored == today) } else { cell(day, items, field, isToday: day.stored == today) } }
                            .modifier(ItemDrop(place: place, fills: true) { move($0, to: day, field) })
                    }
                }
                .overlay(alignment: .top) { Theme.hairline.opacity(0.7).frame(height: 0.5) }
            }
        }
    }

    private func number(_ day: DateStamp, isToday: Bool, isChosen: Bool = false) -> some View {
        Text("\(day.day)")
            .font(.footnote.weight(isToday ? .bold : .regular))
            .monospacedDigit()
            .foregroundStyle(isChosen ? Color.white : isToday ? Theme.accent : day.month == first.month ? Theme.ink : Theme.quiet.opacity(0.6))
            .frame(width: 26, height: 26)
            .background(isChosen ? Theme.accent : .clear, in: .circle)
    }

    private func said(_ day: DateStamp, _ items: [DatabaseItem]) -> String { "\(day.words()), \(items.isEmpty ? "nothing" : items.count == 1 ? "1 item" : "\(items.count) items")" }

    // MARK: With room for names

    private static let shown = 3

    private func cell(_ day: DateStamp, _ items: [DatabaseItem], _ field: Field, isToday: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                number(day, isToday: isToday)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)
            ForEach(items.prefix(items.count > Self.shown ? Self.shown - 1 : Self.shown)) { item in
                Button { place.sheet = .item(item.id) } label: { pill(item) }
                    .buttonStyle(.plain)
                    .contextMenu { ItemMenu(place: place, item: item, database: database) }
                    .draggable(DraggedItem(database: place.id, item: item.id))
            }
            if items.count > Self.shown {
                Menu("\(items.count - Self.shown + 1) more") { ForEach(items.dropFirst(Self.shown - 1)) { item in Button(item.title) { place.sheet = .item(item.id) } } }
                    .font(.caption)
                    .foregroundStyle(Theme.quiet)
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(maxWidth: .infinity)
        .frame(height: 112, alignment: .top)
        // Behind the items, so that a tap on one is only its own.
        .background { Color.clear.contentShape(.rect).onTapGesture { adding = day.stored } }
        .popover(isPresented: Binding { adding == day.stored } set: { if !$0 { adding = nil } }) {
            VStack(alignment: .leading, spacing: 0) {
                Text(day.words()).font(.footnote).foregroundStyle(Theme.quiet).padding(.top, 12)
                AddLine(place: place, database: database, prompt: "New item", extra: [field.id: .string(day.stored)], focusesAtOnce: true) { adding = nil }
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(width: 300)
            .presentationCompactAdaptation(.popover)
        }
        .overlay(alignment: .trailing) { Theme.hairline.opacity(0.4).frame(width: 0.5) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(said(day, items))
        .accessibilityAction(named: "Add an item") { adding = day.stored }
    }

    private func pill(_ item: DatabaseItem) -> some View {
        let color = place.arrangement.columnField(in: database).flatMap { $0.choice(id: item[$0.id]?.string) }?.color.tint ?? Theme.accent, isDone = place.isDone(item)
        return Text(item.title)
            .font(.caption)
            .lineLimit(1)
            .strikethrough(isDone, color: Theme.quiet)
            .foregroundStyle(isDone ? Theme.quiet : Theme.ink)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background(color.opacity(0.16), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
    }

    // MARK: Without

    private func mark(_ day: DateStamp, _ items: [DatabaseItem], isToday: Bool) -> some View {
        let isChosen = day.stored == place.day.stored
        return Button { place.day = day } label: {
            VStack(spacing: 2) {
                number(day, isToday: isToday, isChosen: isChosen)
                HStack(spacing: 3) { ForEach(items.prefix(3)) { item in Circle().fill(place.isDone(item) ? Theme.quiet.opacity(0.5) : Theme.accent).frame(width: 5, height: 5) } }.frame(height: 6)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(said(day, items))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func chosenDay(_ days: [String: [DatabaseItem]], _ field: Field) -> some View {
        let items = days[place.day.stored] ?? []
        return VStack(alignment: .leading, spacing: 0) {
            Text(place.day.brief).font(.subheadline.weight(.semibold)).padding(.top, 8).padding(.bottom, 2).accessibilityAddTraits(.isHeader)
            ForEach(items) { ItemRow(place: place, database: database, item: $0) }
            AddLine(place: place, database: database, prompt: "Add to this day", extra: [field.id: .string(place.day.stored)]).id(place.day.stored)
        }
    }

    // MARK: Without a date

    @ViewBuilder private func dateless(_ items: [DatabaseItem], _ field: Field) -> some View {
        if !items.isEmpty {
            Button { place.showsDateless.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(place.showsDateless ? 90 : 0))
                    Text("Without a date").foregroundStyle(Theme.ink)
                    Text("\(items.count)").monospacedDigit()
                }
                .foregroundStyle(Theme.quiet)
                .frame(height: 38)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if place.showsDateless { VStack(spacing: 0) { ForEach(ShowAll.first(items, in: place)) { ItemRow(place: place, database: database, item: $0) } } }
        }
    }

    /// To another day, at the same time.
    private func move(_ id: UUID, to day: DateStamp, _ field: Field) {
        let minutes = place.item(id)?[field.id]?.string.flatMap(DateStamp.init)?.minutes
        place.set(.string((DateStamp(year: day.year, month: day.month, day: day.day, minutes: minutes) ?? day).stored), field, of: id)
    }
}
