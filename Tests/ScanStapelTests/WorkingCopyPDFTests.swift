import AppKit
import PDFKit
import ScanCore
import XCTest
@testable import ScanStapel

final class WorkingCopyPDFTests: XCTestCase {
    private var store: PageStore!

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scanless-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = PageStore(folder: folder)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: store.folder) }

    /// PDF mit echtem Text, je Seite ein Wort.
    static func makePDF(_ words: [String], size: CGSize = CGSize(width: 595, height: 842)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let context = CGContext(consumer: CGDataConsumer(data: data as CFMutableData)!, mediaBox: &box, nil)!
        for word in words {
            context.beginPage(mediaBox: &box)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: word, attributes: [.font: NSFont.systemFont(ofSize: 40)]))
            context.textPosition = CGPoint(x: 60, y: size.height - 100)
            CTLineDraw(line, context)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Dunkle Pixel im angegebenen Viertel? Ursprung oben links.
    private func hasInk(_ page: ScanPage, left: Bool, top: Bool) throws -> Bool {
        let image = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: store.url(page))))
        let w = image.pixelsWide / 2, h = image.pixelsHigh / 2
        for y in stride(from: 0, to: h, by: 4) {
            for x in stride(from: 0, to: w, by: 4)
            where image.colorAt(x: x + (left ? 0 : w), y: y + (top ? 0 : h))!.brightnessComponent < 0.4 { return true }
        }
        return false
    }

    private func texts(_ data: Data) throws -> [String] {
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        return (0..<pdf.pageCount).map { (pdf.page(at: $0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func testReorderRotateAndAppendKeepText() throws {
        var pages = try store.importOriginal(Self.makePDF(["Alpha", "Beta", "Gamma"]), name: "x")
        XCTAssertEqual(pages.count, 3)
        XCTAssertTrue(try hasInk(pages[0], left: true, top: true))
        XCTAssertFalse(try hasInk(pages[0], left: false, top: false))
        pages.swapAt(0, 2)
        pages[1].rotation = 90
        // Eine gescannte Seite dazwischen, hier die Vorschau ohne PDF-Quelle.
        var scan = pages[0]; scan.source = nil
        pages.insert(scan, at: 1)
        let data = try PDFBuilder.build(pages: pages, in: store)
        XCTAssertEqual(try texts(data), ["Gamma", "", "Beta", "Alpha"])
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual((0..<4).map { pdf.page(at: $0)!.rotation }, [0, 0, 90, 0])
        XCTAssertEqual(pdf.page(at: 1)!.bounds(for: .mediaBox).width, 595, accuracy: 1)
    }

    func testRotatedOriginalLooksUpright() throws {
        let pdf = try XCTUnwrap(PDFDocument(data: Self.makePDF(["Quer"])))
        pdf.page(at: 0)!.rotation = 90
        let pages = try store.importOriginal(try XCTUnwrap(pdf.dataRepresentation()), name: "x")
        // Oben links wandert beim Drehen nach rechts oben, die Seite wird breit.
        let size = try XCTUnwrap(PDFBuilder.pageSize(url: store.url(pages[0]), page: pages[0]))
        XCTAssertGreaterThan(size.width, size.height)
        XCTAssertTrue(try hasInk(pages[0], left: false, top: true))
        XCTAssertFalse(try hasInk(pages[0], left: true, top: false))
    }

    func testStampKeepsText() throws {
        var pages = try store.importOriginal(Self.makePDF(["Alpha", "Beta"]), name: "x")
        let template = try XCTUnwrap(StampTemplate.defaults.first)
        pages[0].stamps = [template.place(x: 0.75, y: 0.75)]
        pages[0].rotation = 90
        let data = try PDFBuilder.build(pages: pages, in: store)
        XCTAssertEqual(try texts(data), ["Alpha", "Beta"])
        // Gestempelte Seite noch einmal einlesen: Text gedreht oben rechts, Stempel unten rechts.
        let again = try store.importOriginal(data, name: "y")
        XCTAssertTrue(try hasInk(again[0], left: false, top: true))
        XCTAssertFalse(try hasInk(again[0], left: true, top: false))
    }

    func testManyPagesStaySmall() throws {
        let original = Self.makePDF((1...40).map { "Seite \($0)" })
        var pages = try store.importOriginal(original, name: "x")
        pages.reverse()
        let data = try PDFBuilder.build(pages: pages, in: store)
        XCTAssertLessThan(data.count, original.count * 3)
    }

    /// Ganzer Weg gegen einen echten Test-Server, nur wenn einer angegeben ist.
    func testAgainstPaperless() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let server = env["PAPERLESS_TEST_URL"], let token = env["PAPERLESS_TEST_TOKEN"] else { throw XCTSkip("kein Testserver") }
        let client = try PaperlessClient(server: server, token: token)
        func finish(_ task: String) async throws {
            for _ in 0..<90 {
                switch try await client.status(taskID: task) {
                case .success: return
                case .failure(let message): return XCTFail(message)
                default: try await Task.sleep(for: .seconds(1))
                }
            }
            XCTFail("Zeit abgelaufen")
        }
        let word = "Zebra" + UUID().uuidString.prefix(6).filter(\.isLetter)
        let original = Self.makePDF([word + " eins", "Zwei", "Drei"])
        try await finish(client.upload(UploadRequest(pdf: original, fileName: "o.pdf", title: "Original " + word)))
        let found = try await client.search(word)
        XCTAssertEqual(found.count, 1)
        let before = try XCTUnwrap(found.results.first)
        XCTAssertNil(before.editObstacle)
        let thumbnail = try await client.thumbnail(before.id)
        XCTAssertNotNil(NSImage(data: thumbnail))

        let file = try await client.download(before.id, original: true)
        XCTAssertEqual(file, original)
        var pages = try store.importOriginal(file, name: "o")
        pages.swapAt(0, 1); pages.removeLast()
        try await finish(client.uploadVersion(of: before.id, pdf: PDFBuilder.build(pages: pages, in: store), fileName: "n.pdf", label: "Bearbeitet mit Scanless"))

        let after = try await client.document(before.id)
        XCTAssertEqual(after.versions?.count, 2)
        XCTAssertEqual(after.title, before.title)
        XCTAssertEqual(after.versions?.first { !$0.isRoot }?.label, "Bearbeitet mit Scanless")
        // Neueste Fassung ist bearbeitet, das Original Byte für Byte dasselbe.
        let latest = try await client.download(before.id, original: true)
        XCTAssertEqual(try texts(latest), ["Zwei", word + " eins"])
        let root = try await client.download(before.id, version: before.id, original: true)
        XCTAssertEqual(root, original)
    }
}
