import Foundation

/// Versionsnummer wie „0.3“ oder „v0.2.1“. Zusätze aus Zwischenständen
/// („0.2-3-gabc1234-dirty“) zählen nicht mit.
public struct AppVersion: Comparable, CustomStringConvertible, Sendable {
    private let parts: [Int]

    public init?(_ text: String) {
        let number = text.drop { $0 == "v" }.prefix { $0 != "-" }
        let parts = number.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, !parts.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        self.parts = parts.compactMap { $0 }
    }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    private func part(_ i: Int) -> Int { i < parts.count ? parts[i] : 0 }

    public static func < (a: Self, b: Self) -> Bool {
        for i in 0..<max(a.parts.count, b.parts.count) where a.part(i) != b.part(i) { return a.part(i) < b.part(i) }
        return false
    }

    /// 0.3 und 0.3.0 sind dieselbe Version.
    public static func == (a: Self, b: Self) -> Bool { !(a < b) && !(b < a) }
}

/// Ein Release auf GitHub mit dem Download der App.
public struct AppRelease: Equatable, Sendable {
    public let version: AppVersion
    /// Eine Zeile je Änderung.
    public let changes: [String]
    public let download: URL
    /// Prüfsumme, die GitHub beim Hochladen berechnet hat (hexadezimal).
    public let sha256: String
}

public enum UpdateFeed {
    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let digest: String?
            let browser_download_url: URL
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let body: String?
        let assets: [Asset]
    }

    /// Liest die Antwort von `/repos/…/releases`. Releases ohne passenden
    /// Download oder ohne Prüfsumme fallen heraus.
    public static func parse(_ data: Data) throws -> [AppRelease] {
        try JSONDecoder().decode([Release].self, from: data).compactMap { release in
            guard !release.draft, !release.prerelease, let version = AppVersion(release.tag_name),
                  let asset = release.assets.first(where: { $0.name == "Scanless.zip" }),
                  asset.browser_download_url.scheme == "https",
                  let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
            return AppRelease(version: version, changes: changes(release.body ?? ""),
                              download: asset.browser_download_url, sha256: String(digest.dropFirst(7)).lowercased())
        }
    }

    /// Alle Releases, die neuer sind als die laufende Version, neuestes zuerst.
    public static func newer(than current: AppVersion, in releases: [AppRelease]) -> [AppRelease] {
        releases.filter { $0.version > current }.sorted { $0.version > $1.version }
    }

    /// Macht aus der Release-Beschreibung einzelne Zeilen, ohne Überschriften
    /// und den automatischen Vergleichslink von GitHub.
    static func changes(_ body: String) -> [String] {
        body.components(separatedBy: .newlines).compactMap { line in
            var text = line.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") || text.hasPrefix("**Full Changelog**") { return nil }
            if text.hasPrefix("- ") || text.hasPrefix("* ") { text = String(text.dropFirst(2)) }
            return text.isEmpty ? nil : text
        }
    }
}
