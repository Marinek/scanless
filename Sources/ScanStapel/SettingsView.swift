import AppKit
import ScanCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scanner: ScannerService
    @State private var isTesting = false

    var body: some View {
        TabView {
            general
                .tabItem { Label("Allgemein", systemImage: "gearshape") }
            StampSettingsView(model: model)
                .frame(minWidth: 620, idealWidth: 780, maxWidth: .infinity, minHeight: 460, idealHeight: 680, maxHeight: .infinity)
                .tabItem { Label("Stempel", systemImage: "seal") }
            UpdateSettingsView(updater: model.updater)
                .tabItem { Label("Updates", systemImage: "arrow.down.circle") }
        }
        .background(ResizableWindow())
    }

    private var general: some View {
        Form {
            Section("Paperless") {
                TextField("Server", text: $model.server, prompt: Text("http://localhost:8000"))
                SecureField("API-Token", text: $model.token)
                if PaperlessClient.isUnencrypted(model.server) {
                    Label("Über http geht der Token unverschlüsselt durchs Netz. Im eigenen Heimnetz ist das üblich, über das Internet nimm https.",
                          systemImage: "lock.open")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("Den Token findest du in Paperless oben rechts unter „Mein Profil“.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Speichern und testen") {
                        isTesting = true
                        Task {
                            await model.saveConnection()
                            isTesting = false
                        }
                    }
                    .disabled(isTesting)
                    if let message = model.connectionMessage {
                        Text(message).foregroundStyle(model.isConnected ? Color.green : Color.secondary)
                    }
                }
            }
            Section("Vorschläge") {
                let obstacle = MetadataAnalyzer.obstacle
                Toggle("Titel, Korrespondent, Dokumenttyp und Tags vorschlagen", isOn: $model.suggestMetadata)
                    .disabled(obstacle != nil)
                Text(obstacle ?? String(localized: "Apple Intelligence liest dafür die ersten zwei Seiten, nur auf diesem Mac. Übernommen wird ein Vorschlag erst, wenn du ihn anklickst."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if obstacle == nil, !MetadataAnalyzer.readsAppLanguage {
                    Text("Dokumente in deiner Sprache kann Apple Intelligence noch nicht lesen, zu ihnen gibt es keine Vorschläge. Bei deutschen und englischen klappt es.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Scanner") {
                Picker("Gerät", selection: selectedScanner) {
                    if scanner.selected == nil { Text("Keiner gefunden").tag(ObjectIdentifier?.none) }
                    ForEach(scanner.scanners, id: \.self) { device in
                        Text(device.name ?? String(localized: "Unbenannter Scanner")).tag(ObjectIdentifier?.some(ObjectIdentifier(device)))
                    }
                }
                .disabled(scanner.isBusy)
                Picker("Auflösung", selection: $model.dpi) {
                    ForEach([200, 300, 600], id: \.self) { Text("\($0) dpi").tag($0) }
                }
                Picker("Farbe", selection: $model.color) {
                    ForEach(ScanSettings.ColorMode.allCases) { Text($0.label).tag($0) }
                }
                Picker("Papier", selection: $model.paper) {
                    ForEach(ScanSettings.Paper.allCases) { Text($0.label).tag($0) }
                }
                // Erst sichtbar, wenn der Scanner beides gemeldet hat (nach der ersten Verbindung).
                if scanner.hasFeederAndFlatbed {
                    Picker("Quelle", selection: Binding(get: { scanner.source }, set: { scanner.setSource($0) })) {
                        ForEach(ScanSource.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(scanner.isBusy)
                }
                if scanner.supportsDuplex && !scanner.usesFlatbed {
                    Toggle("Beidseitig scannen", isOn: Binding(get: { scanner.duplex }, set: { scanner.setDuplex($0) }))
                        .disabled(scanner.isBusy)
                    Text("Vorder- und Rückseite kommen nacheinander ins selbe Dokument. Leere Rückseiten bleiben erhalten.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Toggle("Scannen, sobald ein Blatt eingelegt wird", isOn: $model.autoScan)
                Text(scanner.usesFlatbed
                     ? "Auf der Glasplatte hat das keine Wirkung: Dort startest du jeden Scan mit der Leertaste."
                     : "Das Blatt kommt ins aktuelle Dokument, wie mit der Leertaste. Die Scan-Taste am Gerät melden viele Treiber (z. B. Epson) nicht an andere Apps.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, idealWidth: 520, maxWidth: .infinity, minHeight: 400, idealHeight: 600, maxHeight: .infinity)
    }

    private var selectedScanner: Binding<ObjectIdentifier?> {
        Binding(get: { scanner.selected.map { ObjectIdentifier($0) } }, set: { id in
            if let device = scanner.scanners.first(where: { ObjectIdentifier($0) == id }) { scanner.select(device) }
        })
    }
}

/// Einstellungsfenster sind unter macOS normalerweise starr. Dieser Helfer
/// schaltet die Größenänderung am Fenster ein, sobald die Ansicht darin liegt.
private struct ResizableWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Marker() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Marker)?.apply() }

    final class Marker: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let window else { return }
            window.styleMask.insert(.resizable)
            window.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            window.contentMaxSize = window.maxSize
        }
    }
}
