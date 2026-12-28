import Foundation

// MARK: - Aussehen

/// Stempelfarbe als RGB, 0…1.
public struct StampColor: Codable, Equatable, Hashable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let red = StampColor(red: 0.80, green: 0.10, blue: 0.12)
    public static let blue = StampColor(red: 0.10, green: 0.25, blue: 0.70)
    public static let green = StampColor(red: 0.10, green: 0.50, blue: 0.20)
    public static let purple = StampColor(red: 0.45, green: 0.15, blue: 0.60)
    public static let black = StampColor(red: 0, green: 0, blue: 0)
}

public enum StampKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Text mit Rahmen, z. B. „BEZAHLT 26.12.2026“.
    case text
    /// Etikett mit QR-Code und fortlaufender Archivnummer, z. B. „ASN00042“.
    case asn

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .text: return String(localized: "Textstempel")
        case .asn: return String(localized: "ASN-Etikett mit QR-Code")
        }
    }
}

public enum StampBorder: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, single, double, rounded

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .none: return String(localized: "Kein Rahmen")
        case .single: return String(localized: "Einfach")
        case .double: return String(localized: "Doppelt")
        case .rounded: return String(localized: "Abgerundet")
        }
    }
}

/// Wo ein Stempel landet, wenn er aus der Palette angeklickt wird.
public enum StampPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeft, topCenter, topRight, center, bottomLeft, bottomCenter, bottomRight

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .topLeft: return String(localized: "Oben links")
        case .topCenter: return String(localized: "Oben Mitte")
        case .topRight: return String(localized: "Oben rechts")
        case .center: return String(localized: "Mitte")
        case .bottomLeft: return String(localized: "Unten links")
        case .bottomCenter: return String(localized: "Unten Mitte")
        case .bottomRight: return String(localized: "Unten rechts")
        }
    }
}

/// Alles, was das Aussehen eines Stempels bestimmt. Maße in Punkt (1/72 Zoll).
public struct StampStyle: Codable, Equatable, Hashable, Sendable {
    public var kind: StampKind
    public var color: StampColor
    public var border: StampBorder
    public var borderWidth: Double
    public var fontSize: Double
    public var bold: Bool
    /// Neigung in Grad, positiv = gegen den Uhrzeigersinn.
    public var rotation: Double
    /// Abstand zwischen Rahmen und Text.
    public var padding: Double

    public init(kind: StampKind = .text, color: StampColor = .red, border: StampBorder = .single,
                borderWidth: Double = 2, fontSize: Double = 14, bold: Bool = true,
                rotation: Double = 0, padding: Double = 5) {
        self.kind = kind
        self.color = color
        self.border = border
        self.borderWidth = borderWidth
        self.fontSize = fontSize
        self.bold = bold
        self.rotation = rotation
        self.padding = padding
    }
}

/// Der sichtbare Inhalt eines Stempels. Gleiche Gesichter sehen gleich aus,
/// daher taugt es als Schlüssel für zwischengespeicherte Bilder.
public struct StampFace: Codable, Equatable, Hashable, Sendable {
    public var style: StampStyle
    /// Textzeilen, getrennt durch Zeilenumbrüche. Beim ASN-Etikett die Zeile(n) unter der Nummer.
    public var text: String
    /// Inhalt des QR-Codes und große Zeile beim ASN-Etikett, z. B. „ASN00042“.
    public var code: String?

    public init(style: StampStyle, text: String, code: String? = nil) {
        self.style = style
        self.text = text
        self.code = code
    }

    public var lines: [String] {
        text.components(separatedBy: .newlines)
    }
}

// MARK: - Vorlage

/// Eintrag der Stempelpalette, einstellbar in den Einstellungen.
public struct StampTemplate: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    /// Text mit Platzhaltern, siehe `StampText`. Beim ASN-Etikett der Untertitel.
    public var text: String
    public var style: StampStyle
    public var position: StampPosition
    /// Abstand vom Seitenrand in Millimetern.
    public var margin: Double
    public var asnPrefix: String
    public var asnDigits: Int

    public init(id: UUID = UUID(), name: String, text: String, style: StampStyle,
                position: StampPosition = .topRight, margin: Double = 10,
                asnPrefix: String = "ASN", asnDigits: Int = 5) {
        self.id = id
        self.name = name
        self.text = text
        self.style = style
        self.position = position
        self.margin = margin
        self.asnPrefix = asnPrefix
        self.asnDigits = asnDigits
    }

    /// Text mit Platzhaltern, so wie er auf den Stempel kommt. Das ASN-Etikett
    /// trägt immer das Tagesdatum, auch ohne Platzhalter im Untertitel.
    public var sourceText: String {
        guard style.kind == .asn else { return text }
        let subtitle = StampText.normalized(text).trimmingCharacters(in: .whitespacesAndNewlines)
        if subtitle.contains("{datum}") { return subtitle }
        return subtitle.isEmpty ? "{datum}" : subtitle + "\n{datum}"
    }

    /// Das fertige Stempelbild für ein Datum, den Dokumenttyp und, beim ASN-Etikett, eine Nummer.
    public func face(date: Date = Date(), asn: Int? = nil, documentType: String? = nil) -> StampFace {
        let resolved = StampText.resolve(sourceText, date: date, documentType: documentType)
        switch style.kind {
        case .text:
            return StampFace(style: style, text: resolved)
        case .asn:
            return StampFace(style: style, text: resolved, code: ASN.code(asn ?? 0, prefix: asnPrefix, digits: asnDigits))
        }
    }

    /// Ein Stempel für die Seite, der seinen Text bei Änderung des Dokumenttyps nachzieht.
    public func place(x: Double, y: Double, date: Date = Date(), asn: Int? = nil, documentType: String? = nil) -> PlacedStamp {
        PlacedStamp(face: face(date: date, asn: asn, documentType: documentType), asn: asn, x: x, y: y,
                    source: sourceText, date: date)
    }

    /// Vorbelegung beim ersten Start und für „Standard wiederherstellen“.
    public static var defaults: [StampTemplate] {
        [
            StampTemplate(name: String(localized: "Eingang"), text: String(localized: "EINGEGANGEN\n{datum}"),
                          style: StampStyle(color: .blue, border: .rounded, borderWidth: 1.5, fontSize: 13),
                          position: .topCenter),
            StampTemplate(name: String(localized: "Bezahlt"), text: String(localized: "BEZAHLT\n{datum}"),
                          style: StampStyle(color: .red, border: .double, borderWidth: 1.5, fontSize: 16, rotation: 8),
                          position: .bottomRight, margin: 25),
            StampTemplate(name: String(localized: "Erledigt"), text: String(localized: "ERLEDIGT\n{datum}"),
                          style: StampStyle(color: .green, border: .single, borderWidth: 2, fontSize: 14),
                          position: .bottomRight, margin: 25),
            StampTemplate(name: String(localized: "Gebucht"), text: String(localized: "GEBUCHT\n{datum}"),
                          style: StampStyle(color: .purple, border: .single, borderWidth: 1.5, fontSize: 13),
                          position: .bottomLeft, margin: 25),
            StampTemplate(name: String(localized: "Kopie"), text: String(localized: "KOPIE"),
                          style: StampStyle(color: .red, border: .double, borderWidth: 2, fontSize: 22, rotation: 15),
                          position: .center),
            StampTemplate(name: "ASN", text: String(localized: "{dokumenttyp}"),
                          style: StampStyle(kind: .asn, color: .black, border: .none, borderWidth: 1,
                                            fontSize: 11, bold: false, padding: 4),
                          position: .topRight, margin: 8),
        ]
    }
}

// MARK: - Platzierter Stempel

/// Ein Stempel auf einer Seite. Das Aussehen ist eine Kopie der Vorlage, damit
/// spätere Änderungen an der Vorlage bereits gestempelte Seiten nicht verändern.
public struct PlacedStamp: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var face: StampFace
    /// Archivnummer, falls es ein ASN-Etikett ist.
    public var asn: Int?
    /// Mittelpunkt relativ zur sichtbaren (gedrehten) Seite, 0…1, Ursprung oben links.
    public var x: Double
    public var y: Double
    /// Text mit Platzhaltern und Stempeldatum. Solange gesetzt, folgt der Text
    /// dem Dokumenttyp; wer den Text von Hand ändert, setzt es auf nil.
    public var source: String?
    public var date: Date?

    public init(id: UUID = UUID(), face: StampFace, asn: Int? = nil, x: Double, y: Double,
                source: String? = nil, date: Date? = nil) {
        self.id = id
        self.face = face
        self.asn = asn
        self.x = StampPlacement.clamp(x)
        self.y = StampPlacement.clamp(y)
        self.source = source
        self.date = date
    }

    /// Setzt den Dokumenttyp neu ein, falls der Text nicht von Hand geändert wurde.
    public mutating func refresh(documentType: String?) {
        guard let source, let date else { return }
        face.text = StampText.resolve(source, date: date, documentType: documentType)
    }

    public mutating func move(toX x: Double, y: Double) {
        self.x = StampPlacement.clamp(x)
        self.y = StampPlacement.clamp(y)
    }
}

// MARK: - Helfer

/// Platzhalter im Stempeltext.
public enum StampText {
    public static let placeholders: [(token: String, meaning: String)] = [
        (String(localized: "{datum}"), String(localized: "heutiges Datum, z. B. \(DocumentDate.display("2026-12-26") ?? "")")),
        (String(localized: "{uhrzeit}"), String(localized: "Uhrzeit, z. B. 14:05")),
        (String(localized: "{jahr}"), String(localized: "Jahr")),
        (String(localized: "{dokumenttyp}"), String(localized: "gewählter Dokumenttyp")),
    ]

    /// Englische und polnische Schreibweisen gelten in jeder Sprache der App,
    /// damit eine Vorlage den Sprachwechsel übersteht.
    static let aliases = [
        "{date}": "{datum}", "{data}": "{datum}",
        "{time}": "{uhrzeit}", "{godzina}": "{uhrzeit}",
        "{year}": "{jahr}", "{rok}": "{jahr}",
        "{documenttype}": "{dokumenttyp}", "{typdokumentu}": "{dokumenttyp}",
    ]

    static func normalized(_ template: String) -> String {
        aliases.reduce(template) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
    }

    public static func resolve(_ template: String, date: Date, documentType: String? = nil,
                               timeZone: TimeZone = .current, style: DocumentDate.Style = .current) -> String {
        func format(_ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = pattern
            return formatter.string(from: date)
        }
        var text = normalized(template)
        if text.contains("{datum}") { text = text.replacingOccurrences(of: "{datum}", with: format(style.pattern)) }
        if text.contains("{uhrzeit}") { text = text.replacingOccurrences(of: "{uhrzeit}", with: format("HH:mm")) }
        if text.contains("{jahr}") { text = text.replacingOccurrences(of: "{jahr}", with: format("yyyy")) }
        if text.contains("{dokumenttyp}") {
            // Ohne Dokumenttyp verschwindet die Zeile ganz, statt leer zu bleiben.
            let name = documentType?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            text = text.components(separatedBy: "\n").compactMap { line in
                guard line.contains("{dokumenttyp}") else { return line }
                let filled = line.replacingOccurrences(of: "{dokumenttyp}", with: name)
                return filled.trimmingCharacters(in: .whitespaces).isEmpty ? nil : filled
            }.joined(separator: "\n")
        }
        return text
    }
}

public enum ASN {
    /// „ASN“ + Nummer mit führenden Nullen, z. B. ASN00042. Paperless erkennt
    /// diese Form als Archivnummer im Barcode.
    public static func code(_ number: Int, prefix: String = "ASN", digits: Int = 5) -> String {
        let digitsText = String(max(number, 0))
        let padding = max(digits - digitsText.count, 0)
        return prefix + String(repeating: "0", count: padding) + digitsText
    }
}

public enum StampPlacement {
    public static func clamp(_ value: Double) -> Double { min(max(value, 0), 1) }

    /// Mittelpunkt (relativ, 0…1) für eine Standardposition. `stamp` und `page`
    /// in Punkt, `margin` in Millimetern. Passt der Stempel nicht, landet er mittig.
    public static func center(for position: StampPosition, margin: Double,
                              stampWidth: Double, stampHeight: Double,
                              pageWidth: Double, pageHeight: Double) -> (x: Double, y: Double) {
        guard pageWidth > 0, pageHeight > 0 else { return (0.5, 0.5) }
        let inset = margin * 72 / 25.4
        func coordinate(_ alignment: Int, stamp: Double, page: Double) -> Double {
            let half = stamp / 2
            let value: Double
            switch alignment {
            case -1: value = inset + half
            case 1: value = page - inset - half
            default: value = page / 2
            }
            // Zu groß für den Rand: dann wenigstens ganz auf der Seite.
            let low = min(half, page / 2), high = max(page - half, page / 2)
            return clamp(min(max(value, low), high) / page)
        }
        let (h, v): (Int, Int)
        switch position {
        case .topLeft: (h, v) = (-1, -1)
        case .topCenter: (h, v) = (0, -1)
        case .topRight: (h, v) = (1, -1)
        case .center: (h, v) = (0, 0)
        case .bottomLeft: (h, v) = (-1, 1)
        case .bottomCenter: (h, v) = (0, 1)
        case .bottomRight: (h, v) = (1, 1)
        }
        return (coordinate(h, stamp: stampWidth, page: pageWidth), coordinate(v, stamp: stampHeight, page: pageHeight))
    }
}
