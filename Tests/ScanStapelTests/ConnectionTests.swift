import ScanCore
import XCTest
@testable import ScanStapel

/// Spielt einen Paperless-Server. Achtung: `saveConnection` hier nie aufrufen,
/// es schriebe in die echte Token-Datei.
private final class FakeServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _status = 200, _hosts: [String] = [], _bodies: [String] = []
    var isDown = false
    var status: Int { get { lock.withLock { _status } } set { lock.withLock { _status = newValue } } }
    var hosts: [String] { lock.withLock { _hosts } }
    var bodies: [String] { lock.withLock { _bodies } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let (down, status) = lock.withLock {
            _hosts.append(url.host ?? "")
            if let body = request.httpBody { _bodies.append(String(decoding: body, as: UTF8.self)) }
            return (isDown, _status)
        }
        if down { throw URLError(.cannotConnectToHost) }
        let answer = url.path.contains("post_document") ? "\"\(UUID().uuidString)\""
            : #"{"count": 0, "next": null, "results": [{"id": 7, "name": "Steuer"}]}"#
        return (Data(answer.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }

    func setDown(_ value: Bool) { lock.withLock { isDown = value } }
}

@MainActor
final class ConnectionTests: XCTestCase {
    private var folder: URL!
    private var server: FakeServer!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("scanless-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        server = FakeServer()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func makeModel(token: String = "t") -> AppModel {
        let model = AppModel(store: PageStore(folder: folder), transport: server, retryDelays: [0.05])
        model.server = "http://paperless.lan"
        model.token = token
        return model
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition())
    }

    func testReconnectsOnItsOwn() async throws {
        server.setDown(true)
        let model = makeModel()
        await model.connect()
        guard case .failed(_, retrying: true) = model.connectionProblem else { return XCTFail("\(String(describing: model.connectionProblem))") }
        let before = server.hosts.count
        try await wait { server.hosts.count > before + 3 }
        XCTAssertFalse(model.isConnected)
        server.setDown(false)
        try await wait { model.isConnected }
        XCTAssertNil(model.connectionProblem)
        XCTAssertEqual(model.lookups.tags.map(\.name), ["Steuer"])
    }

    func testWrongTokenIsNotRepeated() async throws {
        server.status = 401
        let model = makeModel()
        await model.connect()
        guard case .failed(_, retrying: false) = model.connectionProblem else { return XCTFail() }
        let count = server.hosts.count
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(server.hosts.count, count)
    }

    func testMissingTokenAsksForSetup() async {
        let model = makeModel(token: "")
        await model.connect()
        XCTAssertEqual(model.connectionProblem, .setup)
        XCTAssertEqual(server.hosts, [])
    }

    /// Halb getippte Adressen in den Einstellungen dürfen den Token nicht bekommen.
    func testRetriesNeverUseUnsavedAddress() async throws {
        server.setDown(true)
        let model = makeModel()
        await model.connect()
        model.server = "http://falsch.example"
        model.reconnectIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(server.hosts.contains("falsch.example"))
        model.server = "http://paperless.lan"
        server.setDown(false)
        try await wait { model.isConnected }
    }

    func testDateIsSent() async throws {
        let model = makeModel()
        let page = ScanPage(fileName: "a.png", dpi: 300)
        let png = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 10, pixelsHigh: 10, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            .representation(using: .png, properties: [:])!
        try png.write(to: folder.appendingPathComponent("a.png"))
        model.change { batch in
            let id = batch.addDocument(pages: [page])
            batch.edit(id) { $0.created = "2026-12-27" }
        }
        await model.uploadAll()
        XCTAssertTrue(server.bodies.contains { $0.contains("name=\"created\"\r\n\r\n2026-12-27\r\n") })
    }

    func testUnreadableBatchIsKept() throws {
        let store = PageStore(folder: folder)
        let file = folder.appendingPathComponent("stapel.json")
        try Data("kaputt".utf8).write(to: file)
        XCTAssertThrowsError(try store.load()) { error in
            let backup = (error as? PageStore.UnreadableBatch)?.backup
            XCTAssertEqual(backup.flatMap { try? String(contentsOf: $0, encoding: .utf8) }, "kaputt")
        }
        try store.save(Batch(documents: [ScanDocument(title: "Neu")]))
        XCTAssertEqual(try store.load().documents.map(\.title), ["Neu"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }
}
