import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import ScanCore

private func page(_ name: String) -> ScanPage { ScanPage(fileName: name, dpi: 300) }
private extension Batch {
    var layout: [[String]] { documents.map { $0.pages.map(\.fileName) } }
}

final class BatchTests: XCTestCase {
    func testScanFlow() {
        var b = Batch()
        b.append([page("a")]); b.append([page("b")])
        b.finishOpenDocument()
        b.append([page("c")])
        XCTAssertEqual(b.layout, [["a", "b"], ["c"]])
        b.reopen(b.documents[0].id)
        b.append([page("d")])
        XCTAssertEqual(b.layout, [["a", "b", "d"], ["c"]])
    }

    func testSplitAndMerge() {
        var b = Batch()
        let p = ["a", "b", "c"].map(page)
        b.append(p)
        b.edit(b.documents[0].id) { $0.title = "Vertrag"; $0.tagIDs = [1] }
        b.split(before: p[0].id)
        XCTAssertEqual(b.layout, [["a", "b", "c"]])
        b.split(before: p[1].id)
        XCTAssertEqual(b.layout, [["a"], ["b", "c"]])
        XCTAssertEqual(b.documents.map(\.title), ["Vertrag", ""])
        b.append([page("d")])
        XCTAssertEqual(b.layout, [["a"], ["b", "c", "d"]])
        b.edit(b.documents[1].id) { $0.tagIDs = [2] }
        XCTAssertFalse(b.canMergeWithPrevious(b.documents[0].id))
        b.mergeWithPrevious(b.documents[1].id)
        XCTAssertEqual(b.layout, [["a", "b", "c", "d"]])
        XCTAssertEqual(b.documents[0].tagIDs, [1, 2])
        b.append([page("e")])
        XCTAssertEqual(b.layout, [["a", "b", "c", "d", "e"]])
    }

    func testMove() {
        var b = Batch()
        let p = ["a", "b", "c"].map(page), x = page("x")
        b.append(p); b.finishOpenDocument(); b.append([x])
        let first = b.documents[0].id, second = b.documents[1].id
        b.movePage(p[2].id, to: first, before: p[0].id)
        XCTAssertEqual(b.layout, [["c", "a", "b"], ["x"]])
        b.movePage(p[2].id, to: first, before: p[1].id)
        XCTAssertEqual(b.layout, [["a", "c", "b"], ["x"]])
        b.movePage(p[0].id, to: second, before: p[1].id) // Ziel liegt nicht in diesem Dokument
        XCTAssertEqual(b.layout, [["a", "c", "b"], ["x"]])
        b.movePage(p[0].id, to: second)
        XCTAssertEqual(b.layout, [["c", "b"], ["x", "a"]])
        b.movePage(p[1].id, to: second); b.movePage(p[2].id, to: second)
        XCTAssertEqual(b.layout, [["x", "a", "b", "c"]])
    }

    /// Jede Seite muss sich im Streifen an jede Stelle ziehen lassen.
    func testFilmstripReachesEveryPosition() {
        let layout = FilmstripLayout(itemWidth: 88, spacing: 10, inset: 12)
        let names = ["a", "b", "c", "d"], n = names.count
        for from in 0..<n {
            for to in 0..<n {
                var b = Batch()
                b.append(names.map(page))
                let document = b.documents[0]
                // Auf die äußere Hälfte der Zielseite ziehen, aus Zugrichtung gesehen.
                let x = 12 + Double(to) * 98 + (to > from ? 70 : 18)
                let gap = layout.gap(at: x, scrolledBy: 0, count: n)
                b.movePage(document.pages[from].id, to: document.id,
                           before: gap < n ? document.pages[gap].id : nil)
                var expected = names
                expected.insert(expected.remove(at: from), at: to)
                XCTAssertEqual(b.layout, [expected], "\(from) → \(to)")
            }
        }
    }

    func testFilmstripLayout() {
        let layout = FilmstripLayout(itemWidth: 88, spacing: 10, inset: 12)
        XCTAssertEqual(layout.width(count: 1), 112)
        XCTAssertEqual(layout.width(count: 3), 308)
        XCTAssertEqual(layout.gap(at: 0, scrolledBy: 0, count: 3), 0)
        XCTAssertEqual(layout.gap(at: 308, scrolledBy: 0, count: 3), 3)
        XCTAssertEqual(layout.gap(at: 5000, scrolledBy: 0, count: 3), 3)
        XCTAssertEqual(layout.gap(at: 12, scrolledBy: 196, count: 9), 2) // gerollt
        for gap in 0...9 {
            XCTAssertEqual(layout.gap(at: layout.gapCenter(gap, scrolledBy: 50), scrolledBy: 50, count: 9), gap)
        }
        // 10 Seiten, 300 breit sichtbar: rechts folgt Seite 4, links nichts.
        XCTAssertEqual(layout.nextHidden(forward: true, scrolledBy: 0, visibleWidth: 300, count: 10), 3)
        XCTAssertNil(layout.nextHidden(forward: false, scrolledBy: 0, visibleWidth: 300, count: 10))
        XCTAssertEqual(layout.nextHidden(forward: false, scrolledBy: 196, visibleWidth: 300, count: 10), 1)
        XCTAssertNil(layout.nextHidden(forward: true, scrolledBy: 670, visibleWidth: 300, count: 10))
    }

    func testAddDocumentWithoutScanning() {
        var b = Batch()
        b.append([page("a")])
        let imported = b.addDocument(pages: [page("i1"), page("i2")], title: "Rechnung")
        XCTAssertEqual(b.layout, [["a"], ["i1", "i2"]])
        XCTAssertEqual(b.document(imported)?.title, "Rechnung")
        XCTAssertNotEqual(b.openDocumentID, imported) // Import öffnet nicht

        // Leeres Dokument ist offen und nimmt das nächste Blatt auf.
        let empty = b.addDocument(open: true)
        XCTAssertEqual(b.openDocumentID, empty)
        XCTAssertEqual(b.layout, [["a"], ["i1", "i2"], []])

        // Seitenbewegungen anderswo lassen das leere Dokument stehen …
        b.movePage(b.documents[1].pages[1].id, to: b.documents[0].id)
        XCTAssertEqual(b.layout, [["a", "i2"], ["i1"], []])
        // … ein Dokument, dem die letzte Seite genommen wird, verschwindet.
        b.movePage(b.documents[1].pages[0].id, to: empty)
        XCTAssertEqual(b.layout, [["a", "i2"], ["i1"]])
        b.append([page("s")])
        XCTAssertEqual(b.layout, [["a", "i2"], ["i1", "s"]])

        // Nach dem Neustart bleiben absichtlich leere Dokumente erhalten.
        b.addDocument()
        b.restore { _ in true }
        XCTAssertEqual(b.layout, [["a", "i2"], ["i1", "s"], []])
    }

    func testDeletingLastPageKeepsDocument() {
        var b = Batch()
        let a = page("a")
        b.append([a])
        let id = b.documents[0].id
        b.edit(id) { $0.title = "Vertrag"; $0.tagIDs = [3] }
        b.removePage(a.id)
        XCTAssertEqual(b.layout, [[]])
        XCTAssertEqual(b.document(id)?.title, "Vertrag")
        XCTAssertEqual(b.document(id)?.tagIDs, [3])
        XCTAssertEqual(b.openDocumentID, id) // bleibt offen, nächstes Blatt landet hier
        b.append([page("b")])
        XCTAssertEqual(b.layout, [["b"]])
    }

    func testLockedDocumentsStayUntouched() {
        var b = Batch()
        let p = ["a", "b"].map(page)
        b.append(p)
        let id = b.documents[0].id
        b.setState(.processing(taskID: "t"), for: id)
        XCTAssertNil(b.openDocumentID)
        b.split(before: p[1].id); b.removePage(p[0].id); b.rotatePage(p[0].id); b.removeDocument(id); b.reopen(id)
        XCTAssertEqual(b.layout, [["a", "b"]])
        XCTAssertEqual(b.documents[0].pages[0].rotation, 0)
        b.append([page("c")])
        XCTAssertEqual(b.layout, [["a", "b"], ["c"]])
        XCTAssertFalse(b.canMergeWithPrevious(b.documents[1].id))
        b.setState(.done(note: nil), for: id); b.removeDone()
        XCTAssertEqual(b.layout, [["c"]])
    }

    func testRestoreAndCoding() throws {
        var b = Batch()
        b.append([page("a"), page("weg")]); b.finishOpenDocument(); b.append([page("weg2")])
        b.setState(.uploading, for: b.documents[0].id)
        var c = try JSONDecoder().decode(Batch.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(b, c)
        c.restore { $0 == "a" }
        XCTAssertEqual(c.layout, [["a"]])
        XCTAssertNil(c.openDocumentID)
        guard case .failed = c.documents[0].state else { return XCTFail() }
    }

    func testRotationLayoutMapsImageOntoPage() {
        for (rotation, topLeft) in [(0, (0.0, 1.0)), (90, (1, 1)), (180, (1, 0)), (270, (0, 0))] {
            let l = PageLayout(pixelWidth: 2480, pixelHeight: 3508, dpi: 300, rotation: rotation)
            func map(_ x: Double, _ y: Double) -> (Double, Double) {
                (l.tx + x * cos(l.radians) - y * sin(l.radians), l.ty + x * sin(l.radians) + y * cos(l.radians))
            }
            let corners = [(0.0, 0.0), (l.imageWidth, 0), (0, l.imageHeight), (l.imageWidth, l.imageHeight)].map { map($0.0, $0.1) }
            XCTAssertEqual(corners.map(\.0).min()!, 0, accuracy: 0.001)
            XCTAssertEqual(corners.map(\.1).min()!, 0, accuracy: 0.001)
            XCTAssertEqual(corners.map(\.0).max()!, l.pageWidth, accuracy: 0.001)
            XCTAssertEqual(corners.map(\.1).max()!, l.pageHeight, accuracy: 0.001)
            // Obere linke Ecke des Bildes wandert im Uhrzeigersinn.
            let tl = map(0, l.imageHeight)
            XCTAssertEqual(tl.0, topLeft.0 * l.pageWidth, accuracy: 0.001)
            XCTAssertEqual(tl.1, topLeft.1 * l.pageHeight, accuracy: 0.001)
        }
        XCTAssertEqual(PageLayout(pixelWidth: 2480, pixelHeight: 3508, dpi: 300, rotation: 0).pageWidth, 595.2, accuracy: 0.1)
    }
}

final class PaperlessTests: XCTestCase {
    func testNormalize() {
        func n(_ s: String) -> String? { PaperlessClient.normalize(s)?.absoluteString }
        XCTAssertEqual(n(" http://10.0.0.5:8000/ "), "http://10.0.0.5:8000")
        XCTAssertEqual(n("paperless.example.de"), "https://paperless.example.de")
        XCTAssertEqual(n("https://x.de/paperless/dashboard?a=1"), "https://x.de/paperless")
        XCTAssertEqual(n("localhost:8000"), "http://localhost:8000")
        XCTAssertEqual(n("https://x.de/api/"), "https://x.de")
        XCTAssertNil(n("")); XCTAssertNil(n("ftp://x.de"))
    }

    func testStatusFormats() throws {
        func s(_ t: String) throws -> TaskStatus { try PaperlessClient.parseStatus(Data(t.utf8)) }
        XCTAssertEqual(try s(#"[]"#), .running)
        XCTAssertEqual(try s(#"[{"status":"STARTED","result":null}]"#), .running)
        XCTAssertEqual(try s(#"[{"status":"SUCCESS","result":"Success. New document id 7 created"}]"#), .success(note: "Success. New document id 7 created"))
        XCTAssertEqual(try s(#"{"count":1,"results":[{"status":"failure","result_data":{"error_message":"kaputt"}}]}"#), .failure("kaputt"))
        XCTAssertThrowsError(try s("<html>"))
    }

    func testFileName() {
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(FileNaming.pdfName(title: " Rechnung 3/4: Müller ", date: Date(timeIntervalSince1970: 0), timeZone: utc), "Rechnung 3 4  Müller.pdf")
        XCTAssertEqual(FileNaming.pdfName(title: " ", date: Date(timeIntervalSince1970: 0), timeZone: utc), "Scan 1970-01-01 00.00.00.pdf")
    }

    /// Läuft nur, wenn PAPERLESS_MOCK auf einen Testserver zeigt.
    func testAgainstServer() async throws {
        guard let server = ProcessInfo.processInfo.environment["PAPERLESS_MOCK"] else { throw XCTSkip("kein Testserver") }
        let client = try PaperlessClient(server: server, token: "geheim")
        let lookups = try await client.loadLookups()
        XCTAssertEqual(lookups.tags.map(\.name), ["Auto", "Bank", "Zoo"])
        let id = try await client.upload(UploadRequest(pdf: Data([0x25, 0x50, 0x44, 0x46, 0, 13, 10, 255]), fileName: "Müller \"x\".pdf",
                                                       title: "Größe", correspondentID: 3, tagIDs: [1, 2]))
        let status = try await client.status(taskID: id)
        XCTAssertEqual(status, .success(note: "ok"))
        do { _ = try await PaperlessClient(server: server, token: "falsch").loadLookups(); XCTFail() }
        catch { XCTAssertEqual(error as? PaperlessError, .unauthorized) }
        do { _ = try await PaperlessClient(server: server + "/alt", token: "geheim").loadLookups(); XCTFail() }
        catch { XCTAssertEqual(error as? PaperlessError, .redirected("https://neu.example/")) }
    }
}

final class StoragePathTests: XCTestCase {
    /// Beantwortet Listen und Upload; `denied` antwortet bei Speicherpfaden mit diesem Status.
    private final class Server: HTTPTransport, @unchecked Sendable {
        var denied: Int?
        var body = ""
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let path = request.url!.path
            var status = 200
            var answer = #"{"next": null, "results": [{"id": 7, "name": "Steuer"}]}"#
            if path.contains("storage_paths"), let denied { status = denied; answer = "{}" }
            if path.contains("post_document") {
                body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                answer = "\"\(UUID().uuidString)\""
            }
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testLoadAndUpload() async throws {
        let server = Server()
        let client = try PaperlessClient(server: "http://localhost", token: "x", transport: server)
        let lookups = try await client.loadLookups()
        XCTAssertEqual(lookups.storagePaths, [NamedItem(id: 7, name: "Steuer")])
        _ = try await client.upload(UploadRequest(pdf: Data(), fileName: "a.pdf", storagePathID: 7))
        XCTAssertTrue(server.body.contains("name=\"storage_path\"\r\n\r\n7\r\n"))
        _ = try await client.upload(UploadRequest(pdf: Data(), fileName: "a.pdf"))
        XCTAssertFalse(server.body.contains("storage_path"))
    }

    func testMissingPermissionKeepsOtherLookups() async throws {
        for status in [403, 404] {
            let server = Server()
            server.denied = status
            let lookups = try await PaperlessClient(server: "http://localhost", token: "x", transport: server).loadLookups()
            XCTAssertEqual(lookups.storagePaths, [])
            XCTAssertEqual(lookups.tags.count, 1)
        }
    }

    func testOldBatchLoadsAndMergeFillsGap() throws {
        let old = #"{"id":"\#(UUID().uuidString)","pages":[],"title":"Alt","tagIDs":[],"state":{"draft":{}}}"#
        XCTAssertNil(try JSONDecoder().decode(ScanDocument.self, from: Data(old.utf8)).storagePathID)
        var b = Batch(documents: [ScanDocument(), ScanDocument(storagePathID: 7)])
        b.mergeWithPrevious(b.documents[1].id)
        XCTAssertEqual(b.documents.map(\.storagePathID), [7])
    }
}

final class CreateLookupTests: XCTestCase {
    private final class Server: HTTPTransport, @unchecked Sendable {
        var postStatus = 201
        var posts: [URLRequest] = []
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            var status = 200
            var answer = #"{"next": null, "results": [{"id": 4, "name": "Stadtwerke"}]}"#
            if request.httpMethod == "POST" {
                posts.append(request)
                status = postStatus
                answer = status == 201 ? #"{"id": 9, "slug": "neu", "name": "Neu", "match": ""}"# : #"{"error": "unique"}"#
            }
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testCreate() async throws {
        let server = Server()
        let client = try PaperlessClient(server: "http://localhost", token: "x", transport: server)
        for kind in [CreatableLookup.correspondents, .documentTypes, .tags] {
            let item = try await client.create(kind, name: "Neu")
            XCTAssertEqual(item, NamedItem(id: 9, name: "Neu"))
        }
        XCTAssertEqual(server.posts.map { $0.url!.absoluteString },
                       ["correspondents", "document_types", "tags"].map { "http://localhost/api/\($0)/" })
        XCTAssertEqual(server.posts[0].httpBody, Data(#"{"name":"Neu"}"#.utf8))
        XCTAssertEqual(server.posts[0].value(forHTTPHeaderField: "Content-Type"), "application/json")
    }

    func testExistingIsReusedAndErrorsSurface() async throws {
        let server = Server()
        let client = try PaperlessClient(server: "http://localhost", token: "x", transport: server)
        server.postStatus = 400
        let existing = try await client.create(.tags, name: "stadtwerke")
        XCTAssertEqual(existing.id, 4)
        do { _ = try await client.create(.tags, name: "Fehlt"); XCTFail() }
        catch { XCTAssertEqual(error as? PaperlessError, .http(400, #"{"error": "unique"}"#)) }
        server.postStatus = 403
        do { _ = try await client.create(.tags, name: "Stadtwerke"); XCTFail() }
        catch { XCTAssertEqual(error as? PaperlessError, .forbidden) }
    }

    func testInsertKeepsOrder() {
        var lookups = Lookups()
        lookups[.tags] = [NamedItem(id: 1, name: "Zoo")]
        lookups[.tags].append(NamedItem(id: 2, name: "auto"))
        XCTAssertEqual(lookups.tags.map(\.name), ["auto", "Zoo"])
        XCTAssertEqual(lookups.tags.named("AUTO")?.id, 2)
        XCTAssertNil(lookups.tags.named("Aut"))
    }
}

final class UpdateTests: XCTestCase {
    func testVersions() {
        let v = { AppVersion($0)! }
        XCTAssertLessThan(v("0.2"), v("0.2.1"))
        XCTAssertLessThan(v("0.9"), v("v0.10"))
        XCTAssertEqual(v("0.3"), v("0.3.0"))
        XCTAssertEqual(v("0.2-3-gabc1234-dirty"), v("0.2"))
        XCTAssertEqual(v("v0.2.1").description, "0.2.1")
        for bad in ["", "v", "abc", "1..2", "1.x"] { XCTAssertNil(AppVersion(bad), bad) }
    }

    func testFeed() throws {
        func release(_ tag: String, body: String = "", digest: String = #""sha256:AB""#, flags: String = #""draft":false,"prerelease":false"#) -> String {
            #"{"tag_name":"\#(tag)",\#(flags),"body":"\#(body)","assets":[{"name":"Scanless.zip","digest":\#(digest),"browser_download_url":"https://example.org/\#(tag).zip"}]}"#
        }
        let json = "[" + [
            release("v0.2.1"), release("v0.4", body: #"## Neu\r\n- Eins\r\n* Zwei\n\n**Full Changelog**: https://x"#), release("v0.3"),
            release("v0.5", flags: #""draft":false,"prerelease":true"#), release("v0.6", digest: "null"), release("nightly"),
            release("v0.7", flags: #""draft":true,"prerelease":false"#),
        ].joined(separator: ",") + "]"
        let releases = try UpdateFeed.parse(Data(json.utf8))
        let newer = UpdateFeed.newer(than: AppVersion("0.2.1")!, in: releases)
        XCTAssertEqual(newer.map(\.version.description), ["0.4", "0.3"])
        XCTAssertEqual(newer[0].changes, ["Eins", "Zwei"])
        XCTAssertEqual(newer[0].sha256, "ab")
        XCTAssertTrue(UpdateFeed.newer(than: AppVersion("0.4")!, in: releases).isEmpty)
    }
}

final class WorkingCopyTests: XCTestCase {
    private func copy(_ names: String...) -> ScanDocument {
        let pages = names.map(page)
        return ScanDocument(pages: pages, title: "Vertrag", correspondentID: 1, tagIDs: [2],
                            origin: PaperlessOrigin(documentID: 42, pageIDs: pages.map(\.id)))
    }

    func testChangesAreDetected() {
        let original = copy("a", "b")
        XCTAssertFalse(original.hasChanges)
        var b = Batch(); b.add(original)
        b.append([page("c")])
        XCTAssertTrue(b.documents[0].hasChanges)
        b.removePage(b.documents[0].pages[2].id)
        XCTAssertFalse(b.documents[0].hasChanges)
        b.rotatePage(original.pages[0].id)
        XCTAssertTrue(b.documents[0].hasChanges)
        b.rotatePage(original.pages[0].id, by: -90)
        b.movePage(original.pages[1].id, to: original.id, before: original.pages[0].id)
        XCTAssertTrue(b.documents[0].hasChanges)
    }

    func testSplitKeepsOriginOnFirstPart() {
        let original = copy("a", "b", "c")
        var b = Batch(); b.add(original)
        b.split(before: original.pages[1].id)
        XCTAssertEqual(b.documents.map { $0.origin?.documentID }, [42, nil])
        XCTAssertTrue(b.documents[0].hasChanges)
        XCTAssertEqual(b.documents[1].title, "Vertrag (Teil 2)")
        XCTAssertEqual(b.documents[1].correspondentID, 1)
        XCTAssertEqual(b.documents[1].tagIDs, [2])
    }

    func testMergeProtectsWorkingCopy() {
        var b = Batch(documents: [ScanDocument(pages: [page("x")], title: "Neu", tagIDs: [9]), copy("a"), ScanDocument(pages: [page("y")], tagIDs: [8])])
        XCTAssertFalse(b.canMergeWithPrevious(b.documents[1].id))
        b.mergeWithPrevious(b.documents[2].id)
        XCTAssertEqual(b.documents[1].pages.map(\.fileName), ["a", "y"])
        XCTAssertEqual(b.documents[1].tagIDs, [2])
        XCTAssertEqual(b.documents[1].origin?.documentID, 42)
    }

    func testSourceFilesSurviveAndMissingPagesAreReported() throws {
        var doc = copy("a", "b")
        doc.pages[0].source = PDFSource(fileName: "o.pdf", index: 0)
        var b = Batch(documents: [doc])
        XCTAssertEqual(b.allFileNames, ["a", "b", "o.pdf"])
        XCTAssertEqual(try JSONDecoder().decode(Batch.self, from: JSONEncoder().encode(b)), b)
        b.restore { $0 != "o.pdf" }
        XCTAssertEqual(b.documents[0].pages.map(\.fileName), ["b"])
        guard case .failed = b.documents[0].state else { return XCTFail() }
    }
}

/// Beim Bearbeiten darf kein Aufruf ein vorhandenes Dokument ändern oder löschen.
final class ArchiveRequestTests: XCTestCase {
    private final class Server: HTTPTransport, @unchecked Sendable {
        var log: [String] = []
        var body = ""
        var old = false
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            log.append(request.httpMethod! + " " + request.url!.absoluteString.replacingOccurrences(of: "http://localhost/api/", with: ""))
            body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            let doc = #"{"id":5,"title":"T","created":"2026-12-01","correspondent":null,"document_type":1,"storage_path":null,"tags":[3],"archive_serial_number":7,"page_count":2,"user_can_change":true"#
                + (old ? "}" : #","versions":[{"id":5,"added":"2026-12-01T00:00:00Z","version_label":null,"checksum":"x","is_root":true}]}"#)
            let path = request.url!.path
            let answer = path.contains("update_version") ? "\"\(UUID().uuidString)\""
                : path.hasSuffix("/5") || path.hasSuffix("/5/") ? doc : #"{"count":1,"next":null,"results":["# + doc + "]}"
            return (Data(answer.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    func testEditingOnlyAppendsVersion() async throws {
        let server = Server()
        let client = try PaperlessClient(server: "http://localhost", token: "x", transport: server)
        let found = try await client.search(" Miete ")
        XCTAssertNil(found.results[0].editObstacle)
        _ = try await client.document(5)
        _ = try await client.download(5, original: true)
        _ = try await client.uploadVersion(of: 5, pdf: Data("%PDF".utf8), fileName: "T.pdf", label: "Bearbeitet")
        XCTAssertEqual(server.log, [
            "GET documents/?page=1&page_size=50&truncate_content=true&text=Miete",
            "GET documents/5/", "GET documents/5/download/?original=true", "POST documents/5/update_version/",
        ])
        XCTAssertTrue(server.body.contains("name=\"version_label\"\r\n\r\nBearbeitet\r\n"))
    }

    func testOldServerCanSearchButNotEdit() async throws {
        let server = Server(); server.old = true
        let found = try await PaperlessClient(server: "http://localhost", token: "x", transport: server).search("Miete")
        XCTAssertTrue(server.log.last!.hasSuffix("title_content=Miete"))
        XCTAssertNotNil(found.results[0].editObstacle)
    }
}

final class ScanGeometryTests: XCTestCase {
    private let feeder = ScanGeometry.feederUnit, flatbed = ScanGeometry.flatbedUnit

    func testAutomaticKeepsPreviousChoice() {
        XCTAssertEqual(ScanGeometry.unit(for: .auto, available: []), feeder)             // noch unbekannt
        XCTAssertEqual(ScanGeometry.unit(for: .auto, available: [feeder]), feeder)       // z. B. DS-80W
        XCTAssertEqual(ScanGeometry.unit(for: .auto, available: [flatbed, feeder]), feeder)
        XCTAssertEqual(ScanGeometry.unit(for: .auto, available: [flatbed]), flatbed)
        XCTAssertEqual(ScanGeometry.unit(for: .auto, available: [1, flatbed]), 1)        // erstes Gerät
    }

    func testChosenSourceFallsBackToAutomatic() {
        XCTAssertEqual(ScanGeometry.unit(for: .flatbed, available: [flatbed, feeder]), flatbed)
        XCTAssertEqual(ScanGeometry.unit(for: .feeder, available: [flatbed, feeder]), feeder)
        XCTAssertEqual(ScanGeometry.unit(for: .flatbed, available: [feeder]), feeder)    // keine Glasplatte
        XCTAssertEqual(ScanGeometry.unit(for: .feeder, available: [flatbed]), flatbed)   // kein Einzug
        XCTAssertEqual(ScanGeometry.unit(for: .flatbed, available: []), feeder)          // unbekannt = wie bisher
    }

    func testScanAreaInInches() {
        let glass = (width: 8.5, height: 11.7)
        let a5 = ScanGeometry.scanArea(paper: .a5, physicalWidth: glass.width, physicalHeight: glass.height, unit: .inches)
        XCTAssertEqual(a5.x, 0); XCTAssertEqual(a5.y, 0)
        XCTAssertEqual(a5.width, 148 / 25.4, accuracy: 0.0001)
        XCTAssertEqual(a5.height, 210 / 25.4, accuracy: 0.0001)
        let a6 = ScanGeometry.scanArea(paper: .a6, physicalWidth: glass.width, physicalHeight: glass.height, unit: .inches)
        XCTAssertEqual(a6.width, 105 / 25.4, accuracy: 0.0001)
        XCTAssertEqual(a6.height, 148 / 25.4, accuracy: 0.0001)
        XCTAssertEqual(ScanGeometry.scanArea(paper: nil, physicalWidth: glass.width, physicalHeight: glass.height, unit: .inches),
                       ScanGeometry.Area(width: 8.5, height: 11.7))
    }

    func testScanAreaIsClampedToGlass() {
        // Letter-Glasplatte ist schmaler und kürzer als A4: auf die Platte begrenzen.
        let a4 = ScanGeometry.scanArea(paper: .a4, physicalWidth: 8.5, physicalHeight: 11, unit: .inches)
        XCTAssertEqual(a4.width, 210 / 25.4, accuracy: 0.0001) // 8,27" passt
        XCTAssertEqual(a4.height, 11, accuracy: 0.0001)        // 11,69" gekürzt
    }

    func testScanAreaInCentimetersAndUnknownSize() {
        let a4 = ScanGeometry.scanArea(paper: .a4, physicalWidth: 21.6, physicalHeight: 29.7, unit: .centimeters)
        XCTAssertEqual(a4.width, 21.0, accuracy: 0.0001)
        XCTAssertEqual(a4.height, 29.7, accuracy: 0.0001)
        // Treiber meldet keine Größe: Papiermaß ungekürzt statt leerer Fläche.
        let unknown = ScanGeometry.scanArea(paper: .a4, physicalWidth: 0, physicalHeight: 0, unit: .centimeters)
        XCTAssertEqual(unknown.width, 21.0, accuracy: 0.0001)
        XCTAssertEqual(unknown.height, 29.7, accuracy: 0.0001)
    }
}

final class StampTests: XCTestCase {
    func testPlaceholders() {
        let date = Date(timeIntervalSince1970: 1_798_288_800) // 26.12.2026, 13:40 MEZ
        let berlin = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(StampText.resolve("BEZAHLT\n{datum} {uhrzeit}", date: date, timeZone: berlin),
                       "BEZAHLT\n26.12.2026 13:40")
        XCTAssertEqual(StampText.resolve("{jahr}", date: date, timeZone: berlin), "2026")
        XCTAssertEqual(StampText.resolve("ohne", date: date), "ohne")
    }

    func testRenumberASN() {
        let template = StampTemplate.defaults.first { $0.style.kind == .asn }!
        let stamp = template.place(x: 0.5, y: 0.5, asn: 31)
        let doc = ScanDocument(pages: [ScanPage(fileName: "a", dpi: 300, stamps: [stamp])])
        var batch = Batch(documents: [doc])
        batch.renumberASN(in: doc.id, to: 32)
        let renamed = batch.document(doc.id)!.pages[0].stamps[0]
        XCTAssertEqual(renamed.asn, 32)
        XCTAssertEqual(renamed.face.code, "ASN00032")
        XCTAssertEqual(batch.document(doc.id)!.archiveSerialNumber, 32)
    }

    func testASNCode() {
        XCTAssertEqual(ASN.code(42), "ASN00042")
        XCTAssertEqual(ASN.code(123456, digits: 5), "ASN123456")
        XCTAssertEqual(ASN.code(7, prefix: "X", digits: 3), "X007")
        let date = Date(timeIntervalSince1970: 1_798_288_800)
        let today = StampText.resolve("{datum}", date: date)
        var template = StampTemplate.defaults.first { $0.style.kind == .asn }!
        let label = template.face(date: date, asn: 3)
        XCTAssertEqual(label.code, "ASN00003")
        XCTAssertEqual(label.text, today) // ohne Dokumenttyp nur das Datum
        XCTAssertEqual(template.face(date: date, asn: 3, documentType: "Rechnung").text, "Rechnung\n" + today)
        template.text = "Posteingang"
        XCTAssertEqual(template.face(date: date, asn: 3).text, "Posteingang\n" + today) // Datum immer dabei
        template.text = ""
        XCTAssertEqual(template.face(date: date, asn: 3).text, today)
        template.text = "Eingang {datum}"
        XCTAssertEqual(template.face(date: date, asn: 3).text, "Eingang " + today) // nicht doppelt
    }

    func testPlacement() {
        // A4, Stempel 100 × 50 pt, 10 mm Rand ≈ 28,35 pt.
        let p = StampPlacement.center(for: .topRight, margin: 10, stampWidth: 100, stampHeight: 50,
                                      pageWidth: 595, pageHeight: 842)
        XCTAssertEqual(p.x * 595, 595 - 28.346 - 50, accuracy: 0.01)
        XCTAssertEqual(p.y * 842, 28.346 + 25, accuracy: 0.01)
        let c = StampPlacement.center(for: .center, margin: 10, stampWidth: 100, stampHeight: 50,
                                      pageWidth: 595, pageHeight: 842)
        XCTAssertEqual(c.x, 0.5); XCTAssertEqual(c.y, 0.5)
        // Riesiger Rand: Der Stempel bleibt auf der Seite.
        let big = StampPlacement.center(for: .bottomLeft, margin: 500, stampWidth: 100, stampHeight: 50,
                                        pageWidth: 595, pageHeight: 842)
        XCTAssertTrue((0...1).contains(big.x) && (0...1).contains(big.y))
    }

    func testStampsOnPages() throws {
        var b = Batch()
        let p = page("a")
        b.append([p])
        let face = StampTemplate.defaults[0].face()
        b.editPage(p.id) { $0.stamps.append(PlacedStamp(face: face, x: 1.4, y: 0.2)) }
        XCTAssertEqual(b.page(p.id)?.stamps.first?.x, 1) // auf die Seite begrenzt
        XCTAssertNil(b.documents[0].archiveSerialNumber)
        let label = StampTemplate.defaults.last!.face(asn: 17)
        b.editPage(p.id) { $0.stamps.append(PlacedStamp(face: label, asn: 17, x: 0.9, y: 0.1)) }
        XCTAssertEqual(b.documents[0].archiveSerialNumber, 17)
        XCTAssertEqual(b.usedASNs, [17])

        // Gesendete Dokumente bleiben unverändert.
        b.setState(.uploading, for: b.documents[0].id)
        b.editPage(p.id) { $0.stamps.removeAll() }
        XCTAssertEqual(b.page(p.id)?.stamps.count, 2)

        let copy = try JSONDecoder().decode(Batch.self, from: JSONEncoder().encode(b))
        XCTAssertEqual(copy, b)
    }

    func testStampFollowsDocumentType() {
        var b = Batch()
        let p = page("a")
        b.append([p])
        let asn = StampTemplate.defaults.last!
        let date = Date(timeIntervalSince1970: 1_798_288_800)
        let today = StampText.resolve("{datum}", date: date)
        b.editPage(p.id) { $0.stamps.append(asn.place(x: 0.5, y: 0.5, date: date, asn: 1)) }
        b.refreshStamps(in: b.documents[0].id, documentType: "Rechnung")
        XCTAssertEqual(b.page(p.id)?.stamps[0].face.text, "Rechnung\n" + today)
        b.refreshStamps(in: b.documents[0].id, documentType: nil)
        XCTAssertEqual(b.page(p.id)?.stamps[0].face.text, today)
        // Von Hand geändert: bleibt stehen.
        b.editPage(p.id) { $0.stamps[0].face.text = "Eigen"; $0.stamps[0].source = nil }
        b.refreshStamps(in: b.documents[0].id, documentType: "Vertrag")
        XCTAssertEqual(b.page(p.id)?.stamps[0].face.text, "Eigen")
    }

    func testOldBatchWithoutStampsLoads() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","fileName":"a.jpg","rotation":90,"dpi":300}"#
        let page = try JSONDecoder().decode(ScanPage.self, from: Data(json.utf8))
        XCTAssertEqual(page.rotation, 90)
        XCTAssertEqual(page.stamps, [])
    }

    func testUploadSendsASN() async throws {
        let transport = RecordingTransport()
        let client = try PaperlessClient(server: "http://localhost:8000", token: "t", transport: transport)
        _ = try? await client.upload(UploadRequest(pdf: Data("%PDF".utf8), fileName: "a.pdf", archiveSerialNumber: 42))
        let body = String(decoding: transport.lastBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"archive_serial_number\"\r\n\r\n42\r\n"))
    }
}

final class SuggestionTests: XCTestCase {
    private func items(_ names: String...) -> [NamedItem] {
        names.enumerated().map { NamedItem(id: $0.offset + 1, name: $0.element) }
    }

    func testSenderFindsCorrespondent() {
        let list = items("Stadtwerke", "Stadtwerke Musterstadt", "Deutsche Telekom", "Müller & Co. KG", "AG")
        XCTAssertEqual(SenderMatch.find("STADTWERKE MUSTERSTADT GmbH", in: list)?.id, 2)
        XCTAssertEqual(SenderMatch.find("Stadtwerke Musterstadt Vertrieb GmbH", in: list)?.id, 2)
        XCTAssertEqual(SenderMatch.find("Telekom", in: list)?.id, 3)
        XCTAssertEqual(SenderMatch.find("Müller GmbH", in: list)?.id, 4)
        XCTAssertNil(SenderMatch.find("Zahnarztpraxis Dr. Sommerfeld", in: list))
        XCTAssertNil(SenderMatch.find("Telekomat", in: list), "nur ganze Wörter")
        XCTAssertNil(SenderMatch.find("AG", in: list))
    }

    func testAmbiguousSenderFindsNothing() {
        XCTAssertNil(SenderMatch.find("Sparkasse", in: items("Sparkasse Köln", "Sparkasse Bonn")))
    }

    func testSenderIsCleanedAndMustBeInText() {
        let text = "Hausverwaltung Berger KG\nMarktplatz 3\nMietvertrag"
        XCTAssertEqual(SenderMatch.clean("Hausverwaltung Berger KG, Marktplatz 3", foundIn: text), "Hausverwaltung Berger KG")
        XCTAssertNil(SenderMatch.clean("Erfundene Firma GmbH", foundIn: text))
        XCTAssertNil(SenderMatch.clean("", foundIn: text))
    }

    func testBudgetPrefersNamesFromText() {
        XCTAssertEqual(PromptBudget.fit(["Auto", "Bank", "Auto", ""], tokens: 100, text: ""), ["Auto", "Bank"])
        XCTAssertEqual(PromptBudget.fit(["Auto", "Bank", "Strom"], tokens: 10, text: "Abrechnung STROM"), ["Strom", "Auto"])
    }
}

private final class RecordingTransport: HTTPTransport, @unchecked Sendable {
    var lastBody: Data?
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lastBody = request.httpBody
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (Data("\"\(UUID().uuidString)\"".utf8), response)
    }
}
