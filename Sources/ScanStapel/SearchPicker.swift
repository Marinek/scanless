import AppKit
import ScanCore
import SwiftUI

// MARK: Fokus-Reihenfolge

/// Die Felder einer Dokumentkarte in Tab-Reihenfolge.
enum MetaField: Int, CaseIterable {
    case title, created, correspondent, documentType, storagePath, tags

    /// Freie Eingabe ohne Trefferliste.
    var isPlainText: Bool { self == .title || self == .created }
}

/// Ein Feld in einem bestimmten Dokument. Tab wandert Titel → Datum →
/// Korrespondent → Dokumenttyp → Speicherpfad → Tags → Titel des nächsten Dokuments.
struct FocusTarget: Hashable {
    let document: UUID
    let field: MetaField
}

// MARK: Textfeld mit eigener Tastenbehandlung

enum FieldCommand {
    case tab, backtab, up, down, enter, escape, deleteOnEmpty
}

/// Einzeiliges AppKit-Textfeld, das Tab, Pfeiltasten, Enter und Escape an
/// SwiftUI meldet, statt sie selbst zu verarbeiten. So lässt sich die
/// Tab-Reihenfolge über Dokumente hinweg steuern und in Trefferlisten blättern.
struct KeyField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let isFocused: Bool
    var onFocus: () -> Void = {}
    var onEndEditing: () -> Void = {}
    var onCommand: (FieldCommand) -> Bool = { _ in false }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> FocusTextField {
        let field = FocusTextField()
        field.delegate = context.coordinator
        // Ohne Angabe rät macOS, hält die Felder für Einmalcodes und lässt bei jedem Klick
        // kurz ein leeres AutoFill-Fenster aufblitzen. Ein unbekannter Typ verhindert das.
        field.contentType = NSTextContentType(rawValue: "none")
        field.bezelStyle = .roundedBezel
        field.controlSize = .large
        field.font = .systemFont(ofSize: NSFont.systemFontSize(for: .large))
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let coordinator = context.coordinator
        field.onBecomeFirstResponder = { [weak coordinator] in
            DispatchQueue.main.async { coordinator?.parent.onFocus() }
        }
        field.wantsFocus = { [weak coordinator] in coordinator?.parent.isFocused ?? false }
        return field
    }

    func updateNSView(_ field: FocusTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        field.isEnabled = context.environment.isEnabled

        if let editor = field.currentEditor() as? NSTextView {
            // Während der Eingabe den Editor direkt setzen; alles markieren,
            // damit Weitertippen den angezeigten Namen ersetzt.
            if editor.string != text {
                editor.string = text
                editor.selectAll(nil)
            }
        } else if field.stringValue != text {
            field.stringValue = text
        }

        if isFocused { field.claimFocusSoon() }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: KeyField

        init(parent: KeyField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.onEndEditing()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let command: FieldCommand?
            switch selector {
            case #selector(NSResponder.insertTab(_:)): command = .tab
            case #selector(NSResponder.insertBacktab(_:)): command = .backtab
            case #selector(NSResponder.moveUp(_:)): command = .up
            case #selector(NSResponder.moveDown(_:)): command = .down
            case #selector(NSResponder.insertNewline(_:)): command = .enter
            case #selector(NSResponder.cancelOperation(_:)): command = .escape
            case #selector(NSResponder.deleteBackward(_:)) where textView.string.isEmpty: command = .deleteOnEmpty
            default: command = nil
            }
            guard let command else { return false }
            return parent.onCommand(command)
        }
    }
}

final class FocusTextField: NSTextField {
    var onBecomeFirstResponder: (() -> Void)?
    var wantsFocus: (() -> Bool)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onBecomeFirstResponder?() }
        return accepted
    }

    /// Lazy erzeugte Karten kommen erst nach dem Scrollen ins Fenster;
    /// dann den gewünschten Fokus nachholen.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus?() == true { claimFocusSoon() }
    }

    func claimFocusSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, self.wantsFocus?() == true,
                  self.currentEditor() == nil, self.isEnabled else { return }
            window.makeFirstResponder(self)
        }
    }
}

// MARK: Suche in Listen

enum LookupSearch {
    /// Treffer für einen Suchbegriff: Namen, die mit dem Begriff beginnen,
    /// zuerst, danach Treffer mitten im Namen. Groß-/Kleinschreibung und
    /// Akzente spielen keine Rolle. Ohne Begriff stehen gewählte Einträge oben.
    static func matches(in items: [NamedItem], term: String, selected: Set<Int>) -> [NamedItem] {
        let term = term.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else {
            return items.filter { selected.contains($0.id) } + items.filter { !selected.contains($0.id) }
        }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let hits = items.filter { $0.name.range(of: term, options: options) != nil }
        let prefix = hits.filter { $0.name.range(of: term, options: options.union(.anchored)) != nil }
        let prefixIDs = Set(prefix.map(\.id))
        return prefix + hits.filter { !prefixIDs.contains($0.id) }
    }
}

/// Trefferliste unter den Feldern einer Dokumentkarte.
struct SuggestionList: View {
    let matches: [NamedItem]
    let selected: Set<Int>
    let highlight: Int
    let hint: String
    /// Getippter Name, den es noch nicht gibt; steht als letzte Zeile unter den Treffern.
    var newName: String?
    let onChoose: (NamedItem) -> Void
    var onCreate: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if matches.isEmpty {
                if newName == nil {
                    Text("Keine Treffer")
                        .foregroundStyle(.secondary)
                        .padding(8)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { index, item in
                                row(item, isHighlighted: index == highlight)
                                    .id(item.id)
                            }
                        }
                    }
                    .frame(maxHeight: 240)
                    .onChange(of: highlight) { _, index in
                        guard matches.indices.contains(index) else { return }
                        proxy.scrollTo(matches[index].id)
                    }
                }
            }
            if let newName {
                if !matches.isEmpty { Divider() }
                createRow(newName, isHighlighted: highlight == matches.count)
            }
            Divider()
            Text(hint)
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .textBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.35)))
    }

    private func createRow(_ name: String, isHighlighted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "plus.circle.fill")
            Text("„\(name)“ in Paperless anlegen")
                .font(.body)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isHighlighted ? Color.white : Color.accentColor)
        .background(isHighlighted ? Color.accentColor : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { onCreate(name) }
    }

    private func row(_ item: NamedItem, isHighlighted: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .opacity(selected.contains(item.id) ? 1 : 0)
            Text(item.name)
                .font(.body)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .foregroundStyle(isHighlighted ? Color.white : Color.primary)
        .background(isHighlighted ? Color.accentColor : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { onChoose(item) }
    }
}
