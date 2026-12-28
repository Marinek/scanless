import CryptoKit
import Foundation
import Security

struct UserError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Prüft ein heruntergeladenes Scanless.zip und tauscht damit die App aus.
/// Schlägt etwas fehl, bleibt die bisherige App unverändert liegen.
enum UpdateInstaller {
    /// Kann die App an ihrem Ort ersetzt werden? Sonst eine Erklärung.
    static func obstacle(at bundle: URL) -> String? {
        if bundle.pathExtension != "app" { return String(localized: "Scanless läuft nicht als installierte App.") }
        // macOS startet geladene Apps aus einem schreibgeschützten Abbild, solange sie nicht verschoben wurden.
        if bundle.path.contains("/AppTranslocation/") {
            return String(localized: "Bitte Scanless zuerst in den Ordner „Programme“ ziehen und von dort neu starten.")
        }
        if !FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path) {
            return String(localized: "Auf den Ordner von Scanless darf dein Benutzerkonto nicht schreiben.")
        }
        return nil
    }

    static func install(zip: URL, over bundle: URL, version: String, sha256: String) throws {
        if let obstacle = obstacle(at: bundle) { throw UserError(obstacle) }
        let digest = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard digest == sha256 else { throw UserError(String(localized: "Der Download ist beschädigt (Prüfsumme stimmt nicht).")) }

        // Auf demselben Volume, damit der Austausch nur ein Umbenennen ist.
        let files = FileManager.default
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: bundle, create: true)
        defer { try? files.removeItem(at: work) }
        let unpacked = work.appendingPathComponent("neu")
        try run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path])
        let new = unpacked.appendingPathComponent("Scanless.app")
        try verify(new, replaces: bundle, version: version)

        let old = work.appendingPathComponent("alt.app")
        try files.moveItem(at: bundle, to: old)
        do {
            try files.moveItem(at: new, to: bundle)
        } catch {
            try files.moveItem(at: old, to: bundle)
            throw error
        }
    }

    /// Unversehrte Signatur, dieselbe App, die erwartete Version, passendes macOS.
    private static func verify(_ new: URL, replaces old: URL, version: String) throws {
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        guard SecStaticCodeCreateWithPath(new as CFURL, [], &code) == errSecSuccess, let code,
              SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess else {
            throw UserError(String(localized: "Die Signatur der neuen Version ist ungültig."))
        }
        let info = try plist(new), current = try plist(old)
        guard let id = info["CFBundleIdentifier"] as? String, id == current["CFBundleIdentifier"] as? String,
              info["CFBundleShortVersionString"] as? String == version else {
            throw UserError(String(localized: "Der Download enthält nicht die erwartete Version."))
        }
        let needed = (info["LSMinimumSystemVersion"] as? String ?? "").split(separator: ".").compactMap { Int($0) }
        if let major = needed.first {
            let system = OperatingSystemVersion(majorVersion: major, minorVersion: needed.dropFirst().first ?? 0, patchVersion: 0)
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(system) else {
                throw UserError(String(localized: "Die neue Version braucht macOS \(needed.map(String.init).joined(separator: "."))."))
            }
        }
    }

    /// Direkt von der Platte; `Bundle` würde alte Werte zwischenspeichern.
    private static func plist(_ app: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: app.appendingPathComponent("Contents/Info.plist"))
        return try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] ?? [:]
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UserError(String(localized: "Der Download lässt sich nicht entpacken.")) }
    }

    /// Wartet im Hintergrund, bis diese App beendet ist, und öffnet sie dann neu.
    static func relaunchAfterExit(_ bundle: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", """
            for i in $(seq 1 150); do kill -0 "$1" 2>/dev/null || exec /usr/bin/open "$2"; sleep 0.2; done
            """, "sh", String(ProcessInfo.processInfo.processIdentifier), bundle.path]
        try process.run()
    }
}
