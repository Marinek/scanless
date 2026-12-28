import Foundation

/// Seite in einer PDF-Datei aus Paperless.
public struct PDFSource: Codable, Equatable, Sendable {
    public var fileName: String
    /// Ab 0 gezählt.
    public var index: Int
    public init(fileName: String, index: Int) { self.fileName = fileName; self.index = index }
}

/// Das Paperless-Dokument, von dem ein Eintrag im Stapel eine Arbeitskopie ist.
/// Gesendet wird sie als neue Version; das Original bleibt unangetastet.
public struct PaperlessOrigin: Codable, Equatable, Sendable {
    public let documentID: Int
    /// Die Seiten beim Öffnen, um Änderungen zu erkennen.
    public let pageIDs: [UUID]
    public let archiveSerialNumber: Int?
    public init(documentID: Int, pageIDs: [UUID], archiveSerialNumber: Int? = nil) {
        self.documentID = documentID
        self.pageIDs = pageIDs
        self.archiveSerialNumber = archiveSerialNumber
    }
}

public struct ScanPage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var fileName: String
    /// Drehung im Uhrzeigersinn: 0, 90, 180 oder 270.
    public var rotation: Int
    /// Auflösung, mit der gescannt wurde. Bestimmt die Papiergröße im PDF.
    public var dpi: Double
    /// Virtuelle Stempel; sie landen beim Senden im PDF, das Bild bleibt unverändert.
    public var stamps: [PlacedStamp]
    /// Kommt die Seite aus einem PDF, ist `fileName` nur die Vorschau. Ins neue
    /// PDF wandert die ursprüngliche Seite, mit Text und voller Qualität.
    public var source: PDFSource?

    public init(id: UUID = UUID(), fileName: String, rotation: Int = 0, dpi: Double, stamps: [PlacedStamp] = [],
                source: PDFSource? = nil) {
        self.id = id
        self.fileName = fileName
        self.rotation = rotation
        self.dpi = dpi
        self.stamps = stamps
        self.source = source
    }

    private enum CodingKeys: String, CodingKey { case id, fileName, rotation, dpi, stamps, source }

    /// Stapel aus älteren Versionen haben noch keine Stempel.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        fileName = try c.decode(String.self, forKey: .fileName)
        rotation = try c.decode(Int.self, forKey: .rotation)
        dpi = try c.decode(Double.self, forKey: .dpi)
        stamps = try c.decodeIfPresent([PlacedStamp].self, forKey: .stamps) ?? []
        source = try c.decodeIfPresent(PDFSource.self, forKey: .source)
    }
}

public enum UploadState: Codable, Equatable, Sendable {
    case draft
    case uploading
    /// Hochgeladen, Paperless verarbeitet noch.
    case processing(taskID: String)
    case done(note: String?)
    case failed(message: String)

    /// Nur Entwürfe und fehlgeschlagene Dokumente dürfen verändert werden.
    public var isEditable: Bool {
        switch self {
        case .draft, .failed: return true
        case .uploading, .processing, .done: return false
        }
    }

    public var isDone: Bool {
        if case .done = self { return true }
        return false
    }
}

public struct ScanDocument: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var pages: [ScanPage]
    public var title: String
    /// Dokumentdatum als „2026-12-27“; nil = Paperless liest es selbst aus dem Text.
    public var created: String?
    public var correspondentID: Int?
    public var documentTypeID: Int?
    public var storagePathID: Int?
    public var tagIDs: Set<Int>
    public var state: UploadState
    /// Gesetzt bei Arbeitskopien vorhandener Paperless-Dokumente.
    public var origin: PaperlessOrigin?

    public init(id: UUID = UUID(), pages: [ScanPage] = [], title: String = "", created: String? = nil,
                correspondentID: Int? = nil, documentTypeID: Int? = nil, storagePathID: Int? = nil,
                tagIDs: Set<Int> = [], state: UploadState = .draft, origin: PaperlessOrigin? = nil) {
        self.id = id
        self.pages = pages
        self.title = title
        self.created = created
        self.correspondentID = correspondentID
        self.documentTypeID = documentTypeID
        self.storagePathID = storagePathID
        self.tagIDs = tagIDs
        self.state = state
        self.origin = origin
    }

    /// Lohnt sich das Senden? Eine unveränderte Arbeitskopie ergibt keine neue Version.
    public var hasChanges: Bool {
        guard let origin else { return true }
        return pages.map(\.id) != origin.pageIDs || pages.contains { $0.rotation != 0 || !$0.stamps.isEmpty }
    }

    /// Archivnummer aus dem ersten ASN-Etikett, wird beim Senden mitgegeben.
    public var archiveSerialNumber: Int? {
        pages.lazy.flatMap(\.stamps).compactMap(\.asn).first
    }
}

/// Der Stapel: alle Dokumente plus die Information, welches gerade "offen" ist,
/// also die nächste gescannte Seite aufnimmt. Ist keines offen, beginnt die
/// nächste Seite ein neues Dokument.
public struct Batch: Codable, Equatable, Sendable {
    public private(set) var documents: [ScanDocument]
    public private(set) var openDocumentID: UUID?

    public init(documents: [ScanDocument] = [], openDocumentID: UUID? = nil) {
        self.documents = documents
        self.openDocumentID = openDocumentID
    }

    public func document(_ id: UUID) -> ScanDocument? { documents.first { $0.id == id } }
    private func index(_ id: UUID) -> Int? { documents.firstIndex { $0.id == id } }

    private func editableIndex(_ id: UUID) -> Int? {
        guard let i = index(id), documents[i].state.isEditable else { return nil }
        return i
    }

    private func locate(page id: UUID) -> (doc: Int, page: Int)? {
        for (d, doc) in documents.enumerated() {
            if let p = doc.pages.firstIndex(where: { $0.id == id }) { return (d, p) }
        }
        return nil
    }

    // MARK: Scannen

    /// Hängt Seiten ans offene Dokument an oder beginnt ein neues.
    public mutating func append(_ pages: [ScanPage]) {
        guard !pages.isEmpty else { return }
        if let open = openDocumentID, let i = editableIndex(open) {
            documents[i].pages += pages
        } else {
            let doc = ScanDocument(pages: pages)
            documents.append(doc)
            openDocumentID = doc.id
        }
    }

    /// Legt ein Dokument ohne Scannen an: leer (zum späteren Befüllen) oder mit
    /// importierten Seiten. Mit `open` nimmt es die nächste gescannte Seite auf.
    @discardableResult
    public mutating func addDocument(pages: [ScanPage] = [], title: String = "", open: Bool = false) -> UUID {
        let doc = ScanDocument(pages: pages, title: title)
        documents.append(doc)
        if open { openDocumentID = doc.id }
        return doc.id
    }

    /// Legt eine Arbeitskopie aus Paperless in den Stapel und öffnet sie zum Weiterscannen.
    public mutating func add(_ document: ScanDocument) {
        documents.append(document)
        openDocumentID = document.id
    }

    /// "Dokument fertig": Die nächste Seite beginnt ein neues Dokument.
    public mutating func finishOpenDocument() { openDocumentID = nil }

    /// Öffnet ein früheres Dokument wieder, etwa für eine vergessene Seite.
    public mutating func reopen(_ id: UUID) {
        if editableIndex(id) != nil { openDocumentID = id }
    }

    // MARK: Trennen, Zusammenfügen, Sortieren

    /// Trennt vor der angegebenen Seite. Metadaten bleiben beim ersten Teil.
    /// Bei einer Arbeitskopie bleibt der erste Teil die neue Version; der zweite
    /// wird ein neues Dokument und übernimmt die Metadaten als Vorschlag.
    public mutating func split(before pageID: UUID) {
        guard let at = locate(page: pageID), at.page > 0, documents[at.doc].state.isEditable else { return }
        let tail = Array(documents[at.doc].pages[at.page...])
        documents[at.doc].pages.removeSubrange(at.page...)
        var new = ScanDocument(pages: tail)
        if documents[at.doc].origin != nil {
            let head = documents[at.doc]
            new.title = head.title.isEmpty ? "" : String(localized: "\(head.title) (Teil 2)")
            new.created = head.created
            new.correspondentID = head.correspondentID
            new.documentTypeID = head.documentTypeID
            new.storagePathID = head.storagePathID
            new.tagIDs = head.tagIDs
        }
        documents.insert(new, at: at.doc + 1)
        // Weitergescannt wird am Ende, also am hinteren Teil.
        if openDocumentID == documents[at.doc].id { openDocumentID = new.id }
    }

    public func canMergeWithPrevious(_ id: UUID) -> Bool {
        guard let i = editableIndex(id), i > 0 else { return false }
        // Eine Arbeitskopie verlöre dabei die Verbindung zu ihrem Original.
        return documents[i - 1].state.isEditable && documents[i].origin == nil
    }

    /// Fügt ein Dokument mit dem darüberliegenden zusammen. Leere Felder des
    /// oberen Dokuments werden aus dem unteren ergänzt.
    public mutating func mergeWithPrevious(_ id: UUID) {
        guard canMergeWithPrevious(id), let i = index(id) else { return }
        let lower = documents.remove(at: i)
        documents[i - 1].pages += lower.pages
        if openDocumentID == lower.id { openDocumentID = documents[i - 1].id }
        // Die Metadaten einer Arbeitskopie gehören dem Original in Paperless.
        guard documents[i - 1].origin == nil else { return }
        if documents[i - 1].title.isEmpty { documents[i - 1].title = lower.title }
        if documents[i - 1].created == nil { documents[i - 1].created = lower.created }
        if documents[i - 1].correspondentID == nil { documents[i - 1].correspondentID = lower.correspondentID }
        if documents[i - 1].documentTypeID == nil { documents[i - 1].documentTypeID = lower.documentTypeID }
        if documents[i - 1].storagePathID == nil { documents[i - 1].storagePathID = lower.storagePathID }
        documents[i - 1].tagIDs.formUnion(lower.tagIDs)
    }

    /// Verschiebt eine Seite vor eine andere Seite oder ans Ende eines Dokuments.
    public mutating func movePage(_ pageID: UUID, to documentID: UUID, before targetID: UUID? = nil) {
        guard pageID != targetID,
              let from = locate(page: pageID), documents[from.doc].state.isEditable,
              let target = editableIndex(documentID) else { return }
        if let targetID, !documents[target].pages.contains(where: { $0.id == targetID }) { return }
        let page = documents[from.doc].pages.remove(at: from.page)
        let position = targetID.flatMap { t in documents[target].pages.firstIndex { $0.id == t } }
        documents[target].pages.insert(page, at: position ?? documents[target].pages.count)
        dropIfEmptied(from.doc)
    }

    public mutating func rotatePage(_ pageID: UUID, by degrees: Int = 90) {
        guard let at = locate(page: pageID), documents[at.doc].state.isEditable else { return }
        let turned = (documents[at.doc].pages[at.page].rotation + degrees) % 360
        documents[at.doc].pages[at.page].rotation = turned < 0 ? turned + 360 : turned
    }

    /// Ändert eine Seite, etwa ihre Stempel. Bei gesperrten Dokumenten passiert nichts.
    public mutating func editPage(_ pageID: UUID, _ change: (inout ScanPage) -> Void) {
        guard let at = locate(page: pageID), documents[at.doc].state.isEditable else { return }
        change(&documents[at.doc].pages[at.page])
    }

    /// Zieht automatische Stempeltexte (z. B. {dokumenttyp}) eines Dokuments nach.
    public mutating func refreshStamps(in documentID: UUID, documentType: String?) {
        guard let d = editableIndex(documentID) else { return }
        for p in documents[d].pages.indices {
            for s in documents[d].pages[p].stamps.indices {
                documents[d].pages[p].stamps[s].refresh(documentType: documentType)
            }
        }
    }

    public func page(_ id: UUID) -> ScanPage? {
        locate(page: id).map { documents[$0.doc].pages[$0.page] }
    }

    /// Gibt allen ASN-Etiketten eines Dokuments eine neue Nummer. Präfix und
    /// Stellenzahl bleiben, wie sie auf dem Etikett stehen.
    public mutating func renumberASN(in documentID: UUID, to number: Int) {
        guard let d = editableIndex(documentID) else { return }
        for p in documents[d].pages.indices {
            for s in documents[d].pages[p].stamps.indices where documents[d].pages[p].stamps[s].asn != nil {
                var stamp = documents[d].pages[p].stamps[s]
                stamp.asn = number
                if let code = stamp.face.code {
                    let digits = code.reversed().prefix { $0.isNumber }.count
                    stamp.face.code = ASN.code(number, prefix: String(code.dropLast(digits)), digits: digits)
                }
                documents[d].pages[p].stamps[s] = stamp
            }
        }
    }

    /// Alle vergebenen Archivnummern im Stapel.
    public var usedASNs: Set<Int> {
        Set(documents.flatMap { $0.pages.flatMap { $0.stamps.compactMap(\.asn) } })
    }

    public mutating func removePage(_ pageID: UUID) {
        guard let at = locate(page: pageID), documents[at.doc].state.isEditable else { return }
        // Das Dokument bleibt auch ohne Seiten bestehen, samt Titel und Tags.
        documents[at.doc].pages.remove(at: at.page)
    }

    public mutating func removeDocument(_ id: UUID) {
        guard let i = index(id) else { return }
        switch documents[i].state {
        case .uploading, .processing: return
        case .draft, .failed, .done: documents.remove(at: i)
        }
        if openDocumentID == id { openDocumentID = nil }
    }

    public mutating func removeDone() {
        documents.removeAll { $0.state.isDone }
    }

    /// Ein Dokument, dessen letzte Seite in ein anderes gezogen wurde, verschwindet.
    /// Absichtlich leer angelegte Dokumente bleiben dagegen bestehen.
    private mutating func dropIfEmptied(_ docIndex: Int) {
        guard documents.indices.contains(docIndex), documents[docIndex].pages.isEmpty else { return }
        let removed = documents.remove(at: docIndex)
        if openDocumentID == removed.id { openDocumentID = nil }
    }

    // MARK: Metadaten und Status

    /// Ändert Titel, Tags usw. Bei gesperrten Dokumenten passiert nichts.
    public mutating func edit(_ id: UUID, _ change: (inout ScanDocument) -> Void) {
        guard let i = editableIndex(id) else { return }
        change(&documents[i])
    }

    public mutating func setState(_ state: UploadState, for id: UUID) {
        guard let i = index(id) else { return }
        documents[i].state = state
        if !state.isEditable, openDocumentID == id { openDocumentID = nil }
    }

    // MARK: Wiederherstellen nach Neustart

    /// Räumt nach dem Laden auf: Seiten ohne Bilddatei verschwinden, und ein
    /// Upload, der beim Beenden lief, wird als ungeklärt markiert.
    public mutating func restore(fileExists: (String) -> Bool) {
        var emptied: Set<UUID> = []
        for i in documents.indices {
            let hadPages = !documents[i].pages.isEmpty, pageCount = documents[i].pages.count
            documents[i].pages.removeAll { !fileExists($0.fileName) || $0.source.map { !fileExists($0.fileName) } == true }
            if hadPages && documents[i].pages.isEmpty { emptied.insert(documents[i].id) }
            if documents[i].origin != nil, documents[i].pages.count < pageCount {
                documents[i].state = .failed(message: String(localized: "Von dieser Arbeitskopie fehlen Seiten auf der Festplatte. Bitte verwerfen und in Paperless neu öffnen."))
            }
            if documents[i].state == .uploading {
                documents[i].state = .failed(message: String(localized: "Der Upload wurde unterbrochen. Bitte erst in Paperless nachsehen, ob das Dokument schon da ist."))
            }
        }
        documents.removeAll { emptied.contains($0.id) }
        if let open = openDocumentID, index(open) == nil { openDocumentID = nil }
    }

    public var allFileNames: Set<String> {
        Set(documents.flatMap { $0.pages.flatMap { [$0.fileName, $0.source?.fileName].compactMap { $0 } } })
    }
}

/// Seitengröße in Punkten und die Transformation, die das Bild dreht.
/// Reihenfolge beim Zeichnen: verschieben um (tx, ty), dann drehen um `radians`.
public struct PageLayout: Equatable, Sendable {
    public let pageWidth, pageHeight, imageWidth, imageHeight, tx, ty, radians: Double

    public init(pixelWidth: Int, pixelHeight: Int, dpi: Double, rotation: Int) {
        let scale = 72.0 / (dpi > 0 ? dpi : 300)
        let w = Double(pixelWidth) * scale, h = Double(pixelHeight) * scale
        imageWidth = w
        imageHeight = h
        switch rotation {
        case 90: (pageWidth, pageHeight, tx, ty, radians) = (h, w, 0, w, -Double.pi / 2)
        case 180: (pageWidth, pageHeight, tx, ty, radians) = (w, h, w, h, Double.pi)
        case 270: (pageWidth, pageHeight, tx, ty, radians) = (h, w, h, 0, Double.pi / 2)
        default: (pageWidth, pageHeight, tx, ty, radians) = (w, h, 0, 0, 0)
        }
    }
}
