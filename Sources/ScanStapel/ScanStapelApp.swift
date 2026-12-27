import AppKit
import SwiftUI

/// Startet Scanner und Paperless-Verbindung gleich beim App-Start, nicht erst
/// wenn das Fenster erscheint. So ist der Scanner sofort scanbereit.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let model = AppModel()

    /// Aus Xcode oder per `swift run` läuft die App ohne Bundle. Dann hält macOS
    /// sie nicht für eine normale Vordergrund-App, und Tastatureingaben landen
    /// weiter im Terminal bzw. in Xcode. Deshalb ausdrücklich anmelden.
    @MainActor func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    @MainActor func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate()
        model.start()
    }
}

@main
struct ScanStapelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("Scanless", id: "main") {
            ContentView(model: appDelegate.model, scanner: appDelegate.model.scanner)
                .frame(minWidth: V.contains("nowinmin") ? nil : 820, minHeight: V.contains("nowinmin") ? nil : 540)
                .modifier(LaunchUpdateSheet(updater: appDelegate.model.updater))
        }
        .defaultSize(width: V.contains("small") ? 960 : 1320, height: V.contains("small") ? 640 : 860)
        .defaultLaunchBehavior(.presented)
        .windowResizability(V.contains("auto") ? .automatic : .contentMinSize)

        Window("Paperless-Archiv", id: "archive") {
            ArchiveView(model: appDelegate.model)
                .frame(minWidth: 720, minHeight: 460)
        }
        .defaultSize(width: 1100, height: 800)
        .defaultLaunchBehavior(.suppressed)

        Settings {
            SettingsView(model: appDelegate.model, scanner: appDelegate.model.scanner)
        }
        .windowResizability(.contentMinSize)
    }
}
