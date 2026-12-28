import Foundation

/// Dokumentdatum als „2026-12-27“, so wie Paperless es annimmt. Bewusst Text
/// statt `Date`: Ein Datum ohne Uhrzeit darf keine Zeitzone verschieben.
public enum DocumentDate {
    private static let calendar = Calendar(identifier: .gregorian)

    /// Schreibweise eines Datums. Deutsch und Polnisch schreiben 27.12.2026, Englisch je nach
    /// Region 27/12/2026 oder 12/27/2026. Danach richtet sich auch, wie „3/4“ gelesen wird.
    public enum Style: Sendable {
        case dots, dayFirst, monthFirst

        /// Aus Sprache der App und Region des Macs. Ohne App-Paket (Tests) immer mit Punkten.
        public static let current = Style(language: Bundle.main.localizations.contains("de")
            ? Bundle.main.preferredLocalizations.first : nil, region: .current)

        init(language: String?, region: Locale) {
            guard language == "en" else { self = .dots; return }
            let order = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: region) ?? ""
            guard let day = order.firstIndex(of: "d"), let month = order.firstIndex(of: "M") else { self = .dayFirst; return }
            self = month < day ? .monthFirst : .dayFirst
        }

        var pattern: String {
            switch self {
            case .dots: return "dd.MM.yyyy"
            case .dayFirst: return "dd/MM/yyyy"
            case .monthFirst: return "MM/dd/yyyy"
            }
        }
    }

    /// Versteht „27.12.2026“, „27.12.26“, „27.12.“, „27122026“ und „2026-12-27“.
    /// Ohne Jahr ist der letzte solche Tag gemeint, nie einer in der Zukunft.
    public static func parse(_ input: String, today: Date = Date(), style: Style = .current) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && ($0.isNumber || ".-/ ".contains($0)) }) else { return nil }
        var parts = text.split { !$0.isNumber }.map(String.init)
        if parts.count == 1, [6, 8].contains(text.count), text == parts[0] {
            parts = [String(text.prefix(2)), String(text.dropFirst(2).prefix(2)), String(text.dropFirst(4))]
        }
        if parts.count == 3, parts[0].count == 4 {
            parts.reverse() // 2026-12-27
        } else if style == .monthFirst, parts.count > 1, !text.contains(".") { // mit Punkten steht der Tag immer vorn
            parts.swapAt(0, 1)
        }
        guard (2...3).contains(parts.count), parts[0].count <= 2, parts[1].count <= 2,
              let day = Int(parts[0]), let month = Int(parts[1]) else { return nil }

        let now = calendar.dateComponents([.year, .month, .day], from: today)
        guard let thisYear = now.year, let thisMonth = now.month, let thisDay = now.day else { return nil }
        guard parts.count == 3 else {
            let isAhead = (month, day) > (thisMonth, thisDay)
            return iso(year: isAhead ? thisYear - 1 : thisYear, month: month, day: day)
        }
        guard var year = Int(parts[2]) else { return nil }
        switch parts[2].count {
        case 2:
            year += 2000
            if year > thisYear + 10 { year -= 100 } // „98“ ist 1998
        case 4: break
        default: return nil
        }
        return iso(year: year, month: month, day: day)
    }

    /// „2026-12-27“ (auch mit Uhrzeit dahinter) → „27.12.2026“
    public static func display(_ iso: String?, style: Style = .current) -> String? {
        guard let parts = iso?.prefix(10).split(separator: "-"), parts.count == 3 else { return nil }
        switch style {
        case .dots: return "\(parts[2]).\(parts[1]).\(parts[0])"
        case .dayFirst: return "\(parts[2])/\(parts[1])/\(parts[0])"
        case .monthFirst: return "\(parts[1])/\(parts[2])/\(parts[0])"
        }
    }

    /// Für den Kalender: mittags, damit die Zeitumstellung nichts verschiebt.
    public static func date(_ iso: String?) -> Date? {
        guard let parts = iso?.prefix(10).split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    public static func iso(_ date: Date) -> String? {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return iso(year: year, month: month, day: day)
    }

    private static func iso(year: Int, month: Int, day: Int) -> String? {
        guard (1800...2200).contains(year),
              DateComponents(calendar: calendar, year: year, month: month, day: day).isValidDate else { return nil }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
}
