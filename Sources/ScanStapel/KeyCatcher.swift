import AppKit
import SwiftUI

/// Fängt Leertaste, Enter, N und die Pfeiltasten im Hauptfenster ab. In Textfeldern, Dialogen
/// und anderen Fenstern bleiben die Tasten unberührt.
struct KeyCatcher: NSViewRepresentable {
    enum Key { case space, enter, n, up, down, left, right }
    let onKey: (Key) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let view = CatcherView()
        view.onKey = onKey
        return view
    }

    func updateNSView(_ view: CatcherView, context: Context) { view.onKey = onKey }

    static func dismantleNSView(_ view: CatcherView, coordinator: ()) { view.stop() }

    final class CatcherView: NSView {
        var onKey: ((Key) -> Void)?
        private var monitor: Any?

        /// Nur für Tasten da: Mausklicks gehen durch, sonst blockiert die View,
        /// die das ganze Fenster bedeckt, u. a. das Ziehen am Fensterrand.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let key = self.key(for: event) else { return event }
                if !event.isARepeat { self.onKey?(key) }
                return nil
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func key(for event: NSEvent) -> Key? {
            guard let window, event.window === window, window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSTextInputClient),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return nil }
            switch event.keyCode {
            case 49: return .space
            case 36, 76: return .enter
            case 126: return .up
            case 125: return .down
            case 123: return .left
            case 124: return .right
            default: return event.charactersIgnoringModifiers == "n" ? .n : nil
            }
        }
    }
}

/// Nimmt Textfeldern den Fokus, damit die Tasten wieder scannen.
@MainActor func endTextEditing() {
    NSApp.keyWindow?.makeFirstResponder(nil)
}
