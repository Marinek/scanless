import Foundation

/// Der API-Token liegt als Datei neben dem Stapel, lesbar nur für den
/// eigenen Benutzer (Rechte 600). Der Schlüsselbund wäre sicherer, fragt
/// aber nach jedem Neubauen der nur lokal signierten App erneut nach
/// Freigabe und blockiert so den Start.
enum TokenStore {
    private static var file: URL? {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true) else { return nil }
        return support.appendingPathComponent("ScanStapel", isDirectory: true)
            .appendingPathComponent("paperless-token")
    }

    static func read() -> String {
        guard let file, let data = try? Data(contentsOf: file) else { return "" }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func save(_ token: String) -> Bool {
        guard let file else { return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(token.utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return true
        } catch {
            return false
        }
    }
}
