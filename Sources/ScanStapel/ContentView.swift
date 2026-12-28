import ScanCore
import SwiftUI
import UniformTypeIdentifiers

/// Hauptfenster: Dokumente links, die aktuelle Seite groß in der Mitte,
/// Metadaten rechts im Inspektor. Leisten und Bedienelemente nutzen Liquid Glass.
struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scanner: ScannerService
    /// Aktives Eingabefeld; steuert die Tab-Reihenfolge über Dokumente hinweg.
    @State private var focus: FocusTarget?
    @State private var selectedDocumentID: UUID?
    /// nil = die neueste Seite des Dokuments zeigen.
    @State private var selectedPageID: UUID?
    @State private var showInspector = true
    @State private var showHelp = false
    @State private var documentToDelete: UUID?

    var body: some View {
        NavigationSplitView {
            DocumentSidebar(model: model, selection: $selectedDocumentID,
                            onDelete: { documentToDelete = $0 })
                .navigationSplitViewColumnWidth(min: 190, ideal: 270, max: 420)
                .toolbar {
                    // App-Name in der Titelleiste der Seitenleiste, rechts neben den Fensterknöpfen.
                    ToolbarItem(placement: .automatic) {
                        Text("Scanless")
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 6)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarSpacer(.flexible) // schiebt den Namen nach links an die Fensterknöpfe
                }
        } detail: {
            Stage(model: model, scanner: scanner, document: selectedDocument,
                  selectedPageID: $selectedPageID)
                .frame(minWidth: Stage.minimumWidth)
                .contentShape(Rectangle())
                .onTapGesture {
                    focus = nil
                    endTextEditing()
                }
        }
        .inspector(isPresented: $showInspector) {
            inspector
                .inspectorColumnWidth(min: 260, ideal: 340, max: 520)
        }
        .toolbar { toolbarContent }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .toolbar(removing: .title) // Der Name steht in der Seitenleiste.
        .background(KeyCatcher { key in
            switch key {
            case .space: model.scanNextPage()
            case .enter: break // Ein Dokument ist fertig, wenn es hochgeladen wird.
            case .n: model.scanNewDocument()
            case .up: stepDocument(-1)
            case .down: stepDocument(1)
            case .left: stepPage(-1)
            case .right: stepPage(1)
            }
        })
        .confirmationDialog(deleteTitle, isPresented: askDelete) {
            Button("Löschen", role: .destructive) {
                if let id = documentToDelete { model.change(undo: String(localized: "Dokument löschen")) { $0.removeDocument(id) } }
                documentToDelete = nil
            }
        } message: {
            Text("Mit ⌘Z holst du es zurück, solange Scanless geöffnet ist.")
        }
        .alert(asnWarningTitle, isPresented: askASNWarning) {
            Button("Neue Nummern vergeben und senden") {
                run { Task { await model.uploadAll(renumberConflicts: true) } }
            }
            Button("Nicht senden", role: .cancel) {
                // Zum ersten betroffenen Dokument springen, um es zu prüfen.
                if let first = model.asnConflicts.first { selectedDocumentID = first.documentID }
                model.cancelASNWarning()
            }
        } message: {
            Text(asnWarningMessage)
        }
        .onAppear {
            selectedDocumentID = model.batch.openDocumentID ?? model.batch.documents.last?.id
            syncScanTarget()
        }
        .onChange(of: scanner.isBusy) { _, busy in
            // Während eines Einzugs wird nicht umgelenkt. Danach zeigt die Auswahl
            // das Dokument, in dem die Seiten gelandet sind.
            guard !busy else { return }
            if let open = model.batch.openDocumentID, open != selectedDocumentID {
                selectedDocumentID = open
            } else {
                syncScanTarget()
            }
        }
        .onChange(of: model.batch.openDocumentID) { _, id in
            if let id { selectedDocumentID = id }
        }
        .onChange(of: openPageCount) { _, _ in
            // Neu gescannte Seite sofort groß zeigen.
            if selectedDocumentID == model.batch.openDocumentID { selectedPageID = restoredPage }
        }
        .onChange(of: model.restored) { _, restored in
            // Nach dem Widerrufen dorthin springen, wo sich etwas geändert hat.
            guard let focus = restored?.focus else { return }
            selectedDocumentID = focus.documentID
            if let page = focus.pageID { selectedPageID = page }
        }
        .onChange(of: focus) { _, new in
            if let new, new.document != selectedDocumentID { selectedDocumentID = new.document }
        }
        .onChange(of: selectedDocumentID) { _, id in
            selectedPageID = restoredPage
            syncScanTarget()
            if let current = focus, current.document != id {
                focus = nil
                endTextEditing()
            }
        }
    }

    // MARK: Auswahl

    /// Gescannt wird immer ins ausgewählte Dokument. Ist keins ausgewählt (oder das
    /// ausgewählte schon gesendet), beginnt das nächste Blatt ein neues Dokument.
    private func syncScanTarget() {
        guard !scanner.isBusy else { return }
        if let id = selectedDocumentID, model.batch.document(id)?.state.isEditable == true {
            if model.batch.openDocumentID != id { model.change { $0.reopen(id) } }
        } else if model.batch.openDocumentID != nil {
            model.change { $0.finishOpenDocument() }
        }
    }

    private var selectedDocument: ScanDocument? {
        selectedDocumentID.flatMap(model.batch.document) ?? model.batch.documents.last
    }

    /// Die Seite, die in der Mitte groß zu sehen ist.
    private var currentPage: ScanPage? {
        guard let document = selectedDocument else { return nil }
        return document.pages.first { $0.id == selectedPageID } ?? document.pages.last
    }

    /// Gerade zurückgeholte Seite des gewählten Dokuments.
    private var restoredPage: UUID? {
        model.restored.flatMap { $0.focus.documentID == selectedDocumentID ? $0.focus.pageID : nil }
    }

    private var openPageCount: Int {
        model.batch.openDocumentID.flatMap { model.batch.document($0)?.pages.count } ?? 0
    }

    private func number(of document: ScanDocument) -> Int {
        (model.batch.documents.firstIndex { $0.id == document.id } ?? 0) + 1
    }

    @ViewBuilder private var inspector: some View {
        if let document = selectedDocument {
            DocumentInspector(model: model, document: document, number: number(of: document),
                              pageID: currentPage?.id,
                              pageNumber: currentPage.flatMap { page in document.pages.firstIndex { $0.id == page.id } }.map { $0 + 1 },
                              focus: $focus, moveFocus: moveFocus,
                              uploadCount: model.uploadable.count,
                              canUpload: !(model.uploadable.isEmpty || model.isUploading || model.isCreating || scanner.isBusy),
                              onUpload: { run { Task { await model.uploadAll() } } },
                              onDelete: { documentToDelete = document.id })
                .id(document.id)
        } else {
            ContentUnavailableView("Kein Dokument", systemImage: "doc.text.magnifyingglass",
                                   description: Text("Nach dem ersten Scan stehen hier Titel, Korrespondent, Dokumenttyp und Tags."))
        }
    }

    /// ↑/↓: vorheriges/nächstes Dokument in der Liste.
    private func stepDocument(_ delta: Int) {
        let ids = model.batch.documents.map(\.id)
        guard !ids.isEmpty else { return }
        let current = selectedDocument.flatMap { doc in ids.firstIndex(of: doc.id) } ?? 0
        selectedDocumentID = ids[min(max(current + delta, 0), ids.count - 1)]
    }

    /// ←/→: vorherige/nächste Seite des gewählten Dokuments.
    private func stepPage(_ delta: Int) {
        guard let pages = selectedDocument?.pages, !pages.isEmpty else { return }
        let current = pages.firstIndex { $0.id == selectedPageID } ?? pages.count - 1
        selectedPageID = pages[min(max(current + delta, 0), pages.count - 1)].id
    }

    /// Tab-Reihenfolge über alle bearbeitbaren Dokumente. Nach den Tags des
    /// letzten Dokuments endet die Eingabe, damit die Scan-Tasten wieder greifen.
    private func moveFocus(from current: FocusTarget, forward: Bool) {
        let order = model.batch.documents.filter { $0.state.isEditable && $0.origin == nil }.flatMap { doc in
            MetaField.allCases.map { FocusTarget(document: doc.id, field: $0) }
        }
        let next = order.firstIndex(of: current).map { $0 + (forward ? 1 : -1) }
        if let next, order.indices.contains(next) {
            focus = order[next]
        } else {
            focus = nil
            endTextEditing()
        }
    }

    // MARK: Werkzeugleiste

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            ScannerStatus(scanner: scanner)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            SettingsLink {
                Label("Einstellungen", systemImage: "gearshape")
            }
            .help("Einstellungen öffnen (⌘,)")
            Button { showHelp.toggle() } label: {
                Label("Hilfe", systemImage: "questionmark.circle")
            }
            .help("Tastenkürzel und Bedienung")
            .popover(isPresented: $showHelp, arrowEdge: .bottom) { HelpView() }
            Button { showInspector.toggle() } label: {
                Label("Informationen", systemImage: "sidebar.trailing")
            }
            .help("Informationen ein-/ausblenden")
        }
    }

    private func run(_ action: @MainActor () -> Void) {
        focus = nil
        endTextEditing()
        action()
    }

    // MARK: Dialoge

    private var askASNWarning: Binding<Bool> {
        Binding(get: { !model.asnConflicts.isEmpty },
                set: { if !$0 { model.cancelASNWarning() } })
    }

    private var asnWarningTitle: String {
        model.asnConflicts.count == 1 ? String(localized: "Archivnummer schon vergeben") : String(localized: "Archivnummern schon vergeben")
    }

    private var asnWarningMessage: String {
        let lines = model.asnConflicts.map { "ASN \($0.asn) – \($0.name)" }
        return String(localized: "In Paperless gibt es diese Nummern schon (eventuell im Papierkorb):") + "\n\n"
            + lines.joined(separator: "\n")
            + "\n\n" + String(localized: "Nichts wurde gesendet. Neue Nummern ändern auch die Etiketten auf den Seiten.")
    }

    private var askDelete: Binding<Bool> {
        Binding(get: { documentToDelete != nil }, set: { if !$0 { documentToDelete = nil } })
    }

    private var deleteTitle: String {
        guard let id = documentToDelete, let document = model.batch.document(id) else { return String(localized: "Dokument löschen?") }
        return String(localized: "Dokument \(number(of: document)) aus dem Stapel löschen?")
    }
}

// MARK: - Scannerstatus

struct ScannerStatus: View {
    @ObservedObject var scanner: ScannerService

    var body: some View {
        let name = scanner.selected?.name ?? "Scanner"
        HStack(spacing: 6) {
            switch scanner.state {
            case .searching:
                ProgressView().controlSize(.small)
                Text("Suche Scanner …").foregroundStyle(.secondary)
            case .ready:
                Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(.green)
                Text("\(name) bereit")
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Verbinde …")
            case .scanning:
                ProgressView().controlSize(.small)
                Text("Scannt …")
            case .problem(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(message).lineLimit(1).help(message)
            }
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Hinweis ohne Verbindung

/// Ohne Verbindung sind die Auswahllisten leer. Der Hinweis sagt, warum, und
/// verschwindet von selbst, sobald es wieder geht.
struct ConnectionNotice: View {
    @ObservedObject var model: AppModel
    let problem: AppModel.ConnectionProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch problem {
            case .setup:
                Label("Noch nicht mit Paperless verbunden", systemImage: "network").font(.headline)
                text(String(localized: "Server und API-Token fehlen noch. Scannen geht schon."))
                settings
            case .failed(let message, let retrying):
                Label("Keine Verbindung zu Paperless", systemImage: "network.slash").font(.headline)
                text(retrying ? message + " " + String(localized: "Scanless versucht es von selbst weiter.") : message)
                HStack(spacing: 8) {
                    if model.isConnecting {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Erneut versuchen") { Task { await model.connect() } }
                    }
                    settings
                }
            }
        }
        .controlSize(.small)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.14)))
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private func text(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .foregroundStyle(.secondary)
            .lineLimit(5)
            .fixedSize(horizontal: false, vertical: true)
            .help(message)
    }

    private var settings: some View { SettingsLink { Text("Einstellungen …") } }
}

// MARK: - Seitenleiste

struct DocumentSidebar: View {
    @ObservedObject var model: AppModel
    @Binding var selection: UUID?
    let onDelete: (UUID) -> Void
    @State private var showImporter = false
    @State private var isDropTargeted = false
    @State private var isImporting = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Untereinander statt übereinander: Bei voller Liste würden die Zeilen
        // sonst hinter den Knöpfen durchscheinen und sie unlesbar machen.
        VStack(spacing: 0) {
            documentList
            Divider()
            if let problem = model.connectionProblem { ConnectionNotice(model: model, problem: problem) }
            summary
            addBar
            versionLine
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.accentColor.opacity(0.08)))
                    .overlay(Label("Als neue Dokumente einfügen", systemImage: "square.and.arrow.down")
                        .font(.headline))
                    .padding(8)
                    .allowsHitTesting(false)
            }
        }
        // Dateien aus dem Finder: jede Datei wird ein eigenes Dokument.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            importFiles(files)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf, .image],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { importFiles(urls) }
        }
    }

    private var documentList: some View {
        List(selection: $selection) {
            ForEach(Array(model.batch.documents.enumerated()), id: \.element.id) { index, document in
                DocumentRow(model: model, document: document, number: index + 1)
                    .tag(document.id)
                    .contextMenu { menu(for: document) }
                    .dropDestination(for: String.self) { items, _ in
                        guard document.state.isEditable, let first = items.first,
                              let id = UUID(uuidString: first) else { return false }
                        model.change(undo: String(localized: "Seite verschieben")) { $0.movePage(id, to: document.id, before: nil) }
                        return true
                    }
            }
        }
        .overlay {
            if model.batch.documents.isEmpty {
                ContentUnavailableView("Noch keine Dokumente", systemImage: "tray",
                                       description: Text("Scanne ein Blatt, zieh PDFs oder Bilder hierher oder lege unten ein Dokument an."))
            }
        }
    }

    /// Dokumente ohne Scannen in den Stapel holen: leer, aus Dateien oder aus Paperless.
    private var addBar: some View {
        GlassEffectContainer(spacing: 8) {
            VStack(spacing: 8) {
                Button {
                    selection = model.addEmptyDocument()
                } label: {
                    Label("Leeres Dokument", systemImage: "doc.badge.plus")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .keyboardShortcut("n", modifiers: .command)
                .help("Leeres Dokument anlegen (⌘N). Das nächste gescannte Blatt landet darin.")

                Button {
                    showImporter = true
                } label: {
                    if isImporting {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Label("Dateien importieren …", systemImage: "square.and.arrow.down")
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(isImporting)
                .help("PDFs oder Bilder als neue Dokumente einfügen (⌘O). Geht auch per Drag and drop.")

                Button { openWindow(id: "archive") } label: {
                    Label("Paperless durchsuchen", systemImage: "magnifyingglass")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .keyboardShortcut("f", modifiers: .command)
                .help("Dokumente in Paperless suchen, lesen und bearbeiten (⌘F)")
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .font(.body.weight(.medium))
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func importFiles(_ urls: [URL]) {
        isImporting = true
        Task {
            let added = await model.importFiles(urls)
            if let last = added.last { selection = last }
            isImporting = false
        }
    }

    @ViewBuilder private func menu(for document: ScanDocument) -> some View {
        if document.state.isEditable && model.batch.openDocumentID != document.id {
            Button("Hier weiterscannen") { model.change { $0.reopen(document.id) } }
        }
        if model.batch.canMergeWithPrevious(document.id) {
            Button("Mit vorigem Dokument zusammenfügen") { model.change(undo: String(localized: "Dokumente zusammenfügen")) { $0.mergeWithPrevious(document.id) } }
        }
        if document.state.isEditable {
            Divider()
            Button("Löschen …", role: .destructive) { onDelete(document.id) }
        }
    }

    /// Steht in der Info.plist; build.sh setzt sie aus dem Git-Tag.
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    /// Umfang des Stapels, direkt unter der Liste.
    private var summary: some View {
        let pages = model.batch.documents.reduce(0) { $0 + $1.pages.count }
        return VStack(alignment: .leading, spacing: 6) {
            Text([String(localized: "\(model.batch.documents.count) Dokumente"), String(localized: "\(pages) Seiten")].joined(separator: " · "))
                .font(.body)
                .foregroundStyle(.secondary)
            if model.batch.documents.contains(where: \.state.isDone) {
                Button("Erledigte entfernen") { model.change(undo: String(localized: "Erledigte entfernen")) { $0.removeDone() } }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    @ViewBuilder private var versionLine: some View {
        if let version = Self.version {
            Text("Version \(version)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 10)
        }
        Color.clear.frame(height: 12)
    }
}

struct DocumentRow: View {
    @ObservedObject var model: AppModel
    let document: ScanDocument
    let number: Int

    private var isOpen: Bool { model.batch.openDocumentID == document.id }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let first = document.pages.first {
                    PageImage(url: model.imageURL(first), rotation: first.rotation, maxPixels: 240)
                } else {
                    Image(systemName: "doc").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(2)
                Text(subtitle).font(.body).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            stateIcon
                .font(.title2)
        }
        .padding(.vertical, 6)
    }

    private var title: String {
        let trimmed = document.title.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? String(localized: "Dokument \(number)") : trimmed
    }

    private var subtitle: String {
        var parts = [document.pages.isEmpty ? String(localized: "Leer")
                     : String(localized: "\(document.pages.count) Seiten")]
        if let id = document.correspondentID,
           let name = model.lookups.correspondents.first(where: { $0.id == id })?.name {
            parts.append(name)
        }
        if document.origin != nil { parts.insert(document.hasChanges ? String(localized: "Neue Version") : String(localized: "Aus Paperless"), at: 0) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var stateIcon: some View {
        switch document.state {
        case .draft:
            if isOpen {
                Image(systemName: "record.circle")
                    .foregroundStyle(Color.accentColor)
                    .symbolEffect(.pulse)
                    .help("Offen, nimmt die nächste Seite auf")
            }
        case .uploading, .processing:
            ProgressView().controlSize(.small)
        case .done(let note):
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help(note ?? String(localized: "In Paperless"))
        case .failed(let message):
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).help(message)
        }
    }
}

// MARK: - Bühne mit großer Seite

struct Stage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scanner: ScannerService
    let document: ScanDocument?
    @Binding var selectedPageID: UUID?
    @State private var askDeletePage = false

    private var page: ScanPage? {
        guard let document else { return nil }
        return document.pages.first { $0.id == selectedPageID } ?? document.pages.last
    }

    private var editable: Bool { document?.state.isEditable ?? false }

    /// Darunter wird die Mitte unbrauchbar; Seitenleiste und Inspektor geben vorher nach.
    static let minimumWidth: CGFloat = 360

    var body: some View {
        ZStack {
            backdrop
                .backgroundExtensionEffect()
                .ignoresSafeArea()

            VStack(spacing: 18) {
                ScanActions(model: model, scanner: scanner)
                if let document, let page {
                    bigPage(page)
                    pageControls(document, page: page)
                    Filmstrip(model: model, document: document, selectedPageID: page.id,
                              onSelect: { selectedPageID = $0 })
                } else {
                    Spacer()
                    emptyState
                    Spacer()
                }
                KeyHints()
            }
            .padding(24)
        }
        .overlay(alignment: .top) {
            VStack(spacing: 8) {
                scanBanner
                if let message = model.errorMessage {
                    ErrorToast(message: message, color: .red) { model.errorMessage = nil }
                }
            }
            .padding(.top, 104) // unter den Scan-Knöpfen
            .environment(\.colorScheme, .dark)
            .animation(.smooth(duration: 0.25), value: model.errorMessage)
            .animation(.smooth(duration: 0.25), value: scanner.state)
        }
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.25), value: page?.id)
        .confirmationDialog("Seite löschen?", isPresented: $askDeletePage) {
            Button("Löschen", role: .destructive) {
                if let page { model.change(undo: String(localized: "Seite löschen")) { $0.removePage(page.id) } }
                selectedPageID = nil
            }
        }
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.11, green: 0.13, blue: 0.22),
                                    Color(red: 0.03, green: 0.04, blue: 0.08)],
                           startPoint: .top, endPoint: .bottom)
            if let page {
                // Die Seite selbst, stark verwischt, färbt den Raum ein.
                PageImage(url: model.imageURL(page), rotation: page.rotation, maxPixels: 200)
                    .scaleEffect(1.6)
                    .blur(radius: 70)
                    .opacity(0.35)
            }
            RadialGradient(colors: [Color.accentColor.opacity(0.25), .clear],
                           center: .top, startRadius: 0, endRadius: 600)
        }
    }

    private func bigPage(_ page: ScanPage) -> some View {
        StampedPage(model: model, page: page, editable: editable)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(page.id)
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
    }

    private func pageControls(_ document: ScanDocument, page: ScanPage) -> some View {
        let index = document.pages.firstIndex { $0.id == page.id } ?? 0
        // Breit: Symbol und Text. Schmal: nur Symbole, Text als Tooltip.
        return ViewThatFits(in: .horizontal) {
            pageControlRow(document, page: page, index: index, compact: false)
            pageControlRow(document, page: page, index: index, compact: true)
        }
    }

    private func pageControlRow(_ document: ScanDocument, page: ScanPage, index: Int, compact: Bool) -> some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                Text(compact ? "\(index + 1)/\(document.pages.count)" : "Seite \(index + 1) von \(document.pages.count)")
                    .font(.callout.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect()
                Button { model.change(undo: String(localized: "Seite drehen")) { $0.rotatePage(page.id) } } label: {
                    Label("Drehen", systemImage: "rotate.right")
                }
                .help("Drehen")
                if index > 0 {
                    Button { model.change(undo: String(localized: "Dokument trennen")) { $0.split(before: page.id) } } label: {
                        Label("Ab hier neues Dokument", systemImage: "scissors")
                    }
                    .help("Hier trennen: Ab dieser Seite beginnt ein neues Dokument")
                }
                Button(role: .destructive) { askDeletePage = true } label: {
                    Label("Seite löschen", systemImage: "trash")
                }
                .help("Seite löschen")
            }
            .labelStyle(CompactLabelStyle(compact: compact))
            .lineLimit(1)
            .fixedSize()
            .buttonStyle(.glass)
            .disabled(!editable)
        }
    }

    /// Ohne Dokument: Einstieg ins Scannen. Bei einem leeren Dokument: Hinweis,
    /// wie es befüllt wird.
    private var emptyState: some View {
        let emptyDocument = document.flatMap { $0.state.isEditable ? $0 : nil }
        return VStack(spacing: 14) {
            Image(systemName: emptyDocument == nil ? "doc.viewfinder" : "doc.badge.plus")
                .font(.system(size: 64, weight: .light))
                .symbolEffect(.pulse, isActive: scanner.isBusy)
            Text(emptyDocument == nil ? "Bereit zum Scannen" : "Leeres Dokument")
                .font(.largeTitle.bold())
            Text(scanner.usesFlatbed ? "Vorlage auf die Glasplatte legen und die Leertaste drücken."
                 : model.autoScan ? "Blatt in den Einzug legen, der Scan startet von selbst."
                 : "Blatt in den Einzug legen und die Leertaste drücken.")
                .font(.title3)
                .foregroundStyle(.secondary)
            if emptyDocument != nil {
                Text("Oder Seiten eines anderen Dokuments links auf dieses Dokument ziehen.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            Button {
                endTextEditing()
                // Ein leeres Dokument zuerst öffnen, damit die Seite dort landet.
                if let emptyDocument { model.change { $0.reopen(emptyDocument.id) } }
                model.scanNextPage()
            } label: {
                Label("Seite scannen", systemImage: "doc.viewfinder")
                    .padding(.horizontal, 10)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(scanner.selected == nil || scanner.isBusy)
            .padding(.top, 6)
        }
        .padding(44)
        .glassEffect(in: .rect(cornerRadius: 34))
        .multilineTextAlignment(.center)
    }

    @ViewBuilder private var scanBanner: some View {
        switch scanner.state {
        case .connecting, .scanning:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(scanner.state == .scanning ? "Scannt …" : "Verbinde mit Scanner …")
                Button("Abbrechen") { scanner.cancel() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassEffect()
            .transition(.move(edge: .top).combined(with: .opacity))
        case .problem(let message):
            ErrorToast(message: message, color: .orange) { scanner.dismissProblem() }
        default:
            EmptyView()
        }
    }
}

/// Fehlermeldung als Glasstreifen: verschwindet nach 8 Sekunden von selbst
/// oder per Klick. Solange die Maus darüber ist, bleibt sie stehen.
struct ErrorToast: View {
    let message: String
    let color: Color
    let onClose: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(color)
            Text(message)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Meldung schließen")
        }
        .font(.body.weight(.medium))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: 560)
        .glassEffect(.regular.tint(color.opacity(0.25)), in: .rect(cornerRadius: 16))
        .onHover { isHovering = $0 }
        .task(id: "\(message)|\(isHovering)") {
            guard !isHovering else { return }
            try? await Task.sleep(for: .seconds(8))
            if !Task.isCancelled { onClose() }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Die drei Scan-Aktionen groß über der Seite.
struct ScanActions: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scanner: ScannerService
    @StateObject private var phone = PhoneCamera()

    private var cannotScan: Bool { scanner.selected == nil || scanner.isBusy }

    var body: some View {
        // Breit: Symbol, Text und Taste. Schmal: kürzere Texte. Ganz schmal: nur Symbole.
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.short)
            row(.iconOnly)
        }
        .background(PhoneCameraReceiver(camera: phone) { captures in
            Task { await model.addCaptures(captures) }
        })
    }

    enum Size { case full, short, iconOnly }

    private func row(_ size: Size) -> some View {
        GlassEffectContainer(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                action(String(localized: "Seite scannen"),
                       icon: "doc.viewfinder", key: String(localized: "Leertaste"), prominent: true, size: size,
                       disabled: cannotScan, perform: model.scanNextPage)
                action(size == .full ? String(localized: "Neues Dokument scannen") : String(localized: "Neues Dokument"),
                       icon: "plus.rectangle.on.rectangle", key: "N", size: size,
                       disabled: cannotScan, perform: model.scanNewDocument)
                // Ohne Scanner nutzbar, aber nicht mitten in einen Einzug hinein.
                action(String(localized: "Vom iPhone"), icon: "iphone", size: size, disabled: scanner.isBusy,
                       help: String(localized: "Mit iPhone oder iPad fotografieren oder scannen, die Seite landet im aktuellen Dokument"),
                       perform: phone.showMenu)
            }
        }
    }

    @ViewBuilder
    private func action(_ title: String, icon: String, key: String? = nil, prominent: Bool = false, size: Size,
                        disabled: Bool, help: String? = nil, perform: @escaping @MainActor () -> Void) -> some View {
        Group {
            let button = Button {
                endTextEditing()
                perform()
            } label: {
                Label(title, systemImage: icon)
                    .labelStyle(CompactLabelStyle(compact: size == .iconOnly))
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
            }
            .help(help ?? key.map { "\(title) (\($0))" } ?? title)
            .controlSize(.extraLarge)
            .disabled(disabled)
            if prominent {
                button.buttonStyle(.glassProminent)
            } else {
                button.buttonStyle(.glass)
            }
        }
    }
}

/// Dezente Erinnerung an die Navigationstasten am unteren Rand der Bühne.
struct KeyHints: View {
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                hint("↑ ↓", String(localized: "Dokument wechseln"))
                hint("← →", String(localized: "Seite wechseln"))
                hint("⇥", String(localized: "nächstes Feld"))
            }
            HStack(spacing: 12) {
                hint("↑ ↓", String(localized: "Dokument"))
                hint("← →", String(localized: "Seite"))
            }
            Color.clear.frame(height: 0) // zu schmal: Hinweise ausblenden
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Text(key)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .glassEffect(in: .rect(cornerRadius: 6))
            Text(text)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// Zeigt Symbol und Text oder – wenn es eng wird – nur das Symbol.
struct CompactLabelStyle: LabelStyle {
    let compact: Bool

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            HStack(spacing: 6) {
                configuration.icon
                configuration.title
            }
        }
    }
}

// MARK: - Inspektor

struct DocumentInspector: View {
    @ObservedObject var model: AppModel
    let document: ScanDocument
    let number: Int
    /// Die groß angezeigte Seite; dorthin setzt die Stempelpalette.
    let pageID: UUID?
    let pageNumber: Int?
    @Binding var focus: FocusTarget?
    /// Springt zum nächsten (true) oder vorigen Feld, auch in andere Dokumente.
    let moveFocus: (FocusTarget, Bool) -> Void
    /// Anzahl der Dokumente, die „Senden“ überträgt (alle noch nicht gesendeten).
    let uploadCount: Int
    let canUpload: Bool
    let onUpload: () -> Void
    let onDelete: () -> Void
    /// Suchbegriff im aktiven Auswahlfeld; nil = noch nichts getippt.
    @State private var query: String?
    @State private var highlight = 0
    /// Trefferliste sichtbar? Geht beim Tippen (oder ↑↓) auf, nach einer
    /// Auswahl oder mit Esc wieder zu. Der Fokus bleibt davon unberührt.
    @State private var listOpen = false
    /// Zeiger über der Trefferliste: Ein Klick dort beendet die Eingabe nicht.
    @State private var pointerInList = false
    @State private var showCalendar = false
    @State private var calendarClosed = Date.distantPast

    private var isOpen: Bool { model.batch.openDocumentID == document.id }
    private var editable: Bool { document.state.isEditable }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if document.origin != nil { originNote }
                VStack(alignment: .leading, spacing: 18) {
                    suggestionRow
                    section(String(localized: "Titel")) {
                        KeyField(placeholder: String(localized: "Titel (optional)"), text: field(\.title),
                                 isFocused: activeField == .title,
                                 onFocus: { focus = target(.title) },
                                 onEndEditing: { endEditing(.title) },
                                 onCommand: { handle($0, in: .title) })
                        if let title = suggestedTitle {
                            SuggestionChip(text: title) { accept { $0.title = title } }
                        }
                    }
                    createdSection
                    lookupSection(.correspondent, title: String(localized: "Korrespondent"))
                    lookupSection(.documentType, title: String(localized: "Dokumenttyp"))
                    lookupSection(.storagePath, title: String(localized: "Speicherpfad"))
                    lookupSection(.tags, title: String(localized: "Tags"))
                }
                // Bei einer Arbeitskopie gehören die Angaben dem Original in Paperless.
                .disabled(!editable || document.origin != nil)

                section(String(localized: "Stempel")) {
                    StampPalette(model: model, pageID: pageID, pageNumber: pageNumber, editable: editable)
                }

                sendRow

                if case .failed(let message) = document.state {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                }
                actions
            }
            .padding(20)
            .inspectorCard()
            .padding(12)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(headerTitle)
                .font(.title.bold())
                .lineLimit(3)
            if headerTitle != String(localized: "Dokument \(number)") {
                Text("Dokument \(number)")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
            badge
        }
    }

    private var originNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(document.hasChanges ? "Wird als neue Version gesendet" : "Noch nichts geändert",
                  systemImage: "clock.arrow.circlepath")
                .font(.headline)
            Text("Das ist eine Arbeitskopie aus Paperless. Seiten kannst du dazuscannen, verschieben, drehen, löschen oder abtrennen. Das Original bleibt als frühere Version erhalten. Abgetrennte Seiten werden ein neues Dokument.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(0.1)))
    }

    /// Eingegebener Titel, sonst „Dokument N“.
    private var headerTitle: String {
        let title = current.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? String(localized: "Dokument \(number)") : title
    }

    @ViewBuilder private var badge: some View {
        HStack(spacing: 6) {
            switch document.state {
            case .draft:
                if isOpen {
                    Image(systemName: "record.circle").symbolEffect(.pulse)
                    Text("Offen, nimmt die nächste Seite auf")
                } else {
                    Text("\(document.pages.count) Seiten")
                }
            case .uploading:
                ProgressView().controlSize(.small)
                Text("Wird hochgeladen …")
            case .processing:
                ProgressView().controlSize(.small)
                Text("Paperless verarbeitet …")
            case .done(let note):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("In Paperless").help(note ?? "")
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                Text("Nicht übertragen")
            }
        }
        .font(.body.weight(.medium))
        .foregroundStyle(isOpen ? Color.accentColor : .primary)
    }

    @ViewBuilder private var actions: some View {
        if editable {
            VStack(alignment: .leading, spacing: 8) {
                if !isOpen {
                    Button { model.change { $0.reopen(document.id) } } label: {
                        Label("Hier weiterscannen", systemImage: "arrow.uturn.forward")
                    }
                }
                if model.batch.canMergeWithPrevious(document.id) {
                    Button { model.change(undo: String(localized: "Dokumente zusammenfügen")) { $0.mergeWithPrevious(document.id) } } label: {
                        Label("Mit vorigem Dokument zusammenfügen", systemImage: "arrow.triangle.merge")
                    }
                }
            }
            .buttonStyle(.glass)
        }
    }

    /// Senden (grün) mit Mülleimer (rot) daneben, direkt unter den Feldern.
    private var sendRow: some View {
        HStack(spacing: 10) {
            Button(action: onUpload) {
                Label(uploadCount == 1 ? "An Paperless senden" : "\(uploadCount) an Paperless senden",
                      systemImage: "paperplane.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .tint(.green)
            .controlSize(.large)
            .disabled(!canUpload)
            .help("Alle noch nicht gesendeten Dokumente an Paperless senden")

            if editable {
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
                .buttonStyle(.glassProminent)
                .tint(.red)
                .controlSize(.large)
                .help("Dokument löschen")
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.primary)
            content()
        }
    }

    // MARK: Datum

    /// Leer lassen heißt: Paperless liest das Datum selbst aus dem Text.
    private var createdSection: some View {
        section(String(localized: "Datum")) {
            HStack(spacing: 6) {
                // Gilt schon beim Tippen, damit „Senden“ ohne Verlassen des Feldes nichts übergeht.
                KeyField(placeholder: String(localized: "Erkennt Paperless selbst"),
                         text: Binding(get: { displayText(.created) }, set: { text in
                             query = text
                             setCreated(DocumentDate.parse(text))
                         }),
                         isFocused: activeField == .created,
                         onFocus: {
                             if activeField != .created { closeList() }
                             focus = target(.created)
                         },
                         onEndEditing: { endEditing(.created) },
                         onCommand: { handle($0, in: .created) })
                Button(action: openCalendar) {
                    Image(systemName: "calendar")
                        .foregroundStyle(showCalendar ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help("Datum im Kalender wählen")
                .accessibilityLabel("Datum im Kalender wählen")
                .popover(isPresented: $showCalendar, arrowEdge: .bottom) { calendar }
                .onChange(of: showCalendar) { _, open in if !open { calendarClosed = Date() } }
            }
            if activeField == .created, let query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                if let date = DocumentDate.display(current.created) {
                    Text("Wird als \(date) gesendet").font(.callout).foregroundStyle(.secondary)
                } else {
                    Text("Noch kein gültiges Datum, z. B. \(DocumentDate.display("2026-12-27") ?? "")").font(.callout).foregroundStyle(.orange)
                }
            }
        }
    }

    /// Erst die Texteingabe beenden, dann öffnen: Nähme das Popover dem Feld den
    /// Fokus, änderte dessen Ende mitten im Aufbau den Zustand.
    private func openCalendar() {
        // Der Klick auf den Knopf hat das offene Popover gerade geschlossen; nicht gleich wieder öffnen.
        guard Date().timeIntervalSince(calendarClosed) > 0.4 else { return }
        focus = nil
        endTextEditing()
        closeList()
        DispatchQueue.main.async { showCalendar = true }
    }

    private var calendar: some View {
        VStack(spacing: 10) {
            DatePicker("Datum", selection: Binding(get: { DocumentDate.date(current.created) ?? Date() },
                                                   set: { closeList(); setCreated(DocumentDate.iso($0)) }),
                       displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
            HStack {
                Button("Kein Datum") { closeList(); setCreated(nil); showCalendar = false }
                Spacer()
                Button("Heute") { closeList(); setCreated(DocumentDate.iso(Date())); showCalendar = false }
            }
        }
        .fixedSize()
        .padding(12)
    }

    private func setCreated(_ value: String?) {
        model.change { $0.edit(document.id) { $0.created = value } }
    }

    // MARK: Auswahlfelder mit Suche

    private func lookupSection(_ kind: MetaField, title: String) -> some View {
        section(title) {
            if kind == .tags { selectedTagChips }
            KeyField(placeholder: kind == .tags ? String(localized: "Tag suchen …") : String(localized: "\(title) suchen …"),
                     text: Binding(get: { displayText(kind) }, set: {
                         query = $0
                         highlight = 0
                         listOpen = true
                     }),
                     isFocused: activeField == kind,
                     onFocus: {
                         if activeField != kind { closeList() }
                         focus = target(kind)
                     },
                     onEndEditing: { endEditing(kind) },
                     onCommand: { handle($0, in: kind) })
                .help(selectedNames(kind).joined(separator: ", "))
            if activeField == kind && listOpen {
                SuggestionList(matches: matches(kind), selected: selectedIDs(kind),
                               highlight: highlight, hint: hint(kind), newName: newName(kind),
                               onChoose: { choose($0, in: kind) },
                               onCreate: { create($0, in: kind) })
                    .onHover { pointerInList = $0 }
            } else {
                suggestionChips(kind)
            }
        }
    }

    // MARK: Vorschläge der lokalen KI

    private var suggestion: MetadataSuggestion? { model.suggestion(for: current) }

    /// Vorschläge gibt es nur für leere Felder; Tags kommen dazu.
    private var suggestedTitle: String? {
        current.title.isEmpty ? suggestion?.title : nil
    }

    private var suggestedCorrespondent: NamedItem? {
        guard current.correspondentID == nil, let sender = suggestion?.sender else { return nil }
        return SenderMatch.find(sender, in: model.lookups.correspondents)
    }

    /// Absender, den Paperless noch nicht kennt.
    private var newCorrespondent: String? {
        guard model.isConnected, current.correspondentID == nil, let sender = suggestion?.sender,
              SenderMatch.find(sender, in: model.lookups.correspondents) == nil else { return nil }
        return sender
    }

    private var suggestedDocumentType: NamedItem? {
        guard current.documentTypeID == nil else { return nil }
        return suggestion?.documentType.flatMap { model.lookups.documentTypes.named($0) }
    }

    private var suggestedTags: [NamedItem] {
        (suggestion?.tags ?? []).compactMap { model.lookups.tags.named($0) }.filter { !current.tagIDs.contains($0.id) }
    }

    @ViewBuilder private var suggestionRow: some View {
        if model.analyzingID == document.id, suggestion == nil {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Vorschläge werden ermittelt …")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        } else if suggestedTitle != nil || suggestedCorrespondent != nil || suggestedDocumentType != nil || !suggestedTags.isEmpty {
            Button(action: acceptAll) {
                Label("Alle Vorschläge übernehmen", systemImage: "sparkles")
            }
            .buttonStyle(.glass)
            .help("Übernimmt die Vorschläge in leere Felder. Neue Korrespondenten werden dabei nicht angelegt.")
        }
    }

    @ViewBuilder private func suggestionChips(_ kind: MetaField) -> some View {
        switch kind {
        case .title, .created, .storagePath:
            EmptyView()
        case .correspondent:
            if let item = suggestedCorrespondent {
                SuggestionChip(text: item.name) { accept { $0.correspondentID = item.id } }
            } else if let name = newCorrespondent {
                SuggestionChip(text: String(localized: "„\(name)“ neu anlegen"), symbol: "plus") {
                    closeList()
                    let id = document.id
                    Task { await model.create(.correspondents, name: name, for: id) }
                }
                .disabled(model.isCreating)
                .help("Legt den Korrespondenten in Paperless an und trägt ihn hier ein")
            }
        case .documentType:
            if let item = suggestedDocumentType {
                SuggestionChip(text: item.name) { accept { $0.documentTypeID = item.id } }
            }
        case .tags:
            if !suggestedTags.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(suggestedTags) { tag in
                        SuggestionChip(text: tag.name) { accept { $0.tagIDs.insert(tag.id) } }
                    }
                }
            }
        }
    }

    private func accept(_ update: (inout ScanDocument) -> Void) {
        closeList()
        model.change { $0.edit(document.id, update) }
    }

    private func acceptAll() {
        let title = suggestedTitle, correspondent = suggestedCorrespondent
        let type = suggestedDocumentType, tags = suggestedTags.map(\.id)
        accept {
            if let title { $0.title = title }
            if let correspondent { $0.correspondentID = correspondent.id }
            if let type { $0.documentTypeID = type.id }
            $0.tagIDs.formUnion(tags)
        }
    }

    @ViewBuilder private var selectedTagChips: some View {
        let selected = model.lookups.tags.filter { current.tagIDs.contains($0.id) }
        if !selected.isEmpty {
            FlowLayout(spacing: 5) {
                ForEach(selected) { tag in
                    HStack(spacing: 4) {
                        Text(tag.name)
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.8))
                    }
                    .font(.body.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor))
                    .contentShape(Capsule())
                    .onTapGesture { setTag(tag.id, on: false) }
                    .help("Tag entfernen")
                }
            }
        }
    }

    private var current: ScanDocument { model.batch.document(document.id) ?? document }

    private var activeField: MetaField? {
        guard let focus, focus.document == document.id else { return nil }
        return focus.field
    }

    private func target(_ kind: MetaField) -> FocusTarget {
        FocusTarget(document: document.id, field: kind)
    }

    private func items(_ kind: MetaField) -> [NamedItem] {
        switch kind {
        case .title, .created: return []
        case .correspondent: return model.lookups.correspondents
        case .documentType: return model.lookups.documentTypes
        case .storagePath: return model.lookups.storagePaths
        case .tags: return model.lookups.tags
        }
    }

    private func selectedIDs(_ kind: MetaField) -> Set<Int> {
        switch kind {
        case .title, .created: return []
        case .correspondent: return current.correspondentID.map { [$0] } ?? []
        case .documentType: return current.documentTypeID.map { [$0] } ?? []
        case .storagePath: return current.storagePathID.map { [$0] } ?? []
        case .tags: return current.tagIDs
        }
    }

    private func selectedNames(_ kind: MetaField) -> [String] {
        let ids = selectedIDs(kind)
        return items(kind).filter { ids.contains($0.id) }.map(\.name)
    }

    /// Ohne eigene Eingabe zeigt ein Einzelfeld den gewählten Namen. Das
    /// Tag-Feld ist nur Suchfeld, die gewählten Tags stehen darüber.
    private func displayText(_ kind: MetaField) -> String {
        if activeField == kind, let query { return query }
        if kind == .created { return DocumentDate.display(current.created) ?? "" }
        if kind == .tags { return "" }
        return selectedNames(kind).joined(separator: ", ")
    }

    private func matches(_ kind: MetaField) -> [NamedItem] {
        LookupSearch.matches(in: items(kind), term: query ?? "", selected: selectedIDs(kind))
    }

    private func creatable(_ kind: MetaField) -> CreatableLookup? {
        switch kind {
        case .correspondent: return .correspondents
        case .documentType: return .documentTypes
        case .tags: return .tags
        case .title, .created, .storagePath: return nil
        }
    }

    /// Der getippte Name, wenn es ihn noch nicht gibt und er sich anlegen lässt.
    private func newName(_ kind: MetaField) -> String? {
        guard model.isConnected, creatable(kind) != nil, let query else { return nil }
        let name = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || items(kind).named(name) != nil ? nil : name
    }

    /// Nur auf ausdrücklichen Wunsch (Enter oder Klick auf die Zeile), nie beim
    /// bloßen Verlassen des Feldes: Sonst landeten Tippfehler in Paperless.
    private func create(_ name: String, in kind: MetaField) {
        guard let lookup = creatable(kind) else { return }
        let id = document.id
        Task { await model.create(lookup, name: name, for: id) }
        closeList()
        focus = target(kind)
    }

    private func hint(_ kind: MetaField) -> String {
        if newName(kind) != nil, highlight == matches(kind).count {
            return String(localized: "↩ anlegen und übernehmen · ⎋ schließen")
        }
        return kind == .tags
            ? String(localized: "↑↓ wählen · ↩ an/aus · ⌫ letzten entfernen · ⎋ schließen · ⇥ weiter")
            : String(localized: "↑↓ wählen · ↩ übernehmen · Text löschen = keine Auswahl · ⎋ schließen · ⇥ weiter")
    }

    private func handle(_ command: FieldCommand, in kind: MetaField) -> Bool {
        switch command {
        case .tab, .backtab:
            commit(kind)
            moveFocus(target(kind), command == .tab)
            return true
        case .escape:
            // Offene Liste: nur schließen, Fokus bleibt im Feld.
            // Erst ein weiteres Esc verlässt das Feld (Scan-Tasten greifen wieder).
            if !kind.isPlainText && listOpen {
                closeList()
                return true
            }
            closeList()
            focus = nil
            endTextEditing()
            return true
        case .enter:
            if kind.isPlainText {
                closeList()
                focus = nil
                endTextEditing()
            } else if !listOpen {
                // Liste zu: Enter tut nichts, die Auswahl bleibt.
            } else if let name = newName(kind), highlight == matches(kind).count {
                create(name, in: kind)
            } else if kind == .tags {
                let list = matches(kind)
                if list.indices.contains(highlight) { toggleTag(list[highlight].id) }
                closeList()
            } else {
                commit(kind)
            }
            return true
        case .up, .down:
            guard !kind.isPlainText else { return false }
            if !listOpen {
                // Ohne Eingabe öffnen die Pfeiltasten die Liste zum Blättern.
                listOpen = true
                highlight = 0
                return true
            }
            let count = matches(kind).count + (newName(kind) == nil ? 0 : 1)
            guard count > 0 else { return true }
            highlight = command == .down ? min(highlight + 1, count - 1) : max(highlight - 1, 0)
            return true
        case .deleteOnEmpty:
            guard kind == .tags,
                  let last = model.lookups.tags.last(where: { current.tagIDs.contains($0.id) }) else { return false }
            setTag(last.id, on: false)
            return true
        }
    }

    /// Übernimmt den Suchbegriff: markierter Treffer wird gewählt, ein
    /// geleertes Einzelfeld hebt die Auswahl auf. Ohne Eingabe bleibt alles.
    private func commit(_ kind: MetaField) {
        guard !kind.isPlainText else { return closeList() }
        guard listOpen || query != nil else { return }
        let isEmpty = query.map { $0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
        let list = matches(kind)
        let hit = list.indices.contains(highlight) ? list[highlight] : nil
        switch kind {
        case .title, .created:
            break
        case .correspondent:
            if isEmpty { setValue(\.correspondentID, nil) } else if let hit { setValue(\.correspondentID, hit.id) }
        case .documentType:
            if isEmpty { setValue(\.documentTypeID, nil) } else if let hit { setValue(\.documentTypeID, hit.id) }
        case .storagePath:
            if isEmpty { setValue(\.storagePathID, nil) } else if let hit { setValue(\.storagePathID, hit.id) }
        case .tags:
            if !isEmpty, let hit { setTag(hit.id, on: true) }
        }
        closeList()
    }

    private func closeList() {
        query = nil
        highlight = 0
        listOpen = false
        pointerInList = false
    }

    private func choose(_ item: NamedItem, in kind: MetaField) {
        switch kind {
        case .title, .created: break
        case .correspondent: setValue(\.correspondentID, item.id)
        case .documentType: setValue(\.documentTypeID, item.id)
        case .storagePath: setValue(\.storagePathID, item.id)
        case .tags: toggleTag(item.id)
        }
        closeList()
        // Nach dem Klick in die Liste weiter im Feld bleiben, damit Tab funktioniert.
        focus = target(kind)
    }

    private func endEditing(_ kind: MetaField) {
        // Beim Wechsel per Tab ist der Fokus schon weiter; nur bei Klick
        // ins Leere den getippten Begriff übernehmen und Fokus freigeben.
        guard activeField == kind else { return }
        // Klick in die Trefferliste: Die Auswahl übernimmt choose(), Fokus bleibt.
        if pointerInList { return }
        commit(kind)
        focus = nil
    }

    private func setValue(_ path: WritableKeyPath<ScanDocument, Int?>, _ value: Int?) {
        model.change { batch in batch.edit(document.id) { $0[keyPath: path] = value } }
    }

    private func toggleTag(_ id: Int) {
        setTag(id, on: !current.tagIDs.contains(id))
    }

    private func setTag(_ id: Int, on: Bool) {
        model.change { batch in
            batch.edit(document.id) { doc in
                if on { doc.tagIDs.insert(id) } else { doc.tagIDs.remove(id) }
            }
        }
    }

    private func field<Value>(_ path: WritableKeyPath<ScanDocument, Value>) -> Binding<Value> {
        Binding(get: { current[keyPath: path] }, set: { value in
            model.change { batch in batch.edit(document.id) { $0[keyPath: path] = value } }
        })
    }
}

/// Vorschlag unter einem leeren Feld; ein Klick übernimmt ihn.
private struct SuggestionChip: View {
    let text: String
    var symbol = "sparkles"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(text).lineLimit(2).multilineTextAlignment(.leading)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.accentColor.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.accentColor.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Vorschlag: \(text)")
    }
}

// MARK: - Hilfsansichten

extension View {
    /// Helle, deutlich abgesetzte Fläche für Inhalte im Inspektor.
    func inspectorCard() -> some View {
        background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
    }
}

/// Bricht Elemente in mehrere Zeilen um, z. B. die gewählten Tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

struct PageImage: View {
    let url: URL?
    let rotation: Int
    let maxPixels: Int
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geometry in
            // Quadratischer Rahmen, damit das Bild auch gedreht hineinpasst.
            let side = min(geometry.size.width, geometry.size.height)
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFit()
                        .shadow(radius: 1.5)
                        .rotationEffect(.degrees(Double(rotation)))
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .task(id: url) {
            if let url { image = await Thumbnails.image(for: url, maxPixels: maxPixels) }
        }
    }
}

/// Übersicht aller Tastenkürzel und Abläufe, erreichbar über das „?“ in der Symbolleiste.
struct HelpView: View {
    private let sections: [(String, [(String, String)])] = [
        (String(localized: "Scannen"), [
            (String(localized: "Leertaste"), String(localized: "Seite scannen – ins aktuelle Dokument")),
            ("N", String(localized: "Neues Dokument beginnen und gleich scannen")),
            (String(localized: "Blatt einlegen"), String(localized: "Scannt automatisch ins aktuelle Dokument (abschaltbar in den Einstellungen)")),
            (String(localized: "Vom iPhone"), String(localized: "Mit iPhone oder iPad fotografieren oder scannen – ins aktuelle Dokument")),
        ]),
        (String(localized: "Navigieren"), [
            ("↑ ↓", String(localized: "Vorheriges / nächstes Dokument")),
            ("← →", String(localized: "Vorherige / nächste Seite")),
            ("⇥", String(localized: "Nächstes Feld: Titel → Korrespondent → Dokumenttyp → Tags → nächstes Dokument")),
            ("⇧⇥", String(localized: "Vorheriges Feld")),
        ]),
        (String(localized: "Auswahlfelder"), [
            (String(localized: "Tippen"), String(localized: "Suchen")),
            ("↑ ↓", String(localized: "Treffer wählen")),
            ("↩", String(localized: "Übernehmen (bei Tags: an/aus)")),
            ("⌫", String(localized: "Bei leerem Feld letzten Tag entfernen")),
            ("esc", String(localized: "Suche abbrechen")),
        ]),
        (String(localized: "Dokumente"), [
            ("⌘N", String(localized: "Leeres Dokument anlegen – das nächste Blatt landet darin")),
            ("⌘O", String(localized: "PDFs oder Bilder importieren (auch per Drag & Drop)")),
            ("⌘Z", String(localized: "Widerrufen: löschen, verschieben, drehen, trennen, zusammenfügen, stempeln (⇧⌘Z wiederholt)")),
            (String(localized: "Hochladen"), String(localized: "Ein Dokument ist fertig, sobald es an Paperless gesendet wird")),
        ]),
        (String(localized: "Stempel"), [
            (String(localized: "Klick"), String(localized: "Stempel aus der Palette rechts an seine Standardposition setzen")),
            (String(localized: "Ziehen"), String(localized: "Stempel auf die Seite ziehen oder dort verschieben")),
            (String(localized: "Rechtsklick"), String(localized: "Stempel entfernen")),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bedienung").font(.title2.bold())
            ForEach(sections, id: \.0) { section in
                VStack(alignment: .leading, spacing: 6) {
                    Text(section.0).font(.headline)
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 6) {
                        ForEach(section.1, id: \.1) { row in
                            GridRow {
                                Text(row.0)
                                    .font(.callout.weight(.semibold))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: .rect(cornerRadius: 6))
                                Text(row.1)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
