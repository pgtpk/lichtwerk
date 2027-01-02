import Foundation

/// Ein Zeitraum aus der Suche, mit lesbarem Namen. Das Ende gehört nicht mehr dazu.
struct DateSpan: Hashable, Sendable {
    let start: Date
    let end: Date
    let label: String

    func contains(_ date: Date) -> Bool { date >= start && date < end }
}

/// Ein Baustein der Suche: ein Tag (oder Album) oder ein Zeitraum. Mehrere Bausteine gelten gemeinsam.
enum SearchToken: Hashable, Identifiable, Sendable {
    case tag(String)
    case span(DateSpan)

    var id: String {
        switch self {
        case .tag(let name): "tag:" + name.lowercased()
        case .span(let span): "span:\(span.start.timeIntervalSince1970)-\(span.end.timeIntervalSince1970)"
        }
    }

    var label: String {
        switch self {
        case .tag(let name): name
        case .span(let span): span.label
        }
    }

    var isDate: Bool {
        if case .span = self { return true }
        return false
    }
}

/// Die Suche im Archiv: versteht Tags und Daten. „31.12.2026“, „Dezember 2026“, „2026“, „gestern“
/// und Zeiträume wie „Dezember 2026 bis Januar 2027“ werden als Zeit gelesen, alles andere als Tag.
enum ArchiveSearch {
    private static let months: [String: Int] = [
        "januar": 1, "jan": 1, "februar": 2, "feb": 2, "märz": 3, "maerz": 3, "mär": 3, "mrz": 3, "april": 4, "apr": 4,
        "mai": 5, "juni": 6, "jun": 6, "juli": 7, "jul": 7, "august": 8, "aug": 8, "september": 9, "sep": 9, "sept": 9,
        "oktober": 10, "okt": 10, "november": 11, "nov": 11, "dezember": 12, "dez": 12
    ]
    private static let monthNames = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    private static let shortNames = ["Jan", "Feb", "Mär", "Apr", "Mai", "Jun", "Jul", "Aug", "Sep", "Okt", "Nov", "Dez"]

    /// Liest eine Eingabe als Datum oder Zeitraum. `nil`, wenn sie keines ist.
    static func parseDate(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> DateSpan? {
        let clean = text.lowercased().replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-")
            .trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return nil }
        for separator in [" bis ", " - ", "-"] {
            let parts = clean.components(separatedBy: separator)
            guard parts.count == 2,
                  let from = single(parts[0], now: now, calendar: calendar),
                  let to = single(parts[1], now: now, calendar: calendar), from.start < to.end
            else { continue }
            return DateSpan(start: from.start, end: to.end, label: short(from.label) + " – " + short(to.label))
        }
        return single(clean, now: now, calendar: calendar)
    }

    /// Kürzt Monatsnamen für die Anzeige eines Zeitraums: „Dezember 2026“ wird „Dez 2026“.
    private static func short(_ label: String) -> String {
        var result = label
        for (index, name) in monthNames.enumerated() { result = result.replacingOccurrences(of: name, with: shortNames[index]) }
        return result
    }

    private enum Part {
        case number(Int)
        case month(Int)
    }

    private static func single(_ raw: String, now: Date, calendar: Calendar) -> DateSpan? {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let today = calendar.startOfDay(for: now)
        if text == "heute" { return day(today, label: "Heute", calendar: calendar) }
        if text == "gestern", let date = calendar.date(byAdding: .day, value: -1, to: today) {
            return day(date, label: "Gestern", calendar: calendar)
        }
        var parts: [Part] = []
        for word in text.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "/" || $0 == "," }) {
            if let number = Int(word) {
                parts.append(.number(number))
            } else if let month = months[String(word)] {
                parts.append(.month(month))
            } else {
                return nil
            }
        }
        let thisYear = calendar.component(.year, from: now)
        func year(_ value: Int) -> Int { value < 100 ? 2000 + value : value }

        switch parts.count {
        case 1:
            if case .number(let value) = parts[0], value >= 1900, value <= 2200 {
                return span(from: DateComponents(year: value, month: 1, day: 1), adding: .year, label: "\(value)", calendar: calendar)
            }
            if case .month(let month) = parts[0] {
                // Ohne Jahr: der jüngste solche Monat, der nicht in der Zukunft liegt.
                let current = calendar.component(.month, from: now)
                return monthSpan(month, month > current ? thisYear - 1 : thisYear, calendar: calendar)
            }
        case 2:
            switch (parts[0], parts[1]) {
            case (.month(let month), .number(let value)):
                return monthSpan(month, year(value), calendar: calendar)
            case (.number(let month), .number(let value)) where value >= 1000:
                return monthSpan(month, value, calendar: calendar)
            case (.number(let dayNumber), .number(let month)):
                return daySpan(dayNumber, month, thisYear, calendar: calendar)
            case (.number(let dayNumber), .month(let month)):
                return daySpan(dayNumber, month, thisYear, calendar: calendar)
            default:
                break
            }
        case 3:
            if case .number(let dayNumber) = parts[0], case .number(let value) = parts[2] {
                switch parts[1] {
                case .number(let month), .month(let month):
                    return daySpan(dayNumber, month, year(value), calendar: calendar)
                }
            }
        default:
            break
        }
        return nil
    }

    private static func monthSpan(_ month: Int, _ year: Int, calendar: Calendar) -> DateSpan? {
        guard (1...12).contains(month) else { return nil }
        return span(from: DateComponents(year: year, month: month, day: 1), adding: .month,
                    label: "\(monthNames[month - 1]) \(year)", calendar: calendar)
    }

    private static func daySpan(_ dayNumber: Int, _ month: Int, _ year: Int, calendar: Calendar) -> DateSpan? {
        guard (1...12).contains(month), (1...31).contains(dayNumber),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: dayNumber)),
              calendar.component(.day, from: date) == dayNumber
        else { return nil }
        return day(date, label: "\(dayNumber). \(shortNames[month - 1]) \(year)", calendar: calendar)
    }

    private static func day(_ date: Date, label: String, calendar: Calendar) -> DateSpan? {
        guard let end = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return DateSpan(start: date, end: end, label: label)
    }

    private static func span(from components: DateComponents, adding unit: Calendar.Component, label: String, calendar: Calendar) -> DateSpan? {
        guard let start = calendar.date(from: components), let end = calendar.date(byAdding: unit, value: 1, to: start) else { return nil }
        return DateSpan(start: start, end: end, label: label)
    }

    /// Macht aus einer Eingabe einen Baustein: ein Datum, wenn sie eines ist, sonst ein Tag.
    static func token(for text: String, now: Date = Date(), calendar: Calendar = .current) -> SearchToken? {
        if let span = parseDate(text, now: now, calendar: calendar) { return .span(span) }
        return ShotTags.clean(text).map(SearchToken.tag)
    }

    /// Ob eine Aufnahme zu allen Bausteinen und zur laufenden Eingabe passt.
    static func matches(_ shot: ShotRecord, tokens: [SearchToken], draft: String = "", profiles: ProfileLibrary,
                        now: Date = Date(), calendar: Calendar = .current) -> Bool {
        for token in tokens {
            switch token {
            case .tag(let name):
                if !ShotTags.has(name, shot: shot, profiles: profiles) { return false }
            case .span(let span):
                if !span.contains(shot.capturedAt) { return false }
            }
        }
        if let span = parseDate(draft, now: now, calendar: calendar) { return span.contains(shot.capturedAt) }
        return ShotTags.matches(draft, shot: shot, profiles: profiles)
    }

    /// Fügt einen Baustein hinzu, sofern er noch nicht gesetzt ist.
    static func adding(_ token: SearchToken, to tokens: [SearchToken]) -> [SearchToken] {
        tokens.contains { $0.id == token.id } ? tokens : tokens + [token]
    }
}
