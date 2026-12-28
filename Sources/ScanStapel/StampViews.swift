import AppKit
import ScanCore
import SwiftUI

/// Kennung beim Ziehen aus der Palette, unterscheidet Stempel von Seiten.
private let stampDragPrefix = "stamp:"

// MARK: - Palette im Inspektor

/// Stempelpalette: Anklicken setzt den Stempel an seine Standardposition auf
/// der angezeigten Seite, Ziehen legt ihn genau dort ab, wo er losgelassen wird.
/// Darunter stehen die Stempel der Seite, ihr Text lässt sich ändern.
struct StampPalette: View {
    @ObservedObject var model: AppModel
    let pageID: UUID?
    let pageNumber: Int?
    let editable: Bool

    private var page: ScanPage? { pageID.flatMap(model.batch.page) }
    private var canStamp: Bool { editable && page != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.stampTemplates.isEmpty {
                Text("Keine Stempel eingerichtet. In den Einstellungen (⌘,) unter „Stempel“ anlegen.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 10) {
                    ForEach(model.stampTemplates) { template in
                        tile(template)
                    }
                }
                .opacity(canStamp ? 1 : 0.45)
                Text(canStamp
                     ? "Klicken: auf Seite \(pageNumber ?? 1) setzen. Oder auf die Seite ziehen."
                     : "Stempel lassen sich nur auf Seiten noch nicht gesendeter Dokumente setzen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let page, !page.stamps.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Auf dieser Seite")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(page.stamps) { stamp in
                        stampRow(stamp, pageID: page.id)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func tile(_ template: StampTemplate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            StampPreview(face: template.face(asn: model.nextASN), maxWidth: 200, maxHeight: 64)
                .frame(maxWidth: .infinity, minHeight: 84)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
            Text(template.name)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, 4)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard canStamp, let pageID else { return }
            model.placeStamp(template, on: pageID)
        }
        .draggable(stampDragPrefix + template.id.uuidString) {
            StampPreview(face: template.face(asn: model.nextASN), maxWidth: 160, maxHeight: 80)
        }
        .help(canStamp ? "„\(template.name)“ auf die Seite setzen" : "")
    }

    @ViewBuilder
    private func stampRow(_ stamp: PlacedStamp, pageID: UUID) -> some View {
        HStack(alignment: .top, spacing: 8) {
            StampPreview(face: stamp.face, maxWidth: 56, maxHeight: 28)
                .frame(width: 60, height: 32)
                .background(RoundedRectangle(cornerRadius: 6).fill(.white))
            VStack(alignment: .leading, spacing: 4) {
                if let code = stamp.face.code {
                    Text(code).font(.body.weight(.semibold).monospacedDigit())
                }
                StampTextEditor(text: Binding(get: { stamp.face.text },
                                              set: { text in
                                                  // Von Hand geändert: folgt nicht mehr dem Dokumenttyp.
                                                  model.editStamp(stamp.id, on: pageID) { $0.face.text = text; $0.source = nil }
                                              }),
                                isEditable: editable)
                    .frame(height: 58)
                    .help("Text des Stempels; ↩ beginnt eine neue Zeile")
            }
            Button(role: .destructive) {
                model.removeStamp(stamp.id, from: pageID)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Stempel entfernen")
        }
        .disabled(!editable)
    }
}

/// Mehrzeiliges Textfeld für gesetzte Stempel. Bewusst ein NSTextView: Die
/// Scan-Tasten (Leertaste, N, Pfeile) bleiben darin sicher beim Tippen, und
/// ↩ beginnt eine neue Zeile.
struct StampTextEditor: NSViewRepresentable {
    @Binding var text: String
    let isEditable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = false
        scroll.autohidesScrollers = true
        if let view = scroll.documentView as? NSTextView {
            view.delegate = context.coordinator
            view.font = .systemFont(ofSize: NSFont.systemFontSize)
            view.isRichText = false
            view.allowsUndo = true
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.textContainerInset = NSSize(width: 2, height: 4)
            view.string = text
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? NSTextView else { return }
        view.isEditable = isEditable
        view.isSelectable = true
        view.textColor = isEditable ? .labelColor : .secondaryLabelColor
        // Während der Eingabe nicht überschreiben, sonst springt der Cursor.
        if view.string != text, view.window?.firstResponder !== view { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

/// Ein Stempel in Originalfarben, verkleinert auf die vorgegebene Fläche.
struct StampPreview: View {
    let face: StampFace
    let maxWidth: CGFloat
    let maxHeight: CGFloat

    var body: some View {
        if let image = StampImages.image(face) {
            let size = image.size
            let scale = min(maxWidth / max(size.width, 1), maxHeight / max(size.height, 1), 2)
            Image(nsImage: image)
                .resizable()
                .frame(width: size.width * scale, height: size.height * scale)
        }
    }
}

// MARK: - Seite mit Stempeln

/// Die große Seite in der Mitte samt ihrer Stempel. Stempel lassen sich mit der
/// Maus verschieben und per Kontextmenü entfernen; aus der Palette gezogene
/// Stempel landen dort, wo sie losgelassen werden.
struct StampedPage: View {
    @ObservedObject var model: AppModel
    let page: ScanPage
    let editable: Bool
    @State private var image: NSImage?
    @State private var drag: StampDrag?
    /// Scan-Animation: 0 = Seite verdeckt, 1 = fertig.
    @State private var reveal = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct StampDrag: Equatable {
        let id: UUID
        var offset: CGSize
    }

    private static let space = "stamped-page"

    var body: some View {
        GeometryReader { geometry in
            content(in: geometry.size)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: model.imageURL(page)) {
            guard let url = model.imageURL(page) else { return }
            let loaded = await Thumbnails.image(for: url, maxPixels: 2400)
            guard !Task.isCancelled else { return }
            // Erst mit geladenem Bild beginnen, sonst liefe der Strahl über eine leere Fläche.
            if loaded != nil, model.claimReveal(of: page.id), !reduceMotion { reveal = 0 }
            image = loaded
        }
    }

    @ViewBuilder
    private func content(in available: CGSize) -> some View {
        if let image, let size = model.pageSize(page), size.width > 0, size.height > 0,
           available.width > 0, available.height > 0 {
            // Punkt im PDF → Punkt auf dem Bildschirm. Stempel erscheinen so in echter Größe zur Seite.
            let scale = min(available.width / size.width, available.height / size.height)
            let frame = CGSize(width: size.width * scale, height: size.height * scale)
            let turned = page.rotation % 180 != 0
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .frame(width: turned ? frame.height : frame.width, height: turned ? frame.width : frame.height)
                    .rotationEffect(.degrees(Double(page.rotation)))
                    .frame(width: frame.width, height: frame.height)
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 14)
                    .modifier(ScanReveal(progress: reveal))
                    .onAppear {
                        if reveal < 1 { withAnimation(ScanReveal.animation) { reveal = 1 } }
                    }
                ForEach(page.stamps) { stamp in
                    stampView(stamp, frame: frame, scale: scale)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .coordinateSpace(.named(Self.space))
            .dropDestination(for: String.self) { items, location in
                guard editable, let first = items.first, first.hasPrefix(stampDragPrefix),
                      let id = UUID(uuidString: String(first.dropFirst(stampDragPrefix.count))),
                      let template = model.stampTemplates.first(where: { $0.id == id }) else { return false }
                model.placeStamp(template, on: page.id,
                                 at: CGPoint(x: location.x / frame.width, y: location.y / frame.height))
                return true
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    @ViewBuilder
    private func stampView(_ stamp: PlacedStamp, frame: CGSize, scale: CGFloat) -> some View {
        if let image = StampImages.image(stamp.face) {
            let bounds = StampRenderer.boundingSize(stamp.face)
            let offset = drag?.id == stamp.id ? drag?.offset ?? .zero : .zero
            Image(nsImage: image)
                .resizable()
                .frame(width: bounds.width * scale, height: bounds.height * scale)
                .shadow(color: drag?.id == stamp.id ? .black.opacity(0.35) : .clear, radius: 6, y: 3)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.space))
                        .onChanged { value in
                            guard editable else { return }
                            drag = StampDrag(id: stamp.id, offset: value.translation)
                        }
                        .onEnded { value in
                            defer { drag = nil }
                            guard editable else { return }
                            let x = (stamp.x * frame.width + value.translation.width) / frame.width
                            let y = (stamp.y * frame.height + value.translation.height) / frame.height
                            model.editStamp(stamp.id, on: page.id, undo: String(localized: "Stempel verschieben")) { $0.move(toX: x, y: y) }
                        }
                )
                .contextMenu {
                    if editable {
                        Button("Stempel entfernen", role: .destructive) { model.removeStamp(stamp.id, from: page.id) }
                    }
                }
                .help(editable ? "Ziehen zum Verschieben, Rechtsklick zum Entfernen" : "")
                .position(x: stamp.x * frame.width + offset.width, y: stamp.y * frame.height + offset.height)
        }
    }
}

// MARK: - Einstellungen

/// Vorlagen der Stempelpalette anlegen, ändern, sortieren und löschen.
struct StampSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selection: UUID?
    @State private var askReset = false
    @State private var asnMessage: String?
    @State private var isSyncing = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(model.stampTemplates) { template in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(stampColor: template.style.color))
                                .frame(width: 10, height: 10)
                            Text(template.name.isEmpty ? String(localized: "Ohne Namen") : template.name)
                                .lineLimit(1)
                        }
                        .tag(template.id)
                    }
                    .onMove { model.stampTemplates.move(fromOffsets: $0, toOffset: $1) }
                }
                Divider()
                HStack(spacing: 2) {
                    Button { add() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help("Neuen Stempel anlegen")
                    Button { remove() } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .disabled(selection == nil)
                        .help("Gewählten Stempel löschen")
                    Spacer()
                    Button("Standard …") { askReset = true }
                        .help("Die mitgelieferten Stempel wiederherstellen")
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(width: 210)

            Divider()

            if let id = selection, let template = binding(id) {
                editor(template)
            } else {
                ContentUnavailableView("Kein Stempel gewählt", systemImage: "seal",
                                       description: Text("Links einen Stempel wählen oder mit + einen neuen anlegen."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { if selection == nil { selection = model.stampTemplates.first?.id } }
        .confirmationDialog("Mitgelieferte Stempel wiederherstellen?", isPresented: $askReset) {
            Button("Wiederherstellen", role: .destructive) {
                model.stampTemplates = StampTemplate.defaults
                selection = model.stampTemplates.first?.id
            }
        } message: {
            Text("Eigene Änderungen an der Palette gehen verloren. Bereits gesetzte Stempel bleiben unverändert.")
        }
    }

    private func binding(_ id: UUID) -> Binding<StampTemplate>? {
        guard let current = model.stampTemplates.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { model.stampTemplates.first { $0.id == id } ?? current },
                       set: { value in
                           if let i = model.stampTemplates.firstIndex(where: { $0.id == id }) {
                               model.stampTemplates[i] = value
                           }
                       })
    }

    private func add() {
        let template = StampTemplate(name: String(localized: "Neuer Stempel"), text: String(localized: "TEXT\n{datum}"), style: StampStyle())
        model.stampTemplates.append(template)
        selection = template.id
    }

    private func remove() {
        guard let id = selection, let index = model.stampTemplates.firstIndex(where: { $0.id == id }) else { return }
        model.stampTemplates.remove(at: index)
        let remaining = model.stampTemplates
        selection = remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)].id
    }

    // MARK: Editor

    private func editor(_ template: Binding<StampTemplate>) -> some View {
        Form {
            Section {
                StampPreview(face: template.wrappedValue.face(asn: model.nextASN), maxWidth: 380, maxHeight: 130)
                    .frame(maxWidth: .infinity, minHeight: 150)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.white))
            }

            Section("Allgemein") {
                TextField("Name in der Palette", text: template.name)
                Picker("Art", selection: template.style.kind) {
                    ForEach(StampKind.allCases) { Text($0.label).tag($0) }
                }
            }

            switch template.wrappedValue.style.kind {
            case .text:
                Section("Text") {
                    TextEditor(text: template.text)
                        .font(.body)
                        .frame(height: 64)
                    placeholderHint
                }
            case .asn:
                Section("ASN-Etikett") {
                    TextField("Präfix", text: template.asnPrefix)
                    Stepper("Stellen: \(template.wrappedValue.asnDigits)", value: template.asnDigits, in: 1...10)
                    TextField("Untertitel", text: template.text, prompt: Text("z. B. {dokumenttyp}"))
                    Text("{dokumenttyp} wird durch den Dokumenttyp ersetzt und passt sich an, wenn du ihn später änderst. Das Tagesdatum steht immer darunter, außer der Untertitel enthält {datum} selbst.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack {
                        TextField("Nächste Nummer", value: $model.nextASN, format: .number.grouping(.never))
                        Button(isSyncing ? "Frage an …" : "Aus Paperless übernehmen") {
                            isSyncing = true
                            Task {
                                asnMessage = await model.syncNextASN(force: true)
                                isSyncing = false
                            }
                        }
                        .disabled(isSyncing || model.token.isEmpty)
                    }
                    if let asnMessage {
                        Text(asnMessage).font(.caption).foregroundStyle(.red)
                    }
                    Text("Jedes Dokument bekommt beim ersten Etikett die nächste Nummer, weitere Etiketten im selben Dokument dieselbe. Scanless sendet sie als Archivnummer mit; den QR-Code erkennt Paperless außerdem, wenn die ASN-Barcode-Erkennung aktiv ist.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    placeholderHint
                }
            }

            Section("Aussehen") {
                ColorPicker("Farbe", selection: colorBinding(template.style.color), supportsOpacity: false)
                slider(String(localized: "Schriftgröße"), value: template.style.fontSize, in: 6...48, step: 1, unit: "pt")
                Toggle("Fett", isOn: template.style.bold)
                Picker("Rahmen", selection: template.style.border) {
                    ForEach(StampBorder.allCases) { Text($0.label).tag($0) }
                }
                if template.wrappedValue.style.border != .none {
                    slider(String(localized: "Strichstärke"), value: template.style.borderWidth, in: 0.5...6, step: 0.5, unit: "pt")
                }
                slider(String(localized: "Innenabstand"), value: template.style.padding, in: 0...24, step: 1, unit: "pt")
                slider(String(localized: "Neigung"), value: template.style.rotation, in: -45...45, step: 1, unit: "°")
            }

            Section("Platzierung beim Anklicken") {
                Picker("Position", selection: template.position) {
                    ForEach(StampPosition.allCases) { Text($0.label).tag($0) }
                }
                slider(String(localized: "Abstand vom Rand"), value: template.margin, in: 0...80, step: 1, unit: "mm")
                Text("Auf die Seite gezogene Stempel landen dort, wo du sie loslässt. Verschieben geht jederzeit mit der Maus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .id(template.wrappedValue.id)
    }

    private var placeholderHint: some View {
        Text(String(localized: "Platzhalter:") + " " + StampText.placeholders.map { "\($0.token) = \($0.meaning)" }.joined(separator: ", "))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                        step: Double, unit: String) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: value, in: range, step: step)
                Text("\(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1)))) \(unit)")
                    .monospacedDigit()
                    .frame(width: 58, alignment: .trailing)
            }
        }
    }

    private func colorBinding(_ color: Binding<StampColor>) -> Binding<Color> {
        Binding(get: { Color(stampColor: color.wrappedValue) }, set: { newValue in
            guard let rgb = NSColor(newValue).usingColorSpace(.sRGB) else { return }
            color.wrappedValue = StampColor(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
        })
    }
}

extension Color {
    init(stampColor: StampColor) {
        self.init(.sRGB, red: stampColor.red, green: stampColor.green, blue: stampColor.blue)
    }
}
