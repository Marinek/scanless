import XCTest
@testable import ScanCore

final class BatchHistoryTests: XCTestCase {
    private var batch = Batch()
    private var history = BatchHistory()

    override func setUp() { batch = Batch(); history = BatchHistory() }

    private func page(_ name: String) -> ScanPage { ScanPage(fileName: name, dpi: 300) }
    private func layout(_ b: Batch) -> [[String]] { b.documents.map { $0.pages.map(\.fileName) } }

    private func act(_ name: String = "x", _ update: (inout Batch) -> Void) {
        let before = batch
        update(&batch)
        if before != batch { history.record(name, before: before, after: batch) }
    }

    @discardableResult private func undo() -> Bool {
        guard let b = history.undo(batch) else { return false }
        batch = b
        return true
    }

    @discardableResult private func redo() -> Bool {
        guard let b = history.redo(batch) else { return false }
        batch = b
        return true
    }

    private func fill(_ documents: [[String]]) {
        for names in documents { batch.addDocument(pages: names.map(page)) }
    }

    func testEveryActionComesBack() {
        fill([["a", "b", "c"], ["d", "e"]])
        batch.edit(batch.documents[1].id) { $0.title = "Zwei"; $0.tagIDs = [7] }
        let start = batch, d = batch.documents, p = d[0].pages
        let actions: [(inout Batch) -> Void] = [
            { $0.movePage(p[2].id, to: d[0].id, before: p[0].id) },
            { $0.movePage(p[0].id, to: d[1].id) },
            { $0.rotatePage(p[1].id) },
            { $0.removePage(p[1].id) },
            { $0.split(before: p[1].id) },
            { $0.mergeWithPrevious(d[1].id) },
            { $0.removeDocument(d[0].id) },
            { $0.removeDocument(d[1].id) },
        ]
        for (i, action) in actions.enumerated() {
            batch = start
            history = BatchHistory()
            act("\(i)", action)
            let after = batch
            XCTAssertNotEqual(after, start, "\(i)")
            XCTAssertEqual(history.undoName(in: batch), "\(i)")
            XCTAssertTrue(undo())
            XCTAssertEqual(batch.documents, start.documents, "\(i)")
            XCTAssertNil(history.undoName(in: batch))
            XCTAssertTrue(redo())
            XCTAssertEqual(batch.documents, after.documents, "\(i)")
        }
    }

    func testLaterScansAndMetadataSurvive() {
        fill([["a", "b"]])
        let id = batch.documents[0].id
        batch.reopen(id)
        act { $0.removePage($0.documents[0].pages[0].id) }
        batch.append([page("neu")])
        batch.edit(id) { $0.title = "Danach"; $0.tagIDs = [1] }
        XCTAssertTrue(undo())
        XCTAssertEqual(layout(batch), [["a", "b", "neu"]])
        XCTAssertEqual(batch.documents[0].title, "Danach")
        XCTAssertEqual(batch.documents[0].tagIDs, [1])
        XCTAssertTrue(redo())
        XCTAssertEqual(layout(batch), [["b", "neu"]])
    }

    func testScansInVanishingDocumentMoveAlong() {
        fill([["a", "b"]])
        act { $0.split(before: $0.documents[0].pages[1].id) }
        batch.reopen(batch.documents[1].id)
        batch.append([page("neu")])
        batch.edit(batch.documents[1].id) { $0.title = "Teil 2" }
        XCTAssertTrue(undo())
        XCTAssertEqual(layout(batch), [["a", "b", "neu"]])
        XCTAssertTrue(redo())
        XCTAssertEqual(layout(batch), [["a"], ["b", "neu"]])
        XCTAssertEqual(batch.documents[1].title, "Teil 2")
    }

    func testMergeKeepsTitleTypedAfterwards() {
        fill([["a"], ["b"]])
        batch.edit(batch.documents[1].id) { $0.title = "Unten" }
        act { $0.mergeWithPrevious($0.documents[1].id) }
        batch.edit(batch.documents[0].id) { $0.title = "Von Hand" }
        XCTAssertTrue(undo())
        XCTAssertEqual(batch.documents.map(\.title), ["Von Hand", "Unten"])
    }

    func testSentDocumentsStayUntouched() {
        fill([["a", "b"], ["c", "d"]])
        let first = batch.documents[0].id, second = batch.documents[1].id
        act("eins") { $0.rotatePage($0.documents[0].pages[0].id) }
        act("zwei") { $0.rotatePage($0.documents[1].pages[0].id) }
        batch.setState(.uploading, for: second)
        XCTAssertNil(history.undoName(in: batch))
        XCTAssertFalse(undo())
        // Fehlgeschlagen: wieder Entwurf, Widerrufen geht wieder.
        batch.setState(.failed(message: "x"), for: second)
        XCTAssertEqual(history.undoName(in: batch), "zwei")
        batch.setState(.processing(taskID: "t"), for: second)
        history.forget(second)
        XCTAssertFalse(undo())

        act("drei") { $0.rotatePage($0.documents[0].pages[1].id) }
        XCTAssertTrue(undo())
        XCTAssertEqual(batch.document(first)?.pages.map(\.rotation), [90, 0])
        XCTAssertEqual(batch.document(second)?.state, .processing(taskID: "t"))
    }

    func testRemovedDoneDocumentsReturnAsDone() {
        fill([["a"], ["b"]])
        batch.setState(.done(note: "ok"), for: batch.documents[0].id)
        act { $0.removeDone() }
        XCTAssertEqual(layout(batch), [["b"]])
        XCTAssertTrue(undo())
        XCTAssertEqual(batch.documents[0].state, .done(note: "ok"))
        XCTAssertTrue(redo())
        XCTAssertEqual(layout(batch), [["b"]])
    }

    func testFocusPointsToReturningPage() {
        fill([["a", "b"], ["c"]])
        let deleted = batch.documents[0].pages[1].id, document = batch.documents[0].id
        act { $0.removePage(deleted) }
        let before = batch
        undo()
        XCTAssertEqual(batch.focus(comparedTo: before), BatchFocus(documentID: document, pageID: deleted))
    }

    func testHistoryKeepsFilesOnlyWhileNeeded() {
        history = BatchHistory(limit: 2)
        fill([["a", "b", "c", "d"]])
        for _ in 0..<3 { act { $0.removePage($0.documents[0].pages[0].id) } }
        XCTAssertEqual(history.fileNames, ["b", "c", "d"]) // „a“ ist aus dem Verlauf gefallen
    }

    /// Zufällige Bedienung mit zwischendurch gescannten Seiten: Es darf nie eine
    /// Seite verloren gehen oder doppelt auftauchen.
    func testRandomUseNeverLosesPages() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            batch = Batch(); history = BatchHistory()
            fill([["a", "b", "c"], ["d", "e"], ["f"]])
            let start = Set("abcdef".map(String.init))
            var scanned: Set<String> = []
            for i in 0..<30 {
                let pages = batch.documents.flatMap(\.pages)
                guard let p = pages.randomElement(using: &random), let d = batch.documents.randomElement(using: &random) else { break }
                switch Int.random(in: 0..<9, using: &random) {
                case 0: act { $0.movePage(p.id, to: d.id, before: d.pages.randomElement()?.id) }
                case 1: act { $0.split(before: p.id) }
                case 2: act { $0.mergeWithPrevious(d.id) }
                case 3: act { $0.removePage(p.id) }
                case 4: act { $0.removeDocument(d.id) }
                case 5: batch.reopen(d.id); batch.append([page("s\(i)")]); scanned.insert("s\(i)")
                case 6: redo()
                default: undo()
                }
                let names = batch.documents.flatMap { $0.pages.map(\.fileName) }
                XCTAssertEqual(names.count, Set(names).count, "doppelt")
            }
            while !history.undoSteps.isEmpty { guard undo() else { return XCTFail("bleibt hängen") } }
            XCTAssertEqual(Set(batch.documents.flatMap { $0.pages.map(\.fileName) }), start.union(scanned))
        }
    }
}
