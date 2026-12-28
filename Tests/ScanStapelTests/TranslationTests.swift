import XCTest
@testable import ScanCore

/// Der Katalog wird erst in build.sh übersetzt, die Tests lesen ihn deshalb direkt.
final class TranslationTests: XCTestCase {
    private func values(_ language: String) throws -> [String: [String]] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Resources/Localizable.xcstrings")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        let strings = try XCTUnwrap(root["strings"] as? [String: [String: Any]])
        return try strings.mapValues { entry in
            let all = try XCTUnwrap(entry["localizations"] as? [String: [String: Any]])
            let one = try XCTUnwrap(all[language])
            func text(_ unit: Any?) -> String? { ((unit as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String }
            if let plain = text(one) { return [plain] }
            let plural = try XCTUnwrap((one["variations"] as? [String: Any])?["plural"] as? [String: Any])
            if language == "pl" { XCTAssertEqual(Set(plural.keys), ["one", "few", "many", "other"]) }
            return plural.values.compactMap { text($0) }
        }
    }

    private func placeholders(_ text: String) -> [String] {
        text.matches(of: #/%(lld|@)/#).map { String($0.output.0) }
    }

    func testEveryTextIsTranslatedWithTheSamePlaceholders() throws {
        for language in ["de", "en", "pl"] {
            for (key, texts) in try values(language) {
                XCTAssertFalse(texts.isEmpty, "\(language): \(key)")
                for text in texts {
                    XCTAssertFalse(text.isEmpty, "\(language): \(key)")
                    XCTAssertEqual(placeholders(text), placeholders(key), "\(language): \(key)")
                }
            }
        }
    }

    /// Übersetzte Stempel und Hinweise dürfen nur Platzhalter nennen, die auch wirken.
    func testStampPlaceholdersWorkInEveryLanguage() throws {
        let known = ["{datum}", "{uhrzeit}", "{jahr}", "{dokumenttyp}"]
        for language in ["de", "en", "pl"] {
            for (key, texts) in try values(language) {
                for text in texts {
                    let tokens = StampText.normalized(text).matches(of: #/\{[^}]*\}/#).map { String($0.output) }
                    let wanted = key.matches(of: #/\{[^}]*\}/#).map { String($0.output) }
                    XCTAssertEqual(Set(tokens), Set(wanted), "\(language): \(key)")
                    XCTAssertTrue(tokens.allSatisfy(known.contains), "\(language): \(text)")
                }
            }
        }
    }
}
