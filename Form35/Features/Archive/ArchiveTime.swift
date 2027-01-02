import Foundation

/// Zeitraum, auf den das Archiv eingegrenzt ist.
enum ArchivePeriod: Hashable, Sendable {
    case all
    case month(year: Int, month: Int)
}

/// Ordnung des Archivs nach Zeit: welche Zeiträume es gibt und wie die Aufnahmen darin gegliedert sind.
enum ArchiveTime {
    private static let locale = Locale(identifier: "de_DE")

    /// Alles, danach jeder Monat mit Aufnahmen, der jüngste zuerst.
    static func periods(_ shots: [ShotRecord], calendar: Calendar = .current) -> [ArchivePeriod] {
        var seen = Set<ArchivePeriod>()
        var months: [ArchivePeriod] = []
        for shot in shots.sorted(by: { $0.capturedAt > $1.capturedAt }) {
            let period = month(of: shot.capturedAt, calendar: calendar)
            if seen.insert(period).inserted { months.append(period) }
        }
        return [.all] + months
    }

    static func month(of date: Date, calendar: Calendar = .current) -> ArchivePeriod {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return .month(year: parts.year ?? 0, month: parts.month ?? 0)
    }

    static func contains(_ period: ArchivePeriod, _ date: Date, calendar: Calendar = .current) -> Bool {
        period == .all || month(of: date, calendar: calendar) == period
    }

    /// „Alle Aufnahmen“ oder „Januar 2027“.
    static func title(_ period: ArchivePeriod) -> String {
        guard case .month(let year, let month) = period else { return "Alle Aufnahmen" }
        return monthName(month, short: false) + " \(year)"
    }

    /// Kurzform für die Skala: „Alles“ oder „Jan 27“.
    static func shortTitle(_ period: ArchivePeriod) -> String {
        guard case .month(let year, let month) = period else { return "Alles" }
        return monthName(month, short: true) + String(format: " %02d", year % 100)
    }

    private static func monthName(_ month: Int, short: Bool) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        let names = (short ? formatter.shortStandaloneMonthSymbols : formatter.standaloneMonthSymbols) ?? []
        guard names.indices.contains(month - 1) else { return "\(month)" }
        return names[month - 1].replacingOccurrences(of: ".", with: "")
    }

    /// Ein Abschnitt der Übersicht: ein Monat oder, innerhalb eines Monats, ein Tag.
    struct Section: Identifiable {
        let id: String
        let title: String
        let shots: [ShotRecord]
    }

    /// Gliedert die Aufnahmen, die jüngste zuerst. Über alles hinweg nach Monaten, in einem Monat nach Tagen.
    static func sections(_ shots: [ShotRecord], byDay: Bool, calendar: Calendar = .current) -> [Section] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = byDay ? "d. MMMM" : "LLLL yyyy"
        var result: [(key: DateComponents, title: String, shots: [ShotRecord])] = []
        let units: Set<Calendar.Component> = byDay ? [.year, .month, .day] : [.year, .month]
        for shot in shots.sorted(by: { $0.capturedAt > $1.capturedAt }) {
            let key = calendar.dateComponents(units, from: shot.capturedAt)
            if result.last?.key == key {
                result[result.count - 1].shots.append(shot)
            } else {
                result.append((key, formatter.string(from: shot.capturedAt), [shot]))
            }
        }
        return result.map { entry in
            Section(id: "\(entry.key.year ?? 0)-\(entry.key.month ?? 0)-\(entry.key.day ?? 0)", title: entry.title, shots: entry.shots)
        }
    }
}
