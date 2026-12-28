import AppKit
import Combine
import ScanCore

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var batch = Batch()
    @Published private var history = BatchHistory()
    /// Was zuletzt durch Widerrufen zurückkam; die Oberfläche springt dorthin.
    @Published private(set) var restored: Restored?

    struct Restored: Equatable {
        let id = UUID()
        let focus: BatchFocus
    }

    @Published private(set) var lookups = Lookups()
    @Published private(set) var isUploading = false
    /// Laufende Neuanlagen in Paperless; solange wird nicht gesendet.
    @Published private var creations = 0
    var isCreating: Bool { creations > 0 }
    @Published private(set) var connectionMessage: String?
    @Published private(set) var isConnected = false
    @Published private(set) var isConnecting = false
    /// Für den Hinweis im Hauptfenster; nil = alles gut oder der erste Versuch läuft noch.
    @Published private(set) var connectionProblem: ConnectionProblem?

    enum ConnectionProblem: Equatable {
        /// Noch kein Token eingetragen.
        case setup
        /// `retrying`: Scanless versucht es von selbst weiter.
        case failed(String, retrying: Bool)
    }
    @Published var errorMessage: String?
    /// Archivnummern, die Paperless schon kennt. Solange gesetzt, wird nicht
    /// gesendet und das Fenster warnt.
    @Published var asnConflicts: [ASNConflict] = []

    @Published var server: String
    @Published var token: String
    @Published var dpi: Int { didSet { storeScanSettings() } }
    @Published var color: ScanSettings.ColorMode { didSet { storeScanSettings() } }
    @Published var paper: ScanSettings.Paper { didSet { storeScanSettings() } }
    /// Blatt einlegen startet den Scan ins aktuelle Dokument.
    @Published var autoScan: Bool { didSet { storeScanSettings() } }
    /// Stempelpalette, einstellbar in den Einstellungen.
    @Published var stampTemplates: [StampTemplate] { didSet { storeStampTemplates() } }
    /// Nächste Archivnummer für ein ASN-Etikett.
    @Published var nextASN: Int { didSet { UserDefaults.standard.set(nextASN, forKey: "nextASN") } }

    /// Lokale KI schlägt Titel, Korrespondent, Dokumenttyp und Tags vor.
    @Published var suggestMetadata: Bool {
        didSet {
            UserDefaults.standard.set(suggestMetadata, forKey: "suggestMetadata")
            analyzeDocuments()
        }
    }
    @Published private var analyses: [UUID: Analysis] = [:]
    /// Das Dokument, das gerade gelesen wird.
    @Published private(set) var analyzingID: UUID?
    private var analysisTask: Task<Void, Never>?
    /// Zählt hoch, wenn Paperless andere Dokumenttypen oder Tags liefert.
    private var lookupVersion = 0

    let scanner = ScannerService()
    let updater = Updater()
    private var store: PageStore?
    /// Zuletzt gescannte Seite, solange ihre Scan-Animation noch aussteht.
    private var pageToReveal: UUID?
    private var started = false
    private let transport: HTTPTransport
    /// Pausen zwischen den Verbindungsversuchen in Sekunden; die letzte gilt weiter.
    private let retryDelays: [Double]
    private var retries: Task<Void, Never>?
    /// Zählt Verbindungsversuche; Antworten auf überholte Versuche zählen nicht.
    private var attempt = 0
    /// Womit zuletzt verbunden wurde. In den Einstellungen kann gerade etwas anderes halb getippt stehen.
    private var tried = (server: "", token: "")

    init(store: PageStore? = nil, transport: HTTPTransport = URLSessionTransport(),
         retryDelays: [Double] = [3, 5, 10, 20, 40, 60]) {
        self.store = store
        self.transport = transport
        self.retryDelays = retryDelays
        let defaults = UserDefaults.standard
        server = defaults.string(forKey: "server") ?? "http://localhost:8000"
        token = TokenStore.read()
        dpi = defaults.object(forKey: "dpi") as? Int ?? 300
        color = ScanSettings.ColorMode(rawValue: defaults.string(forKey: "color") ?? "") ?? .color
        // Einmalig auf automatische Erkennung umstellen: Bisher wurde A4 ohne
        // eigene Wahl gespeichert.
        if !defaults.bool(forKey: "paperAutoMigrated") {
            defaults.set(ScanSettings.Paper.auto.rawValue, forKey: "paper")
            defaults.set(true, forKey: "paperAutoMigrated")
        }
        paper = ScanSettings.Paper(rawValue: defaults.string(forKey: "paper") ?? "") ?? .auto
        autoScan = defaults.object(forKey: "autoScan") as? Bool ?? true
        suggestMetadata = defaults.object(forKey: "suggestMetadata") as? Bool ?? true
        var templates = defaults.data(forKey: "stampTemplates")
            .flatMap { try? JSONDecoder().decode([StampTemplate].self, from: $0) } ?? StampTemplate.defaults
        // Einmalig: Das ASN-Etikett zeigt jetzt den Dokumenttyp statt „Posteingang“.
        if !defaults.bool(forKey: "asnDocumentTypeMigrated") {
            for i in templates.indices where templates[i].style.kind == .asn && templates[i].text == "Posteingang" {
                templates[i].text = "{dokumenttyp}"
            }
            defaults.set(true, forKey: "asnDocumentTypeMigrated")
        }
        stampTemplates = templates
        nextASN = max(defaults.object(forKey: "nextASN") as? Int ?? 1, 1)
    }

    private func storeStampTemplates() {
        if let data = try? JSONEncoder().encode(stampTemplates) {
            UserDefaults.standard.set(data, forKey: "stampTemplates")
        }
    }

    func start() {
        guard !started else { return }
        started = true
        do {
            let store = try PageStore()
            self.store = store
            batch = try store.load()
            store.emptyTrash(keeping: batch.allFileNames)
        } catch {
            errorMessage = String(localized: "Der gespeicherte Stapel lässt sich nicht laden: \(error.localizedDescription)")
        }
        storeScanSettings()
        scanner.onPages = { [weak self] result in self?.receive(result) }
        scanner.onPaperInserted = { [weak self] in self?.scanNextPage() }
        scanner.start()
        updater.busyReason = { [weak self] in
            guard let self else { return nil }
            if scanner.isBusy { return String(localized: "Es wird gerade gescannt. Bitte danach noch einmal versuchen.") }
            if isUploading || isCreating { return String(localized: "Es wird gerade an Paperless gesendet. Bitte danach noch einmal versuchen.") }
            return nil
        }
        Task { await updater.checkAtLaunch() }
        Task {
            await connect()
            resumeProcessing()
            analyzeDocuments()
        }
    }

    private func storeScanSettings() {
        let defaults = UserDefaults.standard
        defaults.set(dpi, forKey: "dpi")
        defaults.set(color.rawValue, forKey: "color")
        defaults.set(paper.rawValue, forKey: "paper")
        defaults.set(autoScan, forKey: "autoScan")
        scanner.settings = ScanSettings(dpi: dpi, color: color, paper: paper)
        scanner.autoScan = autoScan
    }

    // MARK: Scannen

    /// Leertaste: nächste Seite ins offene Dokument.
    func scanNextPage() { scanner.scan() }

    /// Enter: Dokument fertig, das nächste Blatt beginnt ein neues.
    func finishDocument() {
        guard !scanner.isBusy else { return }
        change { $0.finishOpenDocument() }
    }

    /// N: beides in einem Schritt.
    func scanNewDocument() {
        guard !scanner.isBusy else { return }
        change { $0.finishOpenDocument() }
        scanner.scan()
    }

    private func receive(_ result: ScannerService.Result) {
        guard let store else { return }
        var pages: [ScanPage] = []
        for file in result.files {
            do {
                pages.append(try store.importScan(file, dpi: result.dpi))
            } catch {
                errorMessage = String(localized: "Eine Seite konnte nicht übernommen werden: \(error.localizedDescription)")
            }
        }
        pageToReveal = pages.last?.id
        change { $0.append(pages) }
    }

    /// true genau einmal, wenn die Seite gerade frisch vom Scanner kommt.
    func claimReveal(of pageID: UUID) -> Bool {
        guard pageToReveal == pageID else { return false }
        pageToReveal = nil
        return true
    }

    // MARK: Ohne Scannen einfügen

    /// Leeres Dokument; es ist gleich offen, das nächste Blatt landet darin.
    @discardableResult
    func addEmptyDocument() -> UUID {
        var id = UUID()
        change { id = $0.addDocument(open: true) }
        return id
    }

    /// Jede Datei (PDF oder Bild) wird ein eigenes Dokument, Titel = Dateiname.
    /// Gibt die neuen Dokumente zurück, damit die Oberfläche sie auswählen kann.
    func importFiles(_ urls: [URL]) async -> [UUID] {
        guard let store else { return [] }
        var added: [UUID] = []
        var problems: [String] = []
        for url in urls {
            do {
                let pages = try await Task.detached(priority: .userInitiated) { try store.importFile(url) }.value
                let title = url.deletingPathExtension().lastPathComponent
                var id = UUID()
                change { id = $0.addDocument(pages: pages, title: title) }
                added.append(id)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty {
            errorMessage = String(localized: "Nicht alles ließ sich importieren:") + "\n" + problems.joined(separator: "\n")
        }
        return added
    }

    /// Fotos oder Dokumentscans vom iPhone: Sie landen wie ein gescanntes Blatt
    /// im offenen Dokument; ist keins offen, beginnt ein neues.
    func addCaptures(_ captures: [Data]) async {
        guard let store else { return }
        for data in captures {
            do {
                let pages = try await Task.detached(priority: .userInitiated) { try store.importCapture(data) }.value
                change { $0.append(pages) }
            } catch {
                errorMessage = String(localized: "Die Aufnahme vom iPhone konnte nicht übernommen werden: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Aus Paperless bearbeiten

    func paperless() throws -> PaperlessClient {
        try PaperlessClient(server: server, token: token, transport: transport)
    }

    /// Holt die neueste Version eines Dokuments als Arbeitskopie in den Stapel.
    /// In Paperless ändert sich dadurch nichts.
    func openForEditing(_ id: Int) async throws {
        guard let store else { return }
        guard !scanner.isBusy else { throw UserError(String(localized: "Es wird gerade gescannt. Bitte danach noch einmal versuchen.")) }
        // Schon in Arbeit: die vorhandene Kopie zeigen, statt eine zweite anzulegen.
        if let copy = batch.documents.first(where: { $0.origin?.documentID == id && $0.state.isEditable }) {
            change { $0.reopen(copy.id) }
            return
        }
        let client = try paperless()
        let document = try await client.document(id)
        if let obstacle = document.editObstacle { throw UserError(obstacle) }
        var data = try await client.download(id, original: true)
        if !PageStore.canImport(data) { data = try await client.download(id) } // z. B. Word: das PDF von Paperless
        let file = data
        let pages = try await Task.detached(priority: .userInitiated) {
            try store.importOriginal(file, name: document.title)
        }.value
        change {
            $0.add(ScanDocument(pages: pages, title: document.title,
                                created: document.created.map { String($0.prefix(10)) },
                                correspondentID: document.correspondentID,
                                documentTypeID: document.documentTypeID, storagePathID: document.storagePathID,
                                tagIDs: Set(document.tagIDs),
                                origin: PaperlessOrigin(documentID: document.id, pageIDs: pages.map(\.id),
                                                        archiveSerialNumber: document.archiveSerialNumber)))
        }
    }

    // MARK: Stapel

    /// Jede Änderung läuft hier durch: speichern und verwaiste Bilder löschen.
    /// Mit `undo` lässt sie sich unter diesem Namen widerrufen.
    func change(undo name: String? = nil, _ update: (inout Batch) -> Void) {
        // Eine offene Texteingabe erst abschließen, damit ⌘Z danach diesen Schritt meint.
        if name != nil, NSApplication.shared.keyWindow?.firstResponder is NSText { endTextEditing() }
        var next = batch
        update(&next)
        // Stempel mit {dokumenttyp} folgen einem geänderten Dokumenttyp.
        for document in next.documents
        where batch.document(document.id).map({ $0.documentTypeID != document.documentTypeID }) == true {
            next.refreshStamps(in: document.id, documentType: documentTypeName(document.documentTypeID))
        }
        guard next != batch else { return }
        var history = history
        if let name { history.record(name, before: batch, after: next) }
        // Was bei Paperless angekommen ist, lässt sich hier nicht mehr umbauen.
        for document in next.documents where batch.document(document.id)?.state != document.state {
            switch document.state {
            case .processing, .done: history.forget(document.id)
            case .draft, .uploading, .failed: break
            }
        }
        if next.documents != batch.documents { restored = nil }
        apply(next, history)
    }

    private func apply(_ next: Batch, _ nextHistory: BatchHistory) {
        let before = batch.allFileNames.union(history.fileNames)
        batch = next
        history = nextHistory
        defer { analyzeDocuments() }
        guard let store else { return }
        do {
            try store.save(next)
            // Gelöschte Seiten bleiben auf der Platte, solange sie sich zurückholen lassen.
            let kept = history.fileNames
            store.saveTrash(kept.subtracting(next.allFileNames))
            store.delete(before.subtracting(next.allFileNames).subtracting(kept))
        } catch {
            errorMessage = String(localized: "Der Stapel konnte nicht gespeichert werden: \(error.localizedDescription)")
        }
    }

    // MARK: Widerrufen

    var undoName: String? { history.undoName(in: batch) }
    var redoName: String? { history.redoName(in: batch) }

    func undo() { step { $0.undo($1) } }
    func redo() { step { $0.redo($1) } }

    private func step(_ move: (inout BatchHistory, Batch) -> Batch?) {
        var history = history
        guard var next = move(&history, batch) else { return }
        for id in batch.changedDocuments(to: next) {
            // Der Dokumenttyp kann sich geändert haben, während die Seite weg war.
            guard let document = next.document(id) else { continue }
            let type = documentTypeName(document.documentTypeID)
            if type != nil || document.documentTypeID == nil { next.refreshStamps(in: id, documentType: type) }
        }
        let released = batch.usedASNs.subtracting(next.usedASNs)
        let focus = next.focus(comparedTo: batch)
        apply(next, history)
        restored = focus.map { Restored(focus: $0) }
        // Archivnummern: Die zuletzt vergebene wird wieder frei, eine zurückgeholte nicht noch einmal vergeben.
        if released.contains(nextASN - 1) { nextASN -= 1 }
        if let highest = next.usedASNs.max(), highest >= nextASN { nextASN = highest + 1 }
    }

    /// Beim Beenden: Gelöschte Seiten endgültig entfernen.
    func discardHistory() { apply(batch, BatchHistory()) }

    func imageURL(_ page: ScanPage) -> URL? { store?.url(page) }

    /// Größe der sichtbaren Seite in Punkt.
    func pageSize(_ page: ScanPage) -> CGSize? {
        imageURL(page).flatMap { PDFBuilder.pageSize(url: $0, page: page) }
    }

    // MARK: Stempel

    /// Setzt einen Stempel auf eine Seite: an die übergebene Stelle (relativ,
    /// 0…1) oder an die Standardposition der Vorlage. Ein ASN-Etikett bekommt
    /// die nächste freie Nummer; hat das Dokument schon eine, gilt dieselbe.
    func placeStamp(_ template: StampTemplate, on pageID: UUID, at point: CGPoint? = nil) {
        guard let page = batch.page(pageID),
              let document = batch.documents.first(where: { $0.pages.contains { $0.id == pageID } }),
              document.state.isEditable else { return }
        var asn: Int?
        if template.style.kind == .asn {
            if let origin = document.origin {
                guard let number = origin.archiveSerialNumber else {
                    errorMessage = String(localized: "Dieses Dokument hat in Paperless keine Archivnummer. Sie lässt sich nur dort vergeben.")
                    return
                }
                asn = number
            } else if let existing = document.archiveSerialNumber {
                asn = existing
            } else {
                let used = batch.usedASNs
                var number = nextASN
                while used.contains(number) { number += 1 }
                asn = number
                nextASN = number + 1
            }
        }
        let typeName = documentTypeName(document.documentTypeID)
        let face = template.face(asn: asn, documentType: typeName)
        let center: (x: Double, y: Double)
        if let point {
            center = (point.x, point.y)
        } else {
            let stamp = StampRenderer.boundingSize(face)
            let size = pageSize(page) ?? CGSize(width: 595, height: 842)
            center = StampPlacement.center(for: template.position, margin: template.margin,
                                           stampWidth: stamp.width, stampHeight: stamp.height,
                                           pageWidth: size.width, pageHeight: size.height)
        }
        let placed = template.place(x: center.x, y: center.y, asn: asn, documentType: typeName)
        change(undo: String(localized: "Stempel setzen")) { $0.editPage(pageID) { $0.stamps.append(placed) } }
    }

    /// Entfernt einen Stempel. War es die zuletzt vergebene Archivnummer, wird sie wieder frei.
    private func documentTypeName(_ id: Int?) -> String? {
        id.flatMap { id in lookups.documentTypes.first { $0.id == id }?.name }
    }

    func removeStamp(_ stampID: UUID, from pageID: UUID) {
        // Die Nummer eines vorhandenen Dokuments wird nie wieder frei.
        let isCopy = batch.documents.first { $0.pages.contains { $0.id == pageID } }?.origin != nil
        let asn = isCopy ? nil : batch.page(pageID)?.stamps.first { $0.id == stampID }?.asn
        change(undo: String(localized: "Stempel entfernen")) { $0.editPage(pageID) { $0.stamps.removeAll { $0.id == stampID } } }
        if let asn, asn == nextASN - 1, !batch.usedASNs.contains(asn) { nextASN = asn }
    }

    func editStamp(_ stampID: UUID, on pageID: UUID, undo name: String? = nil, _ update: (inout PlacedStamp) -> Void) {
        change(undo: name) { batch in
            batch.editPage(pageID) { page in
                if let i = page.stamps.firstIndex(where: { $0.id == stampID }) { update(&page.stamps[i]) }
            }
        }
    }

    /// Übernimmt die nächste freie Nummer aus Paperless, ohne hinter bereits
    /// vergebene Nummern im Stapel zurückzufallen.
    func syncNextASN(force: Bool = false) async -> String? {
        do {
            let client = try paperless()
            let remote = try await client.nextASN()
            let local = (batch.usedASNs.max() ?? 0) + 1
            let suggestion = max(remote, local)
            if force || suggestion > nextASN { nextASN = suggestion }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Vorschläge

    /// Wovon ein Ergebnis abhängt. Ändert sich das, wird neu gelesen.
    private struct AnalysisKey: Equatable {
        let pages: [UUID]
        let rotations: [Int]
        let lookupVersion: Int
    }

    private struct Analysis {
        let key: AnalysisKey
        let suggestion: MetadataSuggestion
    }

    private func analysisKey(_ document: ScanDocument) -> AnalysisKey {
        let pages = document.pages.prefix(MetadataAnalyzer.pageLimit)
        return AnalysisKey(pages: pages.map(\.id), rotations: pages.map(\.rotation), lookupVersion: lookupVersion)
    }

    /// Arbeitskopien bleiben außen vor: Ihre Angaben gehören dem Original.
    private func wantsSuggestions(_ document: ScanDocument) -> Bool {
        document.origin == nil && document.state.isEditable && !document.pages.isEmpty
            && (document.title.isEmpty || document.correspondentID == nil || document.documentTypeID == nil || document.tagIDs.isEmpty)
    }

    /// Vorschläge werden nur angezeigt. In den Stapel kommen sie erst, wenn
    /// jemand sie anklickt.
    func suggestion(for document: ScanDocument) -> MetadataSuggestion? {
        guard suggestMetadata, document.origin == nil, document.state.isEditable,
              let analysis = analyses[document.id], analysis.key == analysisKey(document) else { return nil }
        return analysis.suggestion
    }

    /// Liest im Hintergrund alle Dokumente, zu denen noch Vorschläge fehlen, eins nach dem anderen.
    private func analyzeDocuments() {
        guard started, suggestMetadata, analysisTask == nil, let store,
              batch.documents.contains(where: needsAnalysis), MetadataAnalyzer.obstacle == nil else { return }
        analysisTask = Task {
            while suggestMetadata, let document = batch.documents.first(where: needsAnalysis) {
                let key = analysisKey(document)
                let pages = document.pages.prefix(MetadataAnalyzer.pageLimit)
                    .map { MetadataAnalyzer.Page(url: store.url($0), rotation: $0.rotation) }
                let types = lookups.documentTypes.map(\.name), tags = lookups.tags.map(\.name)
                analyzingID = document.id
                // Ein Fehler heißt nur: keine Vorschläge. Das Dokument lässt sich ganz normal ausfüllen.
                let result = try? await Task.detached(priority: .utility) {
                    try await MetadataAnalyzer.analyze(pages, documentTypes: types, tags: tags)
                }.value
                let existing = Set(batch.documents.map(\.id))
                analyses = analyses.filter { existing.contains($0.key) }
                if existing.contains(document.id) {
                    analyses[document.id] = Analysis(key: key, suggestion: result ?? MetadataSuggestion())
                }
            }
            analyzingID = nil
            analysisTask = nil
        }
    }

    private func needsAnalysis(_ document: ScanDocument) -> Bool {
        wantsSuggestions(document) && analyses[document.id]?.key != analysisKey(document)
    }

    // MARK: Paperless

    func saveConnection() async {
        token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(server, forKey: "server")
        guard TokenStore.save(token) else {
            isConnected = false
            connectionMessage = String(localized: "Der Token konnte nicht gespeichert werden.")
            return
        }
        await connect()
    }

    /// Verbindet und versucht es bei vorübergehenden Fehlern im Hintergrund weiter,
    /// etwa wenn der Server später startet oder das WLAN noch fehlt.
    func connect() async {
        retries?.cancel()
        retries = nil
        isConnected = false
        guard !token.isEmpty else {
            attempt += 1
            isConnecting = false
            connectionMessage = String(localized: "Bitte Server und API-Token eintragen.")
            connectionProblem = .setup
            return
        }
        tried = (server, token)
        connectionMessage = String(localized: "Verbinde …")
        guard await tryToConnect() else { return }
        retries = Task { [weak self, retryDelays] in
            var round = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(retryDelays[min(round, retryDelays.count - 1)]))
                round += 1
                guard !Task.isCancelled, let self else { return }
                guard tried == (server, token) else { continue }
                guard await tryToConnect() else { return }
            }
        }
    }

    /// Nicht erst die nächste Pause abwarten, wenn jemand zur App zurückkehrt.
    func reconnectIfNeeded() {
        guard retries != nil, !isConnected, !isConnecting, tried == (server, token) else { return }
        Task { await connect() }
    }

    /// Ein Versuch. true = gescheitert, ein weiterer kann helfen.
    private func tryToConnect() async -> Bool {
        attempt += 1
        let mine = attempt
        isConnecting = true
        do {
            let loaded = try await paperless().loadLookups()
            guard mine == attempt else { return false }
            if loaded.documentTypes != lookups.documentTypes || loaded.tags != lookups.tags { lookupVersion += 1 }
            lookups = loaded
            analyzeDocuments()
            isConnecting = false
            isConnected = true
            connectionProblem = nil
            connectionMessage = String(localized: "Verbunden: \(lookups.correspondents.count) Korrespondenten, \(lookups.documentTypes.count) Dokumenttypen, \(lookups.storagePaths.count) Speicherpfade, \(lookups.tags.count) Tags")
            // Archivnummern nicht doppelt vergeben; ältere Server kennen den Aufruf nicht.
            _ = await syncNextASN()
            return false
        } catch {
            guard mine == attempt else { return false }
            let mayPass = (error as? PaperlessError)?.mayPass ?? true
            isConnecting = false
            connectionMessage = error.localizedDescription
            connectionProblem = .failed(error.localizedDescription, retrying: mayPass)
            return mayPass
        }
    }

    /// Legt einen Korrespondenten, Dokumenttyp oder Tag in Paperless an und
    /// trägt ihn beim Dokument ein.
    func create(_ kind: CreatableLookup, name: String, for documentID: UUID) async {
        creations += 1
        defer { creations -= 1 }
        do {
            let item = try await paperless().create(kind, name: name)
            if !lookups[kind].contains(where: { $0.id == item.id }) { lookups[kind].append(item) }
            change { batch in
                batch.edit(documentID) { document in
                    switch kind {
                    case .correspondents: document.correspondentID = item.id
                    case .documentTypes: document.documentTypeID = item.id
                    case .tags: document.tagIDs.insert(item.id)
                    }
                }
            }
        } catch {
            errorMessage = String(localized: "„\(name)“ konnte nicht angelegt werden: \(error.localizedDescription)")
        }
    }

    /// Leere Dokumente bleiben zurück; ein PDF ohne Seiten ergibt keinen Sinn.
    /// Ebenso Arbeitskopien, an denen nichts geändert wurde.
    var uploadable: [ScanDocument] {
        batch.documents.filter { $0.state.isEditable && !$0.pages.isEmpty && $0.hasChanges }
    }

    /// Sendet alle offenen Dokumente. Vorher wird geprüft, ob ihre Archivnummern
    /// in Paperless schon vergeben sind; dann wird gewarnt statt gesendet.
    /// Mit `renumberConflicts` bekommen diese Dokumente vorher neue Nummern.
    func uploadAll(renumberConflicts: Bool = false) async {
        guard !isUploading, !isCreating, let store else { return }
        guard !token.isEmpty else {
            errorMessage = String(localized: "Bitte zuerst in den Einstellungen (⌘,) den Paperless-Token eintragen.")
            return
        }
        let client: PaperlessClient
        do {
            client = try paperless()
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        isUploading = true
        defer { isUploading = false }

        let conflicts = await findASNConflicts(client: client)
        if !conflicts.isEmpty {
            guard renumberConflicts else {
                asnConflicts = conflicts
                return
            }
            for conflict in conflicts { await assignFreeASN(to: conflict.documentID, client: client) }
        }
        asnConflicts = []

        // Was ab jetzt gescannt wird, gehört nicht mehr zu diesem Versand.
        change { $0.finishOpenDocument() }

        for id in uploadable.map(\.id) {
            // Frisch lesen: Während des vorigen Uploads kann sich etwas geändert haben.
            guard let document = batch.document(id), document.state.isEditable else { continue }
            change { $0.setState(.uploading, for: id) }
            do {
                let pdf = try await Task.detached { try PDFBuilder.build(pages: document.pages, in: store) }.value
                let title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let taskID: String
                if let origin = document.origin {
                    taskID = try await client.uploadVersion(of: origin.documentID, pdf: pdf,
                                                            fileName: FileNaming.pdfName(title: title),
                                                            label: String(localized: "Bearbeitet mit Scanless"))
                } else {
                    taskID = try await client.upload(UploadRequest(
                        pdf: pdf, fileName: FileNaming.pdfName(title: title), title: title, created: document.created,
                        correspondentID: document.correspondentID, documentTypeID: document.documentTypeID,
                        storagePathID: document.storagePathID, tagIDs: document.tagIDs.sorted(),
                        archiveSerialNumber: document.archiveSerialNumber))
                }
                change { $0.setState(.processing(taskID: taskID), for: id) }
                watch(id, taskID: taskID, client: client)
            } catch {
                change { $0.setState(.failed(message: error.localizedDescription), for: id) }
            }
        }
    }

    /// Dokumente, deren Archivnummer Paperless schon kennt (auch im Papierkorb).
    /// Ist der Server nicht erreichbar, scheitert später der Upload mit Meldung.
    private func findASNConflicts(client: PaperlessClient) async -> [ASNConflict] {
        var conflicts: [ASNConflict] = []
        for document in uploadable {
            // Das Etikett einer Arbeitskopie trägt die Nummer ihres Originals.
            guard document.origin == nil, let asn = document.archiveSerialNumber,
                  (try? await client.isASNTaken(asn)) == true else { continue }
            let number = (batch.documents.firstIndex { $0.id == document.id } ?? 0) + 1
            let title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
            conflicts.append(ASNConflict(documentID: document.id, asn: asn,
                                         name: title.isEmpty ? String(localized: "Dokument \(number)") : title))
        }
        return conflicts
    }

    /// Gibt dem Dokument die nächste freie Archivnummer. Die Etiketten werden
    /// digital aufgesetzt, also passt sich das Etikett im PDF mit an.
    private func assignFreeASN(to id: UUID, client: PaperlessClient) async {
        guard let asn = batch.document(id)?.archiveSerialNumber else { return }
        let remote = (try? await client.nextASN()) ?? 0
        var used = batch.usedASNs
        used.remove(asn)
        var number = max(asn + 1, remote, nextASN)
        // Höchstens 50 Nachfragen beim Server, dann die Nummer nehmen.
        for _ in 0..<50 {
            while used.contains(number) { number += 1 }
            guard (try? await client.isASNTaken(number)) == true else { break }
            number += 1
        }
        change { $0.renumberASN(in: id, to: number) }
        nextASN = max(nextASN, number + 1)
    }

    func cancelASNWarning() { asnConflicts = [] }

    private func resumeProcessing() {
        guard !token.isEmpty, let client = try? paperless() else { return }
        for document in batch.documents {
            if case .processing(let taskID) = document.state { watch(document.id, taskID: taskID, client: client) }
        }
    }

    /// Fragt nach, bis Paperless fertig ist. Verbindungsfehler sind hier nicht
    /// schlimm, das Dokument ist ja schon übertragen.
    private func watch(_ id: UUID, taskID: String, client: PaperlessClient) {
        Task {
            while batch.document(id)?.state == .processing(taskID: taskID) {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let status = try? await client.status(taskID: taskID) else { continue }
                switch status {
                case .running:
                    continue
                case .success(let note):
                    change { $0.setState(.done(note: note), for: id) }
                case .notVisible:
                    change { $0.setState(.done(note: String(localized: "Hochgeladen. Der Token darf den Verarbeitungsstatus nicht lesen.")), for: id) }
                case .failure(let message):
                    change { $0.setState(.failed(message: message), for: id) }
                }
            }
        }
    }
}

/// Ein Dokument, dessen Archivnummer in Paperless schon vergeben ist.
struct ASNConflict: Identifiable, Equatable {
    let documentID: UUID
    let asn: Int
    let name: String
    var id: UUID { documentID }
}
