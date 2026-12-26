import Foundation

public struct ScanPage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var fileName: String
    /// Drehung im Uhrzeigersinn: 0, 90, 180 oder 270.
    public var rotation: Int
    /// Auflösung, mit der gescannt wurde. Bestimmt die Papiergröße im PDF.
    public var dpi: Double
    /// Virtuelle Stempel; sie landen beim Senden im PDF, das Bild bleibt unverändert.
    public var stamps: [PlacedStamp]

    public init(id: UUID = UUID(), fileName: String, rotation: Int = 0, dpi: Double, stamps: [PlacedStamp] = []) {
        self.id = id
        self.fileName = fileName
        self.rotation = rotation
        self.dpi = dpi
        self.stamps = stamps
    }

    private enum CodingKeys: String, CodingKey { case id, fileName, rotation, dpi, stamps }

    /// Stapel aus älteren Versionen haben noch keine Stempel.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        fileName = try c.decode(String.self, forKey: .fileName)
        rotation = try c.decode(Int.self, forKey: .rotation)
        dpi = try c.decode(Double.self, forKey: .dpi)
        stamps = try c.decodeIfPresent([PlacedStamp].self, forKey: .stamps) ?? []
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
    public var correspondentID: Int?
    public var documentTypeID: Int?
    public var storagePathID: Int?
    public var tagIDs: Set<Int>
    public var state: UploadState

    public init(id: UUID = UUID(), pages: [ScanPage] = [], title: String = "",
                correspondentID: Int? = nil, documentTypeID: Int? = nil, storagePathID: Int? = nil,
                tagIDs: Set<Int> = [], state: UploadState = .draft) {
        self.id = id
        self.pages = pages
        self.title = title
        self.correspondentID = correspondentID
        self.documentTypeID = documentTypeID
        self.storagePathID = storagePathID
        self.tagIDs = tagIDs
        self.state = state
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

    /// "Dokument fertig": Die nächste Seite beginnt ein neues Dokument.
    public mutating func finishOpenDocument() { openDocumentID = nil }

    /// Öffnet ein früheres Dokument wieder, etwa für eine vergessene Seite.
    public mutating func reopen(_ id: UUID) {
        if editableIndex(id) != nil { openDocumentID = id }
    }

    // MARK: Trennen, Zusammenfügen, Sortieren

    /// Trennt vor der angegebenen Seite. Metadaten bleiben beim ersten Teil.
    public mutating func split(before pageID: UUID) {
        guard let at = locate(page: pageID), at.page > 0, documents[at.doc].state.isEditable else { return }
        let tail = Array(documents[at.doc].pages[at.page...])
        documents[at.doc].pages.removeSubrange(at.page...)
        let new = ScanDocument(pages: tail)
        documents.insert(new, at: at.doc + 1)
        // Weitergescannt wird am Ende, also am hinteren Teil.
        if openDocumentID == documents[at.doc].id { openDocumentID = new.id }
    }

    public func canMergeWithPrevious(_ id: UUID) -> Bool {
        guard let i = editableIndex(id), i > 0 else { return false }
        return documents[i - 1].state.isEditable
    }

    /// Fügt ein Dokument mit dem darüberliegenden zusammen. Leere Felder des
    /// oberen Dokuments werden aus dem unteren ergänzt.
    public mutating func mergeWithPrevious(_ id: UUID) {
        guard canMergeWithPrevious(id), let i = index(id) else { return }
        let lower = documents.remove(at: i)
        documents[i - 1].pages += lower.pages
        if documents[i - 1].title.isEmpty { documents[i - 1].title = lower.title }
        if documents[i - 1].correspondentID == nil { documents[i - 1].correspondentID = lower.correspondentID }
        if documents[i - 1].documentTypeID == nil { documents[i - 1].documentTypeID = lower.documentTypeID }
        if documents[i - 1].storagePathID == nil { documents[i - 1].storagePathID = lower.storagePathID }
        documents[i - 1].tagIDs.formUnion(lower.tagIDs)
        if openDocumentID == lower.id { openDocumentID = documents[i - 1].id }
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
            let hadPages = !documents[i].pages.isEmpty
            documents[i].pages.removeAll { !fileExists($0.fileName) }
            if hadPages && documents[i].pages.isEmpty { emptied.insert(documents[i].id) }
            if documents[i].state == .uploading {
                documents[i].state = .failed(message: "Der Upload wurde unterbrochen. Bitte erst in Paperless nachsehen, ob das Dokument schon da ist.")
            }
        }
        documents.removeAll { emptied.contains($0.id) }
        if let open = openDocumentID, index(open) == nil { openDocumentID = nil }
    }

    public var allFileNames: Set<String> {
        Set(documents.flatMap { $0.pages.map(\.fileName) })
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
