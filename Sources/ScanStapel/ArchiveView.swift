import AppKit
import PDFKit
import ScanCore
import SwiftUI

/// Suche in Paperless und das gerade gelesene Dokument.
@MainActor
final class ArchiveModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var results: [PaperlessDocument] = []
    @Published private(set) var count = 0
    @Published private(set) var isSearching = false
    @Published private(set) var searchError: String?

    @Published private(set) var document: PaperlessDocument?
    @Published private(set) var pdf: PDFDocument?
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?

    private var nextPage: Int?
    private var searchedTerm = ""

    func search(_ client: () throws -> PaperlessClient) async {
        isSearching = true
        defer { if !Task.isCancelled { isSearching = false } }
        let term = query
        do {
            let found = try await client().search(term)
            guard !Task.isCancelled else { return }
            results = found.results
            count = found.count
            nextPage = found.next == nil ? nil : 2
            searchedTerm = term
            searchError = nil
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            count = 0
            nextPage = nil
            searchError = error.localizedDescription
        }
    }

    /// Lädt weitere Treffer, sobald der letzte sichtbar wird.
    func loadMore(after document: PaperlessDocument, _ client: () throws -> PaperlessClient) async {
        guard document.id == results.last?.id, let page = nextPage else { return }
        nextPage = nil
        let term = searchedTerm
        guard let more = try? await client().search(term, page: page) else {
            if term == searchedTerm { nextPage = page }
            return
        }
        guard term == searchedTerm else { return }
        let known = Set(results.map(\.id))
        results += more.results.filter { !known.contains($0.id) }
        nextPage = more.next == nil ? nil : page + 1
    }

    /// Zeigt ein Dokument, ohne `version` in der neuesten Fassung.
    func load(_ id: Int?, version: Int?, _ client: () throws -> PaperlessClient) async {
        if document?.id != id { document = nil }
        pdf = nil
        loadError = nil
        guard let id else { return }
        isLoading = true
        defer { if !Task.isCancelled { isLoading = false } }
        do {
            let client = try client()
            async let details = client.document(id)
            async let file = client.download(id, version: version)
            let (loaded, data) = try await (details, file)
            guard !Task.isCancelled else { return }
            document = loaded
            pdf = PDFDocument(data: data) ?? Self.imageDocument(data)
            if pdf == nil { loadError = "Dieses Dateiformat kann Scanless nicht anzeigen." }
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    private static func imageDocument(_ data: Data) -> PDFDocument? {
        guard let image = NSImage(data: data), let page = PDFPage(image: image) else { return nil }
        let document = PDFDocument()
        document.insert(page, at: 0)
        return document
    }
}

/// Fenster „Paperless-Archiv“: links suchen, rechts lesen, auf Wunsch bearbeiten.
struct ArchiveView: View {
    @ObservedObject var model: AppModel
    @StateObject private var archive = ArchiveModel()
    @Environment(\.openWindow) private var openWindow
    @State private var selection: Int?
    /// nil = neueste Version.
    @State private var version: Int?
    @State private var reloads = 0
    @State private var isOpening = false
    @State private var editError: String?

    private struct SearchKey: Equatable { let query: String; let connected: Bool; let reloads: Int }
    private struct LoadKey: Equatable { let id: Int?; let version: Int?; let reloads: Int }

    var body: some View {
        NavigationSplitView {
            list.navigationSplitViewColumnWidth(min: 260, ideal: 340, max: 520)
        } detail: {
            reader
        }
        .searchable(text: $archive.query, placement: .sidebar, prompt: "Titel und Inhalt durchsuchen")
        .navigationTitle(archive.document?.title ?? "Paperless-Archiv")
        .navigationSubtitle(subtitle)
        .toolbar { toolbar }
        .task(id: SearchKey(query: archive.query, connected: model.isConnected, reloads: reloads)) {
            // Erst suchen, wenn kurz nicht getippt wurde.
            if !archive.query.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled, model.isConnected else { return }
            await archive.search(model.paperless)
        }
        .onChange(of: selection) { version = nil }
        .task(id: LoadKey(id: selection, version: version, reloads: reloads)) {
            await archive.load(selection, version: version, model.paperless)
        }
        .alert("Bearbeiten nicht möglich", isPresented: Binding(get: { editError != nil }, set: { if !$0 { editError = nil } })) {
            Button("OK") {}
        } message: {
            Text(editError ?? "")
        }
    }

    // MARK: Trefferliste

    private var list: some View {
        List(selection: $selection) {
            ForEach(archive.results) { document in
                ArchiveRow(model: model, document: document)
                    .tag(document.id)
                    .task { await archive.loadMore(after: document, model.paperless) }
            }
        }
        .overlay {
            if !model.isConnected {
                ContentUnavailableView("Nicht mit Paperless verbunden", systemImage: "network.slash",
                                       description: Text(model.connectionMessage ?? "Server und Token in den Einstellungen (⌘,) eintragen."))
            } else if let error = archive.searchError {
                ContentUnavailableView("Suche fehlgeschlagen", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if archive.results.isEmpty {
                if archive.isSearching {
                    ProgressView()
                } else {
                    ContentUnavailableView("Keine Dokumente gefunden", systemImage: "magnifyingglass")
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Text(archive.query.isEmpty ? "\(archive.count) Dokumente, neueste zuerst" : "\(archive.count) Treffer")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(.bar)
        }
    }

    // MARK: Lesen

    @ViewBuilder private var reader: some View {
        if let pdf = archive.pdf {
            PDFReader(document: pdf)
        } else if let error = archive.loadError {
            ContentUnavailableView("Dokument nicht geladen", systemImage: "exclamationmark.triangle", description: Text(error))
        } else if archive.isLoading {
            ProgressView()
        } else {
            ContentUnavailableView("Kein Dokument gewählt", systemImage: "doc.text",
                                   description: Text("Links ein Dokument anklicken, um es zu lesen."))
        }
    }

    private var subtitle: String {
        guard let document = archive.document else { return "" }
        let names = [
            model.lookups.correspondents.first { $0.id == document.correspondentID }?.name,
            model.lookups.documentTypes.first { $0.id == document.documentTypeID }?.name,
            ArchiveRow.date(document.created),
        ]
        return names.compactMap { $0 }.joined(separator: " · ")
    }

    /// Älteste zuerst, damit die Nummern stabil bleiben.
    private var versions: [PaperlessDocument.Version] {
        (archive.document?.versions ?? []).sorted { $0.id < $1.id }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if versions.count > 1 {
                Picker("Version", selection: $version) {
                    Text("Neueste Version").tag(Int?.none)
                    ForEach(Array(versions.enumerated()).reversed(), id: \.element.id) { index, item in
                        Text(versionName(item, number: index + 1)).tag(Int?.some(item.id))
                    }
                }
                .help("Frühere Versionen ansehen")
            }
            Button { reloads += 1 } label: { Label("Neu laden", systemImage: "arrow.clockwise") }
                .keyboardShortcut("r", modifiers: .command)
                .help("Suche und Dokument neu laden (⌘R)")
            Button { edit() } label: {
                if isOpening {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Bearbeiten", systemImage: "square.and.pencil").labelStyle(.titleAndIcon)
                }
            }
            .disabled(archive.document == nil || isOpening || version != nil)
            .help(editHelp)
        }
    }

    private var editHelp: String {
        if version != nil { return "Bearbeitet wird immer die neueste Version. Bitte zuerst dorthin wechseln." }
        return archive.document?.editObstacle
            ?? "Als Arbeitskopie in den Stapel holen. Gesendet wird sie als neue Version, das Original bleibt erhalten."
    }

    private func versionName(_ version: PaperlessDocument.Version, number: Int) -> String {
        if version.isRoot { return "Version \(number) (Original)" }
        let label = version.label ?? ""
        return label.isEmpty ? "Version \(number)" : "Version \(number) – \(label)"
    }

    private func edit() {
        guard let id = archive.document?.id else { return }
        isOpening = true
        Task {
            do {
                try await model.openForEditing(id)
                openWindow(id: "main")
            } catch {
                editError = error.localizedDescription
            }
            isOpening = false
        }
    }
}

struct ArchiveRow: View {
    @ObservedObject var model: AppModel
    let document: PaperlessDocument
    @State private var thumbnail: NSImage?

    private static let thumbnails = NSCache<NSString, NSImage>()

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFit()
                } else {
                    Image(systemName: "doc.text").font(.title).foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(document.title).font(.headline).lineLimit(2)
                Text(details).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        // Neue Version = neues Vorschaubild.
        .task(id: cacheKey) {
            if let hit = Self.thumbnails.object(forKey: cacheKey as NSString) {
                thumbnail = hit
            } else if let data = try? await model.paperless().thumbnail(document.id), let image = NSImage(data: data) {
                Self.thumbnails.setObject(image, forKey: cacheKey as NSString)
                thumbnail = image
            }
        }
    }

    private var cacheKey: String {
        "\(model.server)#\(document.id)#\(document.versions?.map(\.id).max() ?? 0)"
    }

    private var details: String {
        var parts = [Self.date(document.created),
                     model.lookups.correspondents.first { $0.id == document.correspondentID }?.name].compactMap { $0 }
        if let pages = document.pageCount { parts.append(pages == 1 ? "1 Seite" : "\(pages) Seiten") }
        if let versions = document.versions, versions.count > 1 { parts.append("\(versions.count) Versionen") }
        return parts.joined(separator: " · ")
    }

    /// „2026-12-27…“ → „27.12.2026“
    static func date(_ text: String?) -> String? {
        guard let parts = text?.prefix(10).split(separator: "-"), parts.count == 3 else { return nil }
        return "\(parts[2]).\(parts[1]).\(parts[0])"
    }
}

struct PDFReader: NSViewRepresentable {
    let document: PDFDocument

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard view.document !== document else { return }
        view.document = document
        view.autoScales = true
    }
}
