import Forme
import FormeModel
import Foundation

/// What a line such as "Lab report fri #physics" says about a new item.
struct QuickAdd: Equatable {
    /// One thing understood, and the words it came from.
    struct Part: Identifiable, Equatable {
        var field: String
        /// As it's shown before the item is added.
        var title: String
        var words: String
        fileprivate var meaning: Meaning
        var id: String { "\(field)|\(words)" }
    }

    fileprivate enum Meaning: Equatable { case value(JSONValue), choice(String) }

    private(set) var name: String
    private(set) var parts: [Part] = []

    /// - Parameter ignoring: Words that were taken for something and shouldn't be, so stay in the name.
    init(_ line: String, for database: Database, ignoring: Set<String> = [], reader: DateReader = DateReader()) {
        var words = line.split(whereSeparator: \.isWhitespace).map(String.init), parts: [Part] = []
        let tags = database.first(.choices), choices = database.shown.filter { $0.kind?.hasChoices == true }
        // "#doing" is a status if there's one called that, and otherwise a tag.
        words.removeAll { word in
            guard word.hasPrefix("#"), word.count > 1, !ignoring.contains(word) else { return false }
            let name = String(word.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ",.;"))
            func matches(_ choice: Choice) -> Bool { choice.name.isSame(as: name) || choice.name.replacingOccurrences(of: " ", with: "").isSame(as: name) || choice.name.replacingOccurrences(of: " ", with: "-").isSame(as: name) }
            let known = choices.lazy.compactMap { field in field.choices.first(where: matches).map { (field, $0.name) } }.first
            guard !name.isEmpty, let (field, choice) = known ?? tags.map({ ($0, name) }) else { return false }
            if !parts.contains(where: { $0.field == field.id && (field.kind == .choice || $0.title.isSame(as: choice)) }) { parts.append(Part(field: field.id, title: choice, words: word, meaning: .choice(choice))) }
            return true
        }
        if let link = database.first(.link), let index = words.firstIndex(where: { word in ["http://", "https://"].contains { word.lowercased().hasPrefix($0) } && !ignoring.contains(word) }), URL(string: words[index]) != nil, words.count > 1 {
            parts.append(Part(field: link.id, title: words[index], words: words[index], meaning: .value(.string(words[index]))))
            words.remove(at: index)
        }
        if let field = database.first(.date), let (stamp, count) = Self.date(atEndOf: words, reader) {
            let said = words.suffix(count).joined(separator: " ")
            if !ignoring.contains(said) {
                parts.append(Part(field: field.id, title: stamp.brief, words: said, meaning: .value(.string(stamp.stored))))
                words.removeLast(count)
            }
        }
        (name, self.parts) = (words.joined(separator: " "), parts)
    }

    /// Only at the end, where people put them: "Enjoy the sun on Friday" has one date and not two.
    private static func date(atEndOf words: [String], _ reader: DateReader) -> (DateStamp, Int)? {
        for count in stride(from: min(words.count - 1, 5), through: 1, by: -1) {
            var said = words.suffix(count).map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.")) }
            if said.count > 1, ["on", "by", "due", "for", "at"].contains(said[0]) { said.removeFirst() }
            var minutes: Int?
            if said.count > 1, let time = time(said[said.count - 1]) {
                minutes = time
                said.removeLast()
                if said.count > 1, said.last == "at" { said.removeLast() }
            }
            guard let day = day(said, reader) else { continue }
            return (minutes.flatMap { DateStamp(year: day.year, month: day.month, day: day.day, minutes: $0) } ?? day, count)
        }
        return nil
    }

    /// Stricter than a date menu, which offers a guess for every letter typed.
    private static func day(_ words: [String], _ reader: DateReader) -> DateStamp? {
        let said = words.joined(separator: " ")
        switch words.count {
        case 1:
            if said.wholeMatch(of: /\d{4}-\d{1,2}-\d{1,2}|\d{1,2}\/\d{1,2}(\/\d{2,4})?/) == nil {
                guard said.count >= 3, said.allSatisfy(\.isLetter) else { return nil }
                if ["tmrw", "tmw"].contains(said) { return reader.suggestions(for: "tomorrow").first?.stamp }
                // A month alone, or "now", isn't a day.
                let found = reader.suggestions(for: said).first { !$0.title.contains(" ") && $0.stamp.minutes == nil }
                guard let found, found.title.isSame(as: said) || (3...5 ~= said.count && found.isWeekday) else { return nil }
                return found.stamp
            }
        case 2 where ["next", "last", "this"].contains(words[0]):
            guard words[1].count >= 3 else { return nil }
            if words[0] == "this" { return day([words[1]], reader).flatMap { _ in reader.suggestions(for: words[1]).first { $0.isWeekday }?.stamp } }
            return reader.suggestions(for: said).first { $0.title.contains(" ") }?.stamp
        case 2, 3, 4:
            let parts = words.filter { !["of", "the"].contains($0) }
            guard parts.contains(where: { $0.first?.isNumber == true }), parts.contains(where: { $0.count >= 3 && $0.allSatisfy(\.isLetter) }),
                  parts.allSatisfy({ $0.first?.isNumber == true || $0.allSatisfy(\.isLetter) }) else { return nil }
        default: return nil
        }
        return reader.suggestions(for: said).first?.stamp
    }

    private static func time(_ word: String) -> Int? {
        guard let match = word.wholeMatch(of: /(\d{1,2})(?:[:.](\d{2}))?(am|pm)?/), match.2 != nil || match.3 != nil, var hour = Int(match.1) else { return nil }
        let minute = match.2.flatMap { Int($0) } ?? 0
        if let half = match.3 {
            guard 1...12 ~= hour else { return nil }
            hour = hour % 12 + (half == "pm" ? 12 : 0)
        }
        return hour < 24 && minute < 60 ? hour * 60 + minute : nil
    }

    /// Adds the item, with what it says going before what's usual where it's added.
    @discardableResult
    func add(to draft: inout DatabaseDraft, with usual: [String: JSONValue] = [:], after previous: UUID? = nil) -> UUID {
        var values = usual
        if !name.isEmpty { values[Field.name] = .string(name) }
        var said: Set<String> = []
        for part in parts {
            let value: JSONValue
            switch part.meaning {
            case .value(let known): value = known
            case .choice(let name):
                guard let id = draft.choice(named: name, in: part.field) else { continue }
                value = .string(id)
            }
            if draft.database[part.field]?.kind == .choices {
                let others = values[part.field].choiceIDs.map(JSONValue.string)
                values[part.field] = .array(others.contains(value) ? others : others + [value])
            } else if said.insert(part.field).inserted {
                values[part.field] = value
            }
        }
        return draft.add(values, after: previous)
    }
}

private extension DateSuggestion {
    /// "Friday", and not "Today".
    var isWeekday: Bool {
        guard !title.contains(" ") else { return false }
        let calendar = Calendar(identifier: .gregorian)
        return (calendar.weekdaySymbols + Calendar.current.standaloneWeekdaySymbols + ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]).contains { $0.isSame(as: title) }
    }
}
