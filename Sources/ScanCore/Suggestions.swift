import Foundation

/// Was die lokale KI aus einem Dokument gelesen hat. Dokumenttyp und Tags sind
/// Namen aus den Paperless-Listen, der Absender steht so im Dokument.
public struct MetadataSuggestion: Equatable, Sendable {
    public var title: String?
    public var sender: String?
    public var documentType: String?
    public var tags: [String]

    public init(title: String? = nil, sender: String? = nil, documentType: String? = nil, tags: [String] = []) {
        self.title = title
        self.sender = sender
        self.documentType = documentType
        self.tags = tags
    }
}

/// Ordnet einen gelesenen Absender den Korrespondenten zu. Das macht bewusst
/// kein Sprachmodell: Es wählt aus langen Listen auch falsche Firmen.
public enum SenderMatch {
    private static let legalForms: Set<String> = [
        "gmbh", "ggmbh", "mbh", "ag", "kg", "kgaa", "ohg", "gbr", "ug", "se", "eg", "ev", "e", "v", "co", "und", "inc", "ltd",
    ]

    /// Kleingeschriebene Wörter ohne Satzzeichen, Umlautpunkte und Rechtsform.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && !legalForms.contains($0) }
    }

    private static func contains(_ words: [String], _ part: [String]) -> Bool {
        (" " + words.joined(separator: " ") + " ").contains(" " + part.joined(separator: " ") + " ")
    }

    public static func find(_ sender: String, in correspondents: [NamedItem]) -> NamedItem? {
        let wanted = words(sender)
        guard wanted.joined().count >= 3 else { return nil }
        let candidates = correspondents.map { (item: $0, words: words($0.name)) }.filter { $0.words.joined().count >= 3 }
        if let same = candidates.first(where: { $0.words == wanted }) { return same.item }
        // „Stadtwerke Musterstadt Vertrieb GmbH“ gehört zu „Stadtwerke Musterstadt“; der genaueste Name gewinnt.
        if let part = candidates.filter({ contains(wanted, $0.words) })
            .max(by: { $0.words.joined().count < $1.words.joined().count }) { return part.item }
        // „Telekom“ gehört zu „Deutsche Telekom“, aber nur, wenn es eindeutig ist.
        let longer = candidates.filter { contains($0.words, wanted) }
        return longer.count == 1 ? longer[0].item : nil
    }

    /// Nur der Name: ohne Anschrift dahinter. nil, wenn er so nicht im Text
    /// steht, das Modell ihn also erfunden hat.
    public static func clean(_ sender: String, foundIn text: String) -> String? {
        let name = (sender.components(separatedBy: CharacterSet(charactersIn: ",\n")).first ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let wanted = words(name)
        guard !wanted.isEmpty, name.count <= 100, Set(wanted).isSubset(of: words(text)) else { return nil }
        return name
    }
}

/// Teilt den knappen Platz im Sprachmodell zwischen Namenslisten und Text auf.
public enum PromptBudget {
    /// Grob geschätzte Tokens eines Listeneintrags (gemessen: 26 Zeichen ≈ 11 Tokens).
    static func cost(_ name: String) -> Int { 4 + name.count / 3 }

    /// Namen, die in `tokens` passen. Reicht es nicht für alle, haben die
    /// Vorrang, die im Text vorkommen.
    public static func fit(_ names: [String], tokens: Int, text: String) -> [String] {
        var seen: Set<String> = []
        let unique = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        if unique.reduce(0, { $0 + cost($1) }) <= tokens { return unique }
        let inText = unique.filter { text.localizedCaseInsensitiveContains($0) }
        let first = Set(inText)
        var left = tokens
        return (inText + unique.filter { !first.contains($0) }).filter {
            guard cost($0) <= left else { return false }
            left -= cost($0)
            return true
        }
    }
}
