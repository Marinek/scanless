import AppKit
import ScanCore
import XCTest
@testable import ScanStapel

@MainActor
final class UndoTests: XCTestCase {
    private var store: PageStore!
    private var model: AppModel!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scanless-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = PageStore(folder: folder)
        model = AppModel(store: store)
        let pages = ["a", "b", "c"].map { ScanPage(fileName: $0 + ".jpg", dpi: 300) }
        for page in pages { try Data("x".utf8).write(to: store.url(page)) }
        model.change { $0.addDocument(pages: pages) }
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: store.folder) }

    private var document: ScanDocument { model.batch.documents[0] }
    private func exists(_ page: ScanPage) -> Bool { FileManager.default.fileExists(atPath: store.url(page).path) }

    func testDeletedPageComesBackWithItsFile() throws {
        let page = document.pages[1]
        model.change(undo: "Seite löschen") { $0.removePage(page.id) }
        XCTAssertTrue(exists(page))
        XCTAssertEqual(model.undoName, "Seite löschen")
        model.undo()
        XCTAssertEqual(document.pages[1], page)
        XCTAssertEqual(model.restored?.focus.pageID, page.id)
        XCTAssertEqual(try store.load(), model.batch)
        model.redo()
        XCTAssertEqual(document.pages.count, 2)
        model.discardHistory()
        XCTAssertFalse(exists(page))
        XCTAssertNil(model.undoName)
    }

    func testCrashLeavesNoFilesBehind() throws {
        let page = document.pages[0]
        model.change(undo: "Seite löschen") { $0.removePage(page.id) }
        let kept = document.pages[0]
        // Neustart ohne reguläres Beenden
        store.emptyTrash(keeping: try store.load().allFileNames)
        XCTAssertFalse(exists(page))
        XCTAssertTrue(exists(kept))
    }

    func testSendingEndsUndoAndRemovesFiles() {
        let page = document.pages[0], id = document.id
        model.change(undo: "Seite löschen") { $0.removePage(page.id) }
        model.change { $0.setState(.uploading, for: id) }
        XCTAssertNil(model.undoName)
        XCTAssertTrue(exists(page))
        model.change { $0.setState(.processing(taskID: "t"), for: id) }
        XCTAssertFalse(exists(page))
    }

    func testArchiveNumberIsFreedAndTakenAgain() throws {
        let next = model.nextASN
        defer { model.nextASN = next }
        let label = try XCTUnwrap(model.stampTemplates.first { $0.style.kind == .asn })
        model.placeStamp(label, on: document.pages[0].id, at: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(model.nextASN, next + 1)
        model.undo()
        XCTAssertNil(document.archiveSerialNumber)
        XCTAssertEqual(model.nextASN, next)
        model.redo()
        XCTAssertEqual(document.archiveSerialNumber, next)
        XCTAssertEqual(model.nextASN, next + 1)
    }
}
