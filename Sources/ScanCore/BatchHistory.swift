import Foundation

/// Widerrufen und Wiederholen für Seiten und Dokumente.
///
/// Ein Schritt merkt sich den Stapel davor und danach. Beim Widerrufen wird aber
/// nicht der alte Stapel zurückgeholt, sondern nur dieser eine Unterschied:
/// Inzwischen gescannte Seiten, neue Angaben und der Sendestatus bleiben.
public struct BatchHistory: Sendable {
    struct Step: Sendable {
        let name: String
        let before, after: Batch
    }

    private(set) var undoSteps: [Step] = []
    private(set) var redoSteps: [Step] = []
    private let limit: Int

    public init(limit: Int = 50) { self.limit = limit }

    public mutating func record(_ name: String, before: Batch, after: Batch) {
        undoSteps.append(Step(name: name, before: before, after: after))
        if undoSteps.count > limit { undoSteps.removeFirst(undoSteps.count - limit) }
        redoSteps = []
    }

    /// Name des Schritts, der sich jetzt widerrufen lässt; nil = nichts da oder
    /// das Dokument wird gerade gesendet.
    public func undoName(in batch: Batch) -> String? {
        undoSteps.last.flatMap { batch.applying(from: $0.after, to: $0.before) == nil ? nil : $0.name }
    }

    public func redoName(in batch: Batch) -> String? {
        redoSteps.last.flatMap { batch.applying(from: $0.before, to: $0.after) == nil ? nil : $0.name }
    }

    public mutating func undo(_ batch: Batch) -> Batch? {
        guard let step = undoSteps.last, let result = batch.applying(from: step.after, to: step.before) else { return nil }
        undoSteps.removeLast()
        // Der wirkliche Stand zählt: Wiederholen bringt auch zurück, was seit dem Schritt dazukam.
        redoSteps.append(Step(name: step.name, before: result, after: batch))
        return result
    }

    public mutating func redo(_ batch: Batch) -> Batch? {
        guard let step = redoSteps.last, let result = batch.applying(from: step.before, to: step.after) else { return nil }
        redoSteps.removeLast()
        undoSteps.append(Step(name: step.name, before: batch, after: result))
        return result
    }

    /// Ein gesendetes Dokument lässt sich nicht mehr umbauen. Mit seinen Schritten
    /// verfallen auch alle, die nur über sie erreichbar wären.
    public mutating func forget(_ documentID: UUID) {
        func touches(_ step: Step) -> Bool { step.before.changedDocuments(to: step.after).contains(documentID) }
        if let last = undoSteps.lastIndex(where: touches) { undoSteps.removeFirst(last + 1) }
        if let last = redoSteps.lastIndex(where: touches) { redoSteps.removeFirst(last + 1) }
    }

    /// Bilder, die für die Schritte noch gebraucht werden.
    public var fileNames: Set<String> {
        (undoSteps + redoSteps).reduce(into: []) { $0.formUnion($1.before.allFileNames); $0.formUnion($1.after.allFileNames) }
    }
}

/// Wo nach dem Widerrufen etwas zu sehen ist. Ohne Seite bleibt die gezeigte stehen.
public struct BatchFocus: Equatable, Sendable {
    public let documentID: UUID
    public let pageID: UUID?
}

/// Drei-Wege-Abgleich: Was der Schritt nicht verändert hat oder wer es seither
/// geändert hat, behält den jetzigen Wert.
private func merge<T: Equatable>(_ from: T, _ to: T, now: T) -> T { from == to || now != from ? now : to }

extension Batch {
    /// Dokumente, die sich unterscheiden. Der Sendestatus zählt nicht.
    public func changedDocuments(to other: Batch) -> Set<UUID> {
        func plain(_ batch: Batch) -> [UUID: ScanDocument] {
            Dictionary(uniqueKeysWithValues: batch.documents.map { document in
                var copy = document
                copy.state = .draft
                return (copy.id, copy)
            })
        }
        let a = plain(self), b = plain(other)
        return Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
    }

    /// Überträgt den Unterschied zwischen zwei Ständen auf diesen Stapel.
    /// nil, wenn das nicht geht, etwa weil ein Dokument gerade gesendet wird.
    func applying(from a: Batch, to b: Batch) -> Batch? {
        let changed = a.changedDocuments(to: b)
        let known = Set((a.documents + b.documents).flatMap { $0.pages.map(\.id) })
        var late: [(document: UUID, pages: [ScanPage])] = [] // seit dem Schritt dazugekommen

        for id in changed {
            let old = a.document(id)
            guard let now = document(id) else {
                if old != nil { return nil }
                continue
            }
            guard let old, now.state.isEditable || (now.state.isDone && now.state == old.state),
                  now.pages.map(\.id).filter(known.contains) == old.pages.map(\.id) else { return nil }
            let new = now.pages.filter { !known.contains($0.id) }
            if !new.isEmpty { late.append((id, new)) }
        }
        // Nichts verdoppeln: Eine zurückkehrende Seite darf nirgends sonst stecken.
        let elsewhere = Set(documents.filter { !changed.contains($0.id) }.flatMap { $0.pages.map(\.id) })
        guard b.documents.filter({ changed.contains($0.id) }).allSatisfy({ $0.pages.allSatisfy { !elsewhere.contains($0.id) } }) else { return nil }

        var result: [ScanDocument] = documents.compactMap { now in
            guard changed.contains(now.id), let old = a.document(now.id) else { return now }
            guard let new = b.document(now.id) else { return nil }
            var merged = now
            merged.pages = new.pages.map { mergedPage($0, from: a) }
            merged.title = merge(old.title, new.title, now: now.title)
            merged.created = merge(old.created, new.created, now: now.created)
            merged.correspondentID = merge(old.correspondentID, new.correspondentID, now: now.correspondentID)
            merged.documentTypeID = merge(old.documentTypeID, new.documentTypeID, now: now.documentTypeID)
            merged.storagePathID = merge(old.storagePathID, new.storagePathID, now: now.storagePathID)
            merged.tagIDs = now.tagIDs.subtracting(old.tagIDs.subtracting(new.tagIDs)).union(new.tagIDs.subtracting(old.tagIDs))
            return merged
        }
        for (i, new) in b.documents.enumerated() where changed.contains(new.id) && a.document(new.id) == nil {
            var restored = new
            restored.pages = new.pages.map { mergedPage($0, from: a) }
            let before = b.documents[..<i].reversed().lazy.compactMap { p in result.firstIndex { $0.id == p.id } }.first
            result.insert(restored, at: before.map { $0 + 1 } ?? 0)
        }
        for (id, pages) in late {
            let oldPages = Set(a.document(id)?.pages.map(\.id) ?? [])
            if let i = result.firstIndex(where: { $0.id == id })
                ?? result.lastIndex(where: { $0.pages.contains { oldPages.contains($0.id) } }) {
                result[i].pages += pages
            } else if var kept = document(id) {
                kept.pages = pages // sein Dokument verschwindet, die neuen Seiten nicht
                result.append(kept)
            }
        }
        func canOpen(_ id: UUID) -> Bool { result.contains { $0.id == id && $0.state.isEditable } }
        let open = openDocumentID.flatMap { canOpen($0) ? $0 : b.openDocumentID.flatMap { canOpen($0) ? $0 : nil } }
        return Batch(documents: result, openDocumentID: open)
    }

    private func mergedPage(_ new: ScanPage, from a: Batch) -> ScanPage {
        guard let old = a.page(new.id), var now = page(new.id) else { return new }
        now.rotation = merge(old.rotation, new.rotation, now: now.rotation)
        guard old.stamps != new.stamps else { return now }
        now.stamps = new.stamps.compactMap { stamp in
            guard let before = old.stamps.first(where: { $0.id == stamp.id }) else { return stamp }
            guard var current = now.stamps.first(where: { $0.id == stamp.id }) else { return nil }
            current.x = merge(before.x, stamp.x, now: current.x)
            current.y = merge(before.y, stamp.y, now: current.y)
            return current
        }
        return now
    }

    /// Dokument und Seite, an denen sich gegenüber `old` sichtbar etwas geändert hat.
    public func focus(comparedTo old: Batch) -> BatchFocus? {
        let changed = old.changedDocuments(to: self)
        let candidates = documents.filter { changed.contains($0.id) }
        for document in candidates {
            if let page = document.pages.first(where: { old.page($0.id) != $0 }) {
                return BatchFocus(documentID: document.id, pageID: page.id)
            }
        }
        return (candidates.first { old.document($0.id) == nil } ?? candidates.first).map { BatchFocus(documentID: $0.id, pageID: nil) }
    }
}
