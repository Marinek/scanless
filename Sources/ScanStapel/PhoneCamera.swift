import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Fotos und Dokumentscans direkt vom iPhone oder iPad (Apples Integrationskamera).
/// macOS bietet die Geräte in Kontextmenüs an und fragt dafür den First Responder
/// im Fenster, ob er Bilder annimmt. Diese Rolle übernimmt eine unsichtbare View.
/// SwiftUIs `importsItemProviders` ist keine Alternative: Der Menüpunkt bleibt
/// dort je nach Fensterinhalt und Fokus grau.
@MainActor
final class PhoneCamera: ObservableObject {
    fileprivate weak var view: PhoneCameraView?

    /// Zeigt das Menü mit „Foto aufnehmen“ und „Dokumente scannen“ an der Maus.
    func showMenu() { view?.showMenu() }
}

/// Muss im Fenster bleiben, solange auf eine Aufnahme gewartet wird; deshalb
/// nicht in Views einbauen, die je nach Platz wechseln.
struct PhoneCameraReceiver: NSViewRepresentable {
    let camera: PhoneCamera
    let onCapture: ([Data]) -> Void

    func makeNSView(context: Context) -> PhoneCameraView {
        let view = PhoneCameraView()
        view.onCapture = onCapture
        camera.view = view
        return view
    }

    func updateNSView(_ view: PhoneCameraView, context: Context) {
        view.onCapture = onCapture
        camera.view = view
    }
}

final class PhoneCameraView: NSView, NSServicesMenuRequestor {
    var onCapture: (([Data]) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override var focusRingType: NSFocusRingType { get { .none } set {} }
    /// Mausklicks gehen durch zu den Knöpfen darüber.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Die Einträge der Geräte ergänzt macOS selbst, aber nur bei Kontextmenüs;
    /// `NSMenu.popUp` lässt sie weg.
    func showMenu() {
        guard let window else { return }
        window.makeFirstResponder(self)
        guard let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        NSMenu.popUpContextMenu(makeMenu(), with: event, for: self)
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        // Ohne iPhone in Reichweite wäre das Menü sonst leer.
        let help = NSMenuItem(title: String(localized: "iPhone wird nicht angezeigt?"), action: #selector(showRequirements), keyEquivalent: "")
        help.target = self
        menu.addItem(help)
        return menu
    }

    @objc private func showRequirements() {
        let alert = NSAlert()
        alert.messageText = String(localized: "So erscheint dein iPhone oder iPad im Menü")
        alert.informativeText = String(localized: """
        • Auf beiden Geräten derselbe Apple Account
        • Auf beiden Geräten WLAN und Bluetooth eingeschaltet
        • iPhone oder iPad in der Nähe des Macs

        Danach „Vom iPhone“ noch einmal anklicken.
        """)
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                 returnType: NSPasteboard.PasteboardType?) -> Any? {
        if let returnType, returnType == .pdf || NSImage.imageTypes.contains(returnType.rawValue) { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        let captures = Self.captures(on: pasteboard)
        guard !captures.isEmpty else { return false }
        onCapture?(captures)
        return true
    }

    /// Ein Dokumentscan kommt als PDF, ein Foto als Bild. Liegt eine Aufnahme in
    /// mehreren Formaten vor, zählt sie trotzdem nur einmal.
    static func captures(on pasteboard: NSPasteboard) -> [Data] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            func first(_ wanted: UTType) -> NSPasteboard.PasteboardType? {
                item.types.first { UTType($0.rawValue)?.conforms(to: wanted) == true }
            }
            return (first(.pdf) ?? first(.image)).flatMap { item.data(forType: $0) }
        }
    }
}
