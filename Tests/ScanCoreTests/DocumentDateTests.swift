import Foundation
import XCTest
@testable import ScanCore

final class DocumentDateTests: XCTestCase {
    private let today = DocumentDate.date("2026-12-28")!

    func testParse() {
        let good = ["27.12.2026": "2026-12-27", " 1.2.26 ": "2026-02-01", "27122026": "2026-12-27", "271226": "2026-12-27",
                    "2026-12-27": "2026-12-27", "27/12/2026": "2026-12-27", "29.2.2024": "2024-02-29",
                    "3.4.98": "1998-04-03", "28.12.": "2026-12-28", "29.12.": "2025-12-29", "1.1": "2026-01-01"]
        for (text, iso) in good { XCTAssertEqual(DocumentDate.parse(text, today: today), iso, text) }
        for text in ["", "27", "27.", "31.2.2026", "29.2.2026", "27.13.2026", "27.12.202", "27.12.0026", "heute", "1.2.3.4", "2712", "12-27-2026"] {
            XCTAssertNil(DocumentDate.parse(text, today: today), text)
        }
    }

    func testDisplayAndCalendar() {
        XCTAssertEqual(DocumentDate.display("2026-12-27T00:00:00+01:00"), "27.12.2026")
        XCTAssertNil(DocumentDate.display(nil))
        for iso in ["2026-03-29", "2026-10-25", "2024-02-29"] { XCTAssertEqual(DocumentDate.iso(DocumentDate.date(iso)!), iso) }
    }

    func testDateTravelsWithDocument() throws {
        var b = Batch(documents: [ScanDocument(), ScanDocument(created: "2026-12-27")])
        b.mergeWithPrevious(b.documents[1].id)
        XCTAssertEqual(b.documents.map(\.created), ["2026-12-27"])
        XCTAssertEqual(try JSONDecoder().decode(Batch.self, from: JSONEncoder().encode(b)), b)
    }

    func testUnencryptedServers() {
        for server in ["http://paperless.fritz.box:8000", "http://192.168.1.5:8000", "http://paperless"] {
            XCTAssertTrue(PaperlessClient.isUnencrypted(server), server)
        }
        for server in ["https://paperless.example.de", "paperless.example.de", "localhost:8000", "http://127.0.0.1", "http://[::1]:8000", ""] {
            XCTAssertFalse(PaperlessClient.isUnencrypted(server), server)
        }
    }

    func testEnglishFollowsTheRegion() {
        let american = DocumentDate.Style(language: "en", region: Locale(identifier: "en_US"))
        let british = DocumentDate.Style(language: "en", region: Locale(identifier: "en_GB"))
        XCTAssertEqual(american, .monthFirst)
        XCTAssertEqual(british, .dayFirst)
        XCTAssertEqual(DocumentDate.Style(language: "en", region: Locale(identifier: "en_DE")), .dayFirst)
        XCTAssertEqual(DocumentDate.Style(language: "pl", region: Locale(identifier: "pl_US")), .dots)

        XCTAssertEqual(DocumentDate.display("2026-12-27", style: american), "12/27/2026")
        XCTAssertEqual(DocumentDate.display("2026-12-27", style: british), "27/12/2026")
        for text in ["3/4/2026", "3/4", "03042026", "4.3.2026", "2026-03-04"] {
            XCTAssertEqual(DocumentDate.parse(text, today: today, style: american), "2026-03-04", text)
        }
        XCTAssertEqual(DocumentDate.parse("3/4/2026", today: today, style: british), "2026-04-03")
        for iso in ["2026-03-04", "2024-02-29"] {
            for style in [american, british, .dots] {
                XCTAssertEqual(DocumentDate.parse(DocumentDate.display(iso, style: style)!, today: today, style: style), iso)
            }
        }
    }

    func testStampsUnderstandPlaceholdersOfEveryLanguage() {
        let day = DocumentDate.date("2026-12-27")!
        for text in ["{datum} {jahr} {dokumenttyp}", "{date} {year} {documenttype}", "{data} {rok} {typdokumentu}"] {
            XCTAssertEqual(StampText.resolve(text, date: day, documentType: "X", style: .monthFirst), "12/27/2026 2026 X")
        }
    }
}
