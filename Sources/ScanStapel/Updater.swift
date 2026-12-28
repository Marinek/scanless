import AppKit
import ScanCore
import SwiftUI

/// Sucht auf GitHub nach neuen Versionen. Installiert wird nur auf Knopfdruck.
@MainActor
final class Updater: ObservableObject {
    struct Offer: Identifiable {
        /// Alle Versionen, die neuer sind als die laufende, neueste zuerst.
        let releases: [AppRelease]
        /// Von Hand gesucht: Das Angebot erscheint im Einstellungsfenster.
        let inSettings: Bool
        var latest: AppRelease { releases[0] }
        var id: String { latest.version.description }
    }

    private static let feed = URL(string: "https://api.github.com/repos/Marinek/scanless/releases?per_page=30")!
    static let website = URL(string: "https://marinek.github.io/scanless/")!

    /// Fehlt ohne App-Bundle, etwa beim Start aus Xcode.
    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    @Published var checkOnLaunch: Bool { didSet { UserDefaults.standard.set(checkOnLaunch, forKey: "checkUpdatesOnLaunch") } }
    @Published private(set) var isChecking = false
    @Published private(set) var isInstalling = false
    @Published private(set) var offer: Offer?
    /// Ergebnis der Suche von Hand.
    @Published private(set) var status: String?
    @Published private(set) var installError: String?

    /// Grund, warum die App gerade nicht neu starten darf (Scan, Versand).
    var busyReason: () -> String? = { nil }

    init() {
        checkOnLaunch = UserDefaults.standard.object(forKey: "checkUpdatesOnLaunch") as? Bool ?? true
    }

    func checkAtLaunch() async {
        guard checkOnLaunch else { return }
        await check(manually: false)
    }

    /// Von Hand gesucht zählen auch übersprungene Versionen, und Fehler werden gezeigt.
    func check(manually: Bool) async {
        guard !isChecking, !isInstalling, offer == nil else { return }
        guard let current = currentVersion.flatMap(AppVersion.init) else {
            if manually { status = String(localized: "Diese Version kann nicht nach Updates suchen.") }
            return
        }
        isChecking = true
        status = nil
        defer { isChecking = false }
        do {
            var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw UserError(String(localized: "GitHub antwortet gerade nicht wie erwartet."))
            }
            let newer = UpdateFeed.newer(than: current, in: try UpdateFeed.parse(data))
            guard let latest = newer.first else {
                if manually { status = String(localized: "Scanless ist aktuell.") }
                return
            }
            let skipped = UserDefaults.standard.string(forKey: "skippedVersion").flatMap(AppVersion.init)
            if !manually, let skipped, latest.version <= skipped { return }
            installError = nil
            offer = Offer(releases: newer, inSettings: manually)
        } catch {
            // Beim Start still bleiben: Ohne Internet soll die App nicht stören.
            if manually { status = String(localized: "Suche fehlgeschlagen: \(error.localizedDescription)") }
        }
    }

    func skip() {
        guard let offer, !isInstalling else { return }
        UserDefaults.standard.set(offer.latest.version.description, forKey: "skippedVersion")
        status = String(localized: "Version \(offer.latest.version.description) wird übersprungen.")
        self.offer = nil
    }

    func later() {
        if !isInstalling { offer = nil }
    }

    func install() async {
        guard let release = offer?.latest, !isInstalling else { return }
        isInstalling = true
        installError = nil
        defer { isInstalling = false }
        do {
            let bundle = Bundle.main.bundleURL
            if let reason = UpdateInstaller.obstacle(at: bundle) ?? busyReason() { throw UserError(reason) }
            let (zip, response) = try await URLSession.shared.download(from: release.download)
            defer { try? FileManager.default.removeItem(at: zip) }
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UserError(String(localized: "Der Download ist fehlgeschlagen.")) }
            // Während des Ladens kann ein Scan begonnen haben.
            if let reason = busyReason() { throw UserError(reason) }
            try UpdateInstaller.install(zip: zip, over: bundle, version: release.version.description, sha256: release.sha256)
            try UpdateInstaller.relaunchAfterExit(bundle)
            // Ein offener Dialog würde das Beenden sonst verhindern.
            for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
            offer = nil
            NSApp.terminate(nil)
        } catch {
            installError = error.localizedDescription
        }
    }
}

// MARK: - Dialog

extension View {
    /// Zeigt das Angebot im Hauptfenster (Suche beim Start) oder in den Einstellungen (Suche von Hand).
    func updateSheet(_ updater: Updater, inSettings: Bool) -> some View {
        sheet(item: Binding(get: { updater.offer.flatMap { $0.inSettings == inSettings ? $0 : nil } },
                            set: { if $0 == nil { updater.later() } })) { offer in
            UpdateView(updater: updater, offer: offer)
        }
    }
}

/// Beobachtet den Updater für das Hauptfenster.
struct LaunchUpdateSheet: ViewModifier {
    @ObservedObject var updater: Updater
    func body(content: Content) -> some View { content.updateSheet(updater, inSettings: false) }
}

struct UpdateView: View {
    @ObservedObject var updater: Updater
    let offer: Updater.Offer

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Scanless \(offer.latest.version.description) ist da").font(.title2.bold())
                    Text("Du verwendest Version \(updater.currentVersion ?? "?").").foregroundStyle(.secondary)
                }
            }
            Text("Das hat sich geändert").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(offer.releases, id: \.version.description) { release in
                        VStack(alignment: .leading, spacing: 6) {
                            if offer.releases.count > 1 {
                                Text("Version \(release.version.description)").font(.subheadline.weight(.semibold))
                            }
                            ForEach(Array(changes(release).enumerated()), id: \.offset) { _, change in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•")
                                    Text(change).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(12)
            }
            .frame(height: 180)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.3)))

            if let error = updater.installError {
                VStack(alignment: .leading, spacing: 4) {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("Stattdessen auf der Website laden", destination: Updater.website)
                }
                .font(.callout)
            }

            HStack {
                Button("Version überspringen") { updater.skip() }
                Spacer()
                if updater.isInstalling {
                    ProgressView().controlSize(.small)
                    Text("Wird geladen …").foregroundStyle(.secondary)
                }
                Button("Später") { updater.later() }.keyboardShortcut(.cancelAction)
                Button("Aktualisieren") { Task { await updater.install() } }.keyboardShortcut(.defaultAction)
            }
            .disabled(updater.isInstalling)
        }
        .padding(22)
        .frame(width: 480)
        .interactiveDismissDisabled(updater.isInstalling)
    }

    private func changes(_ release: AppRelease) -> [String] {
        release.changes.isEmpty ? [String(localized: "Keine Beschreibung vorhanden.")] : release.changes
    }
}

// MARK: - Einstellungen

struct UpdateSettingsView: View {
    @ObservedObject var updater: Updater

    var body: some View {
        Form {
            Section("Updates") {
                LabeledContent("Installierte Version", value: updater.currentVersion ?? String(localized: "Entwicklungsversion"))
                Toggle("Beim Start nach neuen Versionen suchen", isOn: $updater.checkOnLaunch)
                Text("Scanless fragt dazu bei GitHub nach. Installiert wird erst, wenn du zustimmst.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Jetzt suchen") { Task { await updater.check(manually: true) } }
                        .disabled(updater.isChecking || updater.isInstalling)
                    if updater.isChecking { ProgressView().controlSize(.small) }
                    if let status = updater.status { Text(status).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, idealWidth: 520, maxWidth: .infinity, minHeight: 260, idealHeight: 300, maxHeight: .infinity)
        .updateSheet(updater, inSettings: true)
    }
}
