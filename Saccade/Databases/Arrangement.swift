import FormeModel
import Foundation

/// How items are shown in one place: as what, in which order, and which of them.
struct Arrangement: Codable, Hashable, Sendable {
    enum Layout: String, Codable, CaseIterable, Sendable {
        case table, list, board, calendar

        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .table: "tablecells"
            case .list: "list.bullet"
            case .board: "rectangle.split.3x1"
            case .calendar: "calendar"
            }
        }
    }

    struct Sort: Codable, Hashable, Sendable {
        var field: String
        var isDescending = false
    }

    var layout = Layout.table
    /// Nil for the order they've been put in.
    var sort: Sort?
    var filters: [ItemFilter] = []
    /// Fields left out of sight.
    var hidden: Set<String> = []
    /// The field whose choices are a board's columns, if it isn't the first that could be.
    var columns: String?
    /// The field that puts items on a calendar, if it isn't the first that could be.
    var day: String?
    /// How wide a table's columns are, where they've been changed.
    var widths: [String: Double] = [:]

    init(_ layout: Layout = .table) { self.layout = layout }

    private enum Key: String, CodingKey { case layout, sort, filters, hidden, columns, day, widths }

    /// What a newer version of the app put there and this one doesn't know is left out.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        layout = (try? values.decode(Layout.self, forKey: .layout)) ?? .table
        sort = try? values.decode(Sort.self, forKey: .sort)
        filters = (try? values.decode([Lossy<ItemFilter>].self, forKey: .filters))?.compactMap(\.value) ?? []
        hidden = (try? values.decode(Set<String>.self, forKey: .hidden)) ?? []
        columns = try? values.decode(String.self, forKey: .columns)
        day = try? values.decode(String.self, forKey: .day)
        widths = (try? values.decode([String: Double].self, forKey: .widths)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(layout, forKey: .layout)
        try values.encodeIfPresent(sort, forKey: .sort)
        if !filters.isEmpty { try values.encode(filters, forKey: .filters) }
        if !hidden.isEmpty { try values.encode(hidden.sorted(), forKey: .hidden) }
        try values.encodeIfPresent(columns, forKey: .columns)
        try values.encodeIfPresent(day, forKey: .day)
        if !widths.isEmpty { try values.encode(widths, forKey: .widths) }
    }

    private struct Lossy<Value: Decodable>: Decodable {
        var value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// To keep in a document's block.
    init(_ value: JSONValue?) { self = value.flatMap { try? LibraryDisk.decoder.decode(Arrangement.self, from: LibraryDisk.encoder.encode($0)) } ?? Arrangement() }
    var stored: JSONValue { (try? LibraryDisk.decoder.decode(JSONValue.self, from: LibraryDisk.encoder.encode(self))) ?? .null }
}

/// Lets through the items with a certain value.
struct ItemFilter: Codable, Hashable, Sendable {
    enum Test: String, Codable, Sendable, CaseIterable {
        /// Has one of these choices, or has none of them.
        case isAny, isNone
        case contains
        case isEmpty, isFilled
        case isOn, isOff
        case isPast, isToday, isThisWeek, isNextWeek, isThisMonth
        case atLeast, atMost

        var title: String {
            switch self {
            case .isAny: "is"
            case .isNone: "is not"
            case .contains: "contains"
            case .isEmpty: "is empty"
            case .isFilled: "isn’t empty"
            case .isOn: "is ticked"
            case .isOff: "isn’t ticked"
            case .isPast: "is before today"
            case .isToday: "is today"
            case .isThisWeek: "is this week"
            case .isNextWeek: "is next week"
            case .isThisMonth: "is this month"
            case .atLeast: "is at least"
            case .atMost: "is at most"
            }
        }

        /// Whether it needs something to compare with.
        var takesValue: Bool { [.isAny, .isNone, .contains, .atLeast, .atMost].contains(self) }
    }

    var field: String
    var test: Test
    /// Ids of choices, words, or a number.
    var value: JSONValue?

    init(_ field: String, _ test: Test, _ value: JSONValue? = nil) { (self.field, self.test, self.value) = (field, test, value) }

    static func tests(for kind: Field.Kind?) -> [Test] {
        switch kind {
        case .choice, .choices: [.isAny, .isNone, .isEmpty, .isFilled]
        case .date: [.isPast, .isToday, .isThisWeek, .isNextWeek, .isThisMonth, .isEmpty, .isFilled]
        case .tick: [.isOff, .isOn]
        case .number: [.atLeast, .atMost, .isEmpty, .isFilled]
        case .text, .link: [.contains, .isEmpty, .isFilled]
        case .note, nil: [.isEmpty, .isFilled]
        }
    }

    /// One still being filled in lets everything through.
    var isReady: Bool {
        guard test.takesValue else { return true }
        return switch value {
        case .array(let ids)?: !ids.isEmpty
        case .string(let words)?: !words.isEmpty
        case .number?: true
        default: false
        }
    }

    func lets(_ item: DatabaseItem, _ field: Field, today: DateStamp) -> Bool {
        let has = item[field.id]
        func isIn(_ days: Range<Int>, from start: DateStamp) -> Bool {
            guard let date = has?.string.flatMap(DateStamp.init)?.dateOnly else { return false }
            return start.adding(days: days.lowerBound).stored <= date.stored && date.stored < start.adding(days: days.upperBound).stored
        }
        guard isReady else { return true }
        switch test {
        case .isAny, .isNone:
            let wanted = Set((value?.array ?? []).compactMap(\.string)).filter { field.choice(id: $0) != nil }
            // The choice it was about has gone.
            guard !wanted.isEmpty else { return true }
            return has.choiceIDs.contains(where: wanted.contains) == (test == .isAny)
        case .contains: return has?.string?.localizedCaseInsensitiveContains(value?.string ?? "") == true
        case .isEmpty: return has.isBlank
        case .isFilled: return !has.isBlank
        case .isOn: return has?.bool == true
        case .isOff: return has?.bool != true
        case .isPast: return has?.string.flatMap(DateStamp.init).map { $0.dateOnly.stored < today.stored } ?? false
        case .isToday: return isIn(0..<1, from: today)
        case .isThisWeek: return isIn(0..<7, from: today.startOfWeek)
        case .isNextWeek: return isIn(7..<14, from: today.startOfWeek)
        case .isThisMonth: return has?.string.map { $0.prefix(7) == today.stored.prefix(7) } ?? false
        case .atLeast: return has?.number.map { $0 >= value?.number ?? 0 } ?? false
        case .atMost: return has?.number.map { $0 <= value?.number ?? 0 } ?? false
        }
    }

    /// What an item needs for this to let it through, if there's one obvious thing.
    var suggestion: JSONValue? {
        switch test {
        case .isAny: value?.array?.first
        case .isOn: .bool(true)
        case .isToday, .isThisWeek, .isThisMonth: .string(DateStamp(Date.now).stored)
        case .isNextWeek: .string(DateStamp(Date.now).startOfWeek.adding(days: 7).stored)
        default: nil
        }
    }
}

extension JSONValue? {
    var isBlank: Bool {
        switch self {
        case nil, .null?: true
        case .string(let words)?: words.isEmpty
        case .array(let values)?: values.isEmpty
        case .bool(let isOn)?: !isOn
        default: false
        }
    }

    /// The choices a value stands for, whether the field takes one or several.
    var choiceIDs: [String] { self?.array?.compactMap(\.string) ?? self?.string.map { [$0] } ?? [] }
}

extension DateStamp {
    /// Without the time.
    var dateOnly: DateStamp { minutes == nil ? self : DateStamp(year: year, month: month, day: day) ?? self }

    var startOfWeek: DateStamp { adding(days: -((weekday - Calendar.current.firstWeekday + 7) % 7)) }
}

// MARK: - Which items, in which order

extension Arrangement {
    func fields(of database: Database) -> [Field] { database.shown.filter { $0.isName || !hidden.contains($0.id) } }

    func columnField(in database: Database) -> Field? { database[columns].flatMap { $0.kind == .choice ? $0 : nil } ?? database.first(.choice) }
    func dayField(in database: Database) -> Field? { database[day].flatMap { $0.kind == .date ? $0 : nil } ?? database.first(.date) }

    func activeFilters(in database: Database) -> [ItemFilter] { filters.filter { $0.isReady && database[$0.field] != nil } }

    /// The items to show, in order. `title` finds the name of a note that's linked to.
    func items(of database: Database, from all: some Sequence<DatabaseItem>, today: DateStamp = DateStamp(Date.now), title: (UUID) -> String? = { _ in nil }) -> [DatabaseItem] {
        let tests = activeFilters(in: database).compactMap { filter in database[filter.field].map { (filter, $0) } }
        let found = all.filter { item in !item.isDeleted && tests.allSatisfy { $0.0.lets(item, $0.1, today: today) } }
        guard let sort, let field = database[sort.field] else { return found.sorted(by: Self.inOrder) }
        // Those without a value come last either way.
        let keyed = found.map { (item: $0, key: SortKey($0[field.id], field, title: title)) }
        return keyed.sorted { a, b in
            switch (a.key, b.key) {
            case (nil, nil): return Self.inOrder(a.item, b.item)
            case (nil, _): return false
            case (_, nil): return true
            case (let x?, let y?):
                let order = x.compared(to: y)
                if order == .orderedSame { return Self.inOrder(a.item, b.item) }
                return (order == .orderedAscending) != sort.isDescending
            }
        }.map(\.item)
    }

    static func inOrder(_ a: DatabaseItem, _ b: DatabaseItem) -> Bool { (a.order, a.id.uuidString) < (b.order, b.id.uuidString) }

    /// What a new item needs to be let through by the filters here.
    func suggestions(in database: Database) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for filter in activeFilters(in: database) {
            guard let field = database[filter.field], result[field.id] == nil, let value = filter.suggestion else { continue }
            result[field.id] = field.kind == .choices ? .array([value]) : value
        }
        return result
    }
}

private enum SortKey {
    case number(Double), words(String)

    init?(_ value: JSONValue?, _ field: Field, title: (UUID) -> String?) {
        guard field.kind == .tick || !value.isBlank else { return nil }
        switch field.kind {
        case .number: guard let number = value?.number else { return nil }; self = .number(number)
        case .tick: self = .number(value?.bool == true ? 1 : 0)
        case .choice, .choices:
            let order = field.choices.map(\.id)
            guard let first = value.choiceIDs.compactMap({ order.firstIndex(of: $0) }).min() else { return nil }
            self = .number(Double(first))
        case .note: self = .words(value?.string.flatMap(UUID.init).flatMap(title) ?? "")
        default: guard let words = value?.string else { return nil }; self = .words(words)
        }
    }

    func compared(to other: SortKey) -> ComparisonResult {
        switch (self, other) {
        case (.number(let a), .number(let b)): a < b ? .orderedAscending : a > b ? .orderedDescending : .orderedSame
        case (.words(let a), .words(let b)): a.localizedStandardCompare(b)
        default: .orderedSame
        }
    }
}
