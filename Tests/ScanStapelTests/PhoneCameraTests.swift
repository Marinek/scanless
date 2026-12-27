import AppKit
import ScanCore
import XCTest
@testable import ScanStapel

@MainActor
final class PhoneCameraTests: XCTestCase {
    private var store: PageStore!

    override func setUp() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scanless-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = PageStore(folder: folder)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: store.folder) }

    private func image(_ width: Int, _ height: Int, color: NSColor, type: NSBitmapImageRep.FileType) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.set()
        NSRect(x: 0, y: 0, width: width, height: height).fill(using: .copy)
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: type, properties: [:]))
    }

    private func pasteboard(_ items: [[NSPasteboard.PasteboardType: Data]]) -> NSPasteboard {
        let board = NSPasteboard.withUniqueName()
        board.writeObjects(items.map { entries in
            let item = NSPasteboardItem()
            for (type, data) in entries { item.setData(data, forType: type) }
            return item
        })
        return board
    }

    func testScannedDocumentBecomesA4Pages() throws {
        // iPhone-Scans können beliebig große PDF-Seiten haben.
        for size in [CGSize(width: 595, height: 842), CGSize(width: 2480, height: 3508)] {
            let pages = try store.importCapture(WorkingCopyPDFTests.makePDF(["Eins", "Zwei"], size: size))
            XCTAssertEqual(pages.count, 2)
            let page = try XCTUnwrap(PDFBuilder.pageSize(url: store.url(pages[0]), page: pages[0]))
            XCTAssertEqual(page.height, 842, accuracy: 3)
            XCTAssertEqual(try XCTUnwrap(PixelSizes.size(store.url(pages[0]))).height, 3508, accuracy: 60)
        }
    }

    func testPhotoFitsA4AndTransparencyTurnsWhite() throws {
        let photo = try store.importCapture(image(3024, 4032, color: .red, type: .jpeg))
        XCTAssertEqual(photo.count, 1)
        let size = try XCTUnwrap(PDFBuilder.pageSize(url: store.url(photo[0]), page: photo[0]))
        XCTAssertLessThanOrEqual(size.width, 597)
        XCTAssertLessThanOrEqual(size.height, 843)

        let sketch = try store.importCapture(image(100, 100, color: .clear, type: .png))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: store.url(sketch[0]))))
        XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: 50, y: 50)).brightnessComponent, 0.95)
    }

    func testGarbageIsRejected() {
        XCTAssertThrowsError(try store.importCapture(Data("kein Bild".utf8)))
    }

    func testCaptureArrivesOnce() throws {
        let jpeg = try image(20, 20, color: .red, type: .jpeg), tiff = try image(20, 20, color: .red, type: .tiff)
        let pdf = WorkingCopyPDFTests.makePDF(["Eins"])
        let view = PhoneCameraView()
        var received: [Data] = []
        view.onCapture = { received = $0 }

        XCTAssertTrue(view.readSelection(from: pasteboard([[NSPasteboard.PasteboardType("public.jpeg"): jpeg, .tiff: tiff]])))
        XCTAssertEqual(received.count, 1)
        XCTAssertTrue(view.readSelection(from: pasteboard([[.pdf: pdf, .tiff: tiff]])))
        XCTAssertEqual(received, [pdf])
        XCTAssertFalse(view.readSelection(from: pasteboard([[.string: Data("Text".utf8)]])))
    }

    func testAcceptsImagesAndPDFOnly() {
        let view = PhoneCameraView()
        for type in [NSPasteboard.PasteboardType("public.jpeg"), .png, .tiff, .pdf] {
            XCTAssertTrue(view.validRequestor(forSendType: nil, returnType: type) as? NSView === view, type.rawValue)
        }
        XCTAssertNil(view.validRequestor(forSendType: nil, returnType: .string))
    }
}
