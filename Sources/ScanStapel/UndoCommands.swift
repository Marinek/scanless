import AppKit
import SwiftUI

/// ⌘Z und ⇧⌘Z. Beim Tippen gehören sie dem Textfeld, sonst dem Stapel.
/// Im Archiv und in den Einstellungen ist der Stapel nicht zu sehen, dort wirkt nur das Textfeld.
struct UndoCommands: Commands {
    @ObservedObject var model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoName.map { String(localized: "„\($0)“ widerrufen") } ?? String(localized: "Widerrufen")) {
                perform(text: { $0.undo() }, batch: { $0.undo() })
            }
            .keyboardShortcut("z", modifiers: .command)
            Button(model.redoName.map { String(localized: "„\($0)“ wiederholen") } ?? String(localized: "Wiederholen")) {
                perform(text: { $0.redo() }, batch: { $0.redo() })
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
    }

    private func perform(text: (UndoManager) -> Void, batch: (AppModel) -> Void) {
        guard let window = NSApp.keyWindow else { return }
        if let view = window.firstResponder as? NSTextView {
            if let manager = view.undoManager { text(manager) }
        } else if window.attachedSheet == nil, window.identifier?.rawValue.hasPrefix("main") == true {
            batch(model)
        }
    }
}
