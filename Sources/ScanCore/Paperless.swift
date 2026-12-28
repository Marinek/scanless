import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Korrespondent, Dokumenttyp, Speicherpfad oder Tag.
public struct NamedItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public init(id: Int, name: String) { self.id = id; self.name = name }
}

public struct Lookups: Equatable, Sendable {
    public var correspondents: [NamedItem] = []
    public var documentTypes: [NamedItem] = []
    public var storagePaths: [NamedItem] = []
    public var tags: [NamedItem] = []
    public init() {}
}

/// Listen, in denen die App neue Einträge anlegen kann. Speicherpfade gehören
/// nicht dazu: Sie brauchen in Paperless zusätzlich eine Pfadvorlage.
public enum CreatableLookup: String, Sendable {
    case correspondents, documentTypes = "document_types", tags
}

extension Lookups {
    public subscript(_ kind: CreatableLookup) -> [NamedItem] {
        get {
            switch kind {
            case .correspondents: return correspondents
            case .documentTypes: return documentTypes
            case .tags: return tags
            }
        }
        set {
            let sorted = newValue.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            switch kind {
            case .correspondents: correspondents = sorted
            case .documentTypes: documentTypes = sorted
            case .tags: tags = sorted
            }
        }
    }
}

extension Array where Element == NamedItem {
    /// Eintrag mit genau diesem Namen; Groß-/Kleinschreibung ist egal.
    public func named(_ name: String) -> NamedItem? {
        first { $0.name.compare(name, options: .caseInsensitive) == .orderedSame }
    }
}

/// Ein Dokument in Paperless, wie es Suche und Einzelabruf liefern.
public struct PaperlessDocument: Identifiable, Decodable, Equatable, Sendable {
    public struct Version: Identifiable, Decodable, Equatable, Sendable {
        public let id: Int
        public let added: String?
        public let label: String?
        public let isRoot: Bool
        enum CodingKeys: String, CodingKey { case id, added, label = "version_label", isRoot = "is_root" }
    }

    public let id: Int
    public let title: String
    /// Datum als „2026-12-27“, bei älteren Servern mit Uhrzeit dahinter.
    public let created: String?
    public let correspondentID: Int?
    public let documentTypeID: Int?
    public let storagePathID: Int?
    public let tagIDs: [Int]
    public let archiveSerialNumber: Int?
    public let pageCount: Int?
    /// nil, wenn der Server noch keine Versionen kennt (vor Paperless 3).
    public let versions: [Version]?
    let userCanChange: Bool?

    enum CodingKeys: String, CodingKey {
        case id, title, created, correspondentID = "correspondent", documentTypeID = "document_type"
        case storagePathID = "storage_path", tagIDs = "tags", archiveSerialNumber = "archive_serial_number"
        case pageCount = "page_count", versions, userCanChange = "user_can_change"
    }

    /// Warum sich keine neue Version anlegen lässt; nil = es geht.
    public var editObstacle: String? {
        if versions == nil { return String(localized: "Dein Paperless kennt noch keine Dokumentversionen. Dafür ist Paperless-ngx 3 nötig.") }
        if userCanChange == false { return String(localized: "Dein Paperless-Benutzer darf dieses Dokument nicht ändern.") }
        return nil
    }
}

public struct DocumentResults: Decodable, Sendable {
    public let count: Int
    public let next: String?
    public let results: [PaperlessDocument]
}

public struct UploadRequest: Sendable {
    public var pdf: Data
    public var fileName: String
    public var title: String?
    /// Dokumentdatum als „2026-12-27“; nil = Paperless liest es selbst aus dem Text.
    public var created: String?
    public var correspondentID: Int?
    public var documentTypeID: Int?
    public var storagePathID: Int?
    public var tagIDs: [Int]
    public var archiveSerialNumber: Int?

    public init(pdf: Data, fileName: String, title: String? = nil, created: String? = nil,
                correspondentID: Int? = nil, documentTypeID: Int? = nil, storagePathID: Int? = nil, tagIDs: [Int] = [],
                archiveSerialNumber: Int? = nil) {
        self.archiveSerialNumber = archiveSerialNumber
        self.pdf = pdf
        self.fileName = fileName
        self.title = title
        self.created = created
        self.correspondentID = correspondentID
        self.documentTypeID = documentTypeID
        self.storagePathID = storagePathID
        self.tagIDs = tagIDs
    }
}

public enum TaskStatus: Equatable, Sendable {
    case running
    case success(note: String?)
    case failure(String)
    /// Der Token darf keine Aufgaben lesen. Der Upload selbst war erfolgreich.
    case notVisible
}

public enum PaperlessError: LocalizedError, Equatable {
    case invalidURL
    case redirected(String)
    case unauthorized
    case forbidden
    case http(Int, String)
    case unexpectedAnswer

    /// Hilft Abwarten? Nicht, wenn erst jemand Adresse, Token oder Rechte ändern muss.
    public var mayPass: Bool {
        switch self {
        case .invalidURL, .redirected, .unauthorized, .forbidden: return false
        case .http, .unexpectedAnswer: return true
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "Die Server-Adresse ist ungültig. Beispiel: https://paperless.example.de")
        case .redirected(let target):
            return String(localized: "Der Server leitet weiter nach \(target). Bitte die richtige Adresse direkt eintragen.")
        case .unauthorized:
            return String(localized: "Paperless lehnt den API-Token ab.")
        case .forbidden:
            return String(localized: "Dem Paperless-Benutzer fehlt die Berechtigung dafür.")
        case .http(let code, let text):
            return String(localized: "Paperless meldet Fehler \(code)") + (text.isEmpty ? "." : ": \(text)")
        case .unexpectedAnswer:
            return String(localized: "Unerwartete Antwort. Läuft unter dieser Adresse wirklich Paperless-ngx?")
        }
    }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// URLSession ohne automatische Weiterleitungen: Sonst würde aus dem POST ein
/// GET, und der Token könnte bei einem anderen Server landen.
public final class URLSessionTransport: NSObject, HTTPTransport, URLSessionTaskDelegate, @unchecked Sendable {
    private var session: URLSession!

    public override init() {
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.httpShouldSetCookies = false
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await withCheckedThrowingContinuation { continuation in
            session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let http = response as? HTTPURLResponse {
                    continuation.resume(returning: (data ?? Data(), http))
                } else {
                    continuation.resume(throwing: PaperlessError.unexpectedAnswer)
                }
            }.resume()
        }
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask,
                           willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest,
                           completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct PaperlessClient: Sendable {
    public let baseURL: URL
    private let token: String
    private let transport: HTTPTransport

    public init(server: String, token: String, transport: HTTPTransport = URLSessionTransport()) throws {
        guard let url = Self.normalize(server) else { throw PaperlessError.invalidURL }
        self.baseURL = url
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.transport = transport
    }

    /// Akzeptiert auch Adressen, die aus dem Browser kopiert wurden.
    public static func normalize(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            // Lokales Docker spricht in aller Regel nur http.
            let local = ["localhost", "127.0.0.1"].contains { text.lowercased().hasPrefix($0) }
            text = (local ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host, !host.isEmpty else { return nil }
        parts.query = nil
        parts.fragment = nil
        var path = parts.path
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/api", "/dashboard"] where path.hasSuffix(suffix) { path.removeLast(suffix.count) }
        parts.path = path
        return parts.url
    }

    /// Geht der Token unverschlüsselt durchs Netz? Auf demselben Mac verlässt er ihn nicht.
    public static func isUnencrypted(_ server: String) -> Bool {
        guard let url = normalize(server), url.scheme?.lowercased() == "http", let host = url.host else { return false }
        return !(["localhost", "::1", "[::1]"].contains(host.lowercased()) || host.hasPrefix("127."))
    }

    // MARK: Endpunkte

    public func loadLookups() async throws -> Lookups {
        var result = Lookups()
        result.correspondents = try await list("correspondents")
        result.documentTypes = try await list("document_types")
        result.tags = try await list("tags")
        // Speicherpfade haben in Paperless ein eigenes Recht. Fehlt es, bleibt nur
        // dieses Feld leer, der Rest funktioniert weiter.
        do {
            result.storagePaths = try await list("storage_paths")
        } catch PaperlessError.forbidden {
        } catch PaperlessError.http(404, _) {}
        return result
    }

    /// Legt einen Eintrag an. Gibt es ihn auf dem Server schon (etwa inzwischen im
    /// Browser angelegt), wird der vorhandene geliefert.
    public func create(_ kind: CreatableLookup, name: String) async throws -> NamedItem {
        let body = try JSONSerialization.data(withJSONObject: ["name": name])
        do {
            let data = try await call("api/\(kind.rawValue)/", method: "POST", body: body,
                                      contentType: "application/json")
            guard let item = try? JSONDecoder().decode(NamedItem.self, from: data) else {
                throw PaperlessError.unexpectedAnswer
            }
            return item
        } catch PaperlessError.http(400, let text) {
            if let existing = try? await list(kind.rawValue).named(name) { return existing }
            throw PaperlessError.http(400, text)
        }
    }

    /// Lädt ein PDF hoch und liefert die Task-ID der Verarbeitung.
    public func upload(_ upload: UploadRequest) async throws -> String {
        var form = MultipartForm()
        if let title = upload.title, !title.isEmpty { form.add("title", title) }
        if let created = upload.created { form.add("created", created) }
        if let id = upload.correspondentID { form.add("correspondent", String(id)) }
        if let id = upload.documentTypeID { form.add("document_type", String(id)) }
        if let id = upload.storagePathID { form.add("storage_path", String(id)) }
        for id in upload.tagIDs { form.add("tags", String(id)) }
        if let asn = upload.archiveSerialNumber { form.add("archive_serial_number", String(asn)) }
        form.addFile("document", fileName: upload.fileName, mimeType: "application/pdf", data: upload.pdf)

        return try taskID(try await call("api/documents/post_document/", method: "POST",
                                         body: form.finish(), contentType: form.contentType))
    }

    // MARK: Archiv
    // Dokumente in Paperless werden nur gelesen. Der einzige schreibende Aufruf
    // für ein vorhandenes Dokument ist `uploadVersion`; er hängt eine Datei an.

    /// Sucht in Titel und Inhalt. Ohne Begriff kommen die zuletzt hinzugefügten.
    public func search(_ text: String, page: Int = 1) async throws -> DocumentResults {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = try await search(term, parameter: "text", page: page)
        // Vor Paperless 3 heißt der Parameter anders; „text“ würde dort ignoriert.
        if !term.isEmpty, let first = results.results.first, first.versions == nil {
            return try await search(term, parameter: "title_content", page: page)
        }
        return results
    }

    private func search(_ term: String, parameter: String, page: Int) async throws -> DocumentResults {
        var query = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "page_size", value: "50"),
            URLQueryItem(name: "truncate_content", value: "true"),
        ]
        query.append(term.isEmpty ? URLQueryItem(name: "ordering", value: "-added") : URLQueryItem(name: parameter, value: term))
        return try decode(try await call("api/documents/", query: query))
    }

    public func document(_ id: Int) async throws -> PaperlessDocument {
        try decode(try await call("api/documents/\(id)/"))
    }

    /// Datei eines Dokuments, ohne `version` die neueste. `original` liefert die
    /// hochgeladene Datei statt der von Paperless aufbereiteten.
    public func download(_ id: Int, version: Int? = nil, original: Bool = false) async throws -> Data {
        var query: [URLQueryItem] = []
        if let version { query.append(URLQueryItem(name: "version", value: String(version))) }
        if original { query.append(URLQueryItem(name: "original", value: "true")) }
        return try await call("api/documents/\(id)/download/", query: query)
    }

    public func thumbnail(_ id: Int) async throws -> Data {
        try await call("api/documents/\(id)/thumb/")
    }

    /// Hängt ein PDF als neue Version an ein Dokument an. Alle bisherigen
    /// Versionen bleiben in Paperless erhalten. Liefert die Task-ID.
    public func uploadVersion(of id: Int, pdf: Data, fileName: String, label: String) async throws -> String {
        var form = MultipartForm()
        form.add("version_label", String(label.prefix(64)))
        form.addFile("document", fileName: fileName, mimeType: "application/pdf", data: pdf)
        return try taskID(try await call("api/documents/\(id)/update_version/", method: "POST",
                                         body: form.finish(), contentType: form.contentType))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) } catch { throw PaperlessError.unexpectedAnswer }
    }

    private func taskID(_ data: Data) throws -> String {
        let answer = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\" \r\n"))
        guard UUID(uuidString: answer) != nil else { throw PaperlessError.unexpectedAnswer }
        return answer
    }

    /// Nächste freie Archivnummer laut Paperless. `next_asn` übersieht Dokumente
    /// im Papierkorb, deren Nummern lehnt Paperless beim Verarbeiten aber als
    /// „already exists“ ab. Deshalb zählt der Papierkorb hier mit.
    public func nextASN() async throws -> Int {
        let data = try await call("api/documents/next_asn/")
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Int(text) else { throw PaperlessError.unexpectedAnswer }
        let trashed = await trashedASNs()
        return max(number, (trashed.max() ?? 0) + 1)
    }

    /// Ist die Archivnummer in Paperless schon vergeben, auch im Papierkorb?
    public func isASNTaken(_ number: Int) async throws -> Bool {
        let data = try await call("api/documents/", query: [
            URLQueryItem(name: "archive_serial_number", value: String(number)),
            URLQueryItem(name: "page_size", value: "1"),
        ])
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let count = json?["count"] as? Int, count > 0 { return true }
        return await trashedASNs().contains(number)
    }

    /// Archivnummern der Dokumente im Papierkorb. Ältere Server ohne
    /// Papierkorb oder fehlende Rechte ergeben eine leere Menge.
    public func trashedASNs() async -> Set<Int> {
        var numbers: Set<Int> = []
        var page = 1
        while page <= 100 {
            guard let data = try? await call("api/trash/", query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "page_size", value: "250"),
            ]),
                let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let results = json["results"] as? [[String: Any]] else { break }
            for item in results {
                if let asn = item["archive_serial_number"] as? Int { numbers.insert(asn) }
            }
            if json["next"] is NSNull || json["next"] == nil || results.isEmpty { break }
            page += 1
        }
        return numbers
    }

    public func status(taskID: String) async throws -> TaskStatus {
        let data: Data
        do {
            data = try await call("api/tasks/", query: [URLQueryItem(name: "task_id", value: taskID)])
        } catch PaperlessError.forbidden {
            return .notVisible
        }
        return try Self.parseStatus(data)
    }

    /// Versteht die alte Form (Liste, "SUCCESS") und die neue ab API-Version 10
    /// (Seiten mit "results", "success").
    static func parseStatus(_ data: Data) throws -> TaskStatus {
        let json = try? JSONSerialization.jsonObject(with: data)
        let list = (json as? [[String: Any]]) ?? ((json as? [String: Any])?["results"] as? [[String: Any]])
        guard let list else { throw PaperlessError.unexpectedAnswer }
        guard let task = list.first else { return .running } // noch nicht angelegt
        let details = task["result_data"] as? [String: Any]
        let text = (task["result"] as? String)
            ?? (details?["error_message"] as? String)
            ?? (details?["reason"] as? String)
        switch (task["status"] as? String)?.lowercased() {
        case "success": return .success(note: text)
        case "failure", "revoked": return .failure(text ?? String(localized: "Paperless konnte das Dokument nicht verarbeiten."))
        default: return .running
        }
    }

    private struct ListPage: Decodable {
        let next: String?
        let results: [NamedItem]
    }

    private func list(_ endpoint: String) async throws -> [NamedItem] {
        var items: [NamedItem] = []
        var page = 1
        while true {
            let data = try await call("api/\(endpoint)/", query: [
                URLQueryItem(name: "page", value: String(page)),
                URLQueryItem(name: "page_size", value: "250"),
            ])
            guard let part = try? JSONDecoder().decode(ListPage.self, from: data) else {
                throw PaperlessError.unexpectedAnswer
            }
            items += part.results
            if part.next == nil || part.results.isEmpty { break }
            page += 1
        }
        return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: HTTP

    private func call(_ path: String, query: [URLQueryItem] = [], method: String = "GET",
                      body: Data? = nil, contentType: String? = nil) async throws -> Data {
        // Version 9 kennen aktuelle Server. Ältere antworten darauf mit 406,
        // dann ohne Versionsangabe noch einmal.
        do {
            return try await send(path, query, method, body, contentType, accept: "application/json; version=9")
        } catch PaperlessError.http(406, _) {
            return try await send(path, query, method, body, contentType, accept: "application/json")
        }
    }

    private func send(_ path: String, _ query: [URLQueryItem], _ method: String, _ body: Data?,
                      _ contentType: String?, accept: String) async throws -> Data {
        // Ohne den Schrägstrich am Ende würde Django weiterleiten.
        guard var parts = URLComponents(string: baseURL.absoluteString + "/" + path) else {
            throw PaperlessError.invalidURL
        }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw PaperlessError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }

        let (data, response) = try await transport.send(request)
        switch response.statusCode {
        case 200..<300:
            return data
        case 300..<400:
            throw PaperlessError.redirected(response.value(forHTTPHeaderField: "Location") ?? String(localized: "eine andere Adresse"))
        case 401:
            throw PaperlessError.unauthorized
        case 403:
            throw PaperlessError.forbidden
        default:
            // HTML-Fehlerseiten helfen niemandem, JSON-Meldungen schon.
            let text = String(decoding: data.prefix(300), as: UTF8.self)
            throw PaperlessError.http(response.statusCode, text.hasPrefix("<") ? "" : text)
        }
    }
}

/// multipart/form-data nach RFC 7578.
struct MultipartForm {
    let boundary = "ScanStapel-" + UUID().uuidString
    private var body = Data()

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(_ name: String, _ value: String) {
        write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }

    mutating func addFile(_ name: String, fileName: String, mimeType: String, data: Data) {
        let safe = fileName.replacingOccurrences(of: "\"", with: "%22")
            .replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"\(safe)\"\r\n")
        write("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        write("\r\n")
    }

    func finish() -> Data { body + Data("--\(boundary)--\r\n".utf8) }

    private mutating func write(_ text: String) { body.append(Data(text.utf8)) }
}

public enum FileNaming {
    /// Dateiname aus Titel oder, falls leer, aus dem Zeitpunkt.
    public static func pdfName(title: String, date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let clean = title.components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return String(clean.prefix(120)) + ".pdf" }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Scan \(format.string(from: date)).pdf"
    }
}
