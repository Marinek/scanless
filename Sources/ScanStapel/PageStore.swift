import AppKit
import ImageIO
import PDFKit
import ScanCore
import UniformTypeIdentifiers

/// Bewahrt Seitenbilder und den Stapel auf der Platte auf, damit bei einem
/// Absturz oder Neustart nichts verloren geht.
struct PageStore {
    let folder: URL
    private var batchFile: URL { folder.appendingPathComponent("stapel.json") }
    private var trashFile: URL { folder.appendingPathComponent("geloescht.json") }

    init(folder: URL) { self.folder = folder }

    init() throws {
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        folder = support.appendingPathComponent("ScanStapel", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func url(_ page: ScanPage) -> URL { folder.appendingPathComponent(page.fileName) }

    func importScan(_ source: URL, dpi: Int) throws -> ScanPage {
        let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension
        let page = ScanPage(fileName: UUID().uuidString + "." + ext, dpi: Double(dpi))
        try FileManager.default.moveItem(at: source, to: url(page))
        return page
    }

    /// Übernimmt eine Datei aus dem Finder als Seiten. PDFs werden Seite für
    /// Seite zu Bildern (Paperless erkennt den Text ohnehin neu), Fotos werden
    /// gemäß EXIF gedreht. Läuft synchron; aus einem Hintergrund-Task aufrufen.
    func importFile(_ source: URL) throws -> [ScanPage] {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let isPDF = UTType(filenameExtension: source.pathExtension)?.conforms(to: .pdf) ?? false
        if isPDF, let pdf = CGPDFDocument(source as CFURL) {
            guard pdf.numberOfPages > 0 else { throw ImportError.empty(source.lastPathComponent) }
            return try (1...pdf.numberOfPages).compactMap { number in
                try autoreleasepool { () -> ScanPage? in
                    guard let page = pdf.page(at: number) else { return nil }
                    return try store(render(page, dpi: Self.pdfDPI), dpi: Double(Self.pdfDPI))
                }
            }
        }

        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil) else {
            throw ImportError.unsupported(source.lastPathComponent)
        }
        return [try importImage(imageSource, name: source.lastPathComponent)]
    }

    /// Übernimmt ein Foto oder einen Dokumentscan vom iPhone. Die Seitengröße
    /// solcher PDFs sagt nichts über das Papier aus, deshalb passen die Seiten
    /// wie Fotos auf A4. Läuft synchron; aus einem Hintergrund-Task aufrufen.
    func importCapture(_ data: Data) throws -> [ScanPage] {
        let name = String(localized: "Aufnahme")
        guard data.prefix(1024).range(of: Data("%PDF".utf8)) != nil else {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw ImportError.unsupported(name) }
            return [try importImage(source, name: name)]
        }
        guard let pdf = PDFDocument(data: data) else { throw ImportError.unsupported(name) }
        guard pdf.pageCount > 0 else { throw ImportError.empty(name) }
        var pages: [ScanPage] = []
        do {
            for index in 0..<pdf.pageCount {
                try autoreleasepool {
                    guard let page = pdf.page(at: index) else { throw ImportError.cannotRender }
                    let size = PDFBuilder.visibleSize(page)
                    // Lange Seite wie A4 bei 300 dpi, egal wie groß die PDF-Seite angelegt ist.
                    let dpi = max(Int(3508 * 72 / max(size.width, size.height, 1)), 1)
                    let image = try render(page, dpi: dpi)
                    pages.append(try store(image, dpi: Self.dpiFittingA4(image)))
                }
            }
        } catch {
            delete(Set(pages.map(\.fileName)))
            throw error
        }
        return pages
    }

    /// Dreht das Bild gemäß EXIF und legt es als Seite ab.
    private func importImage(_ imageSource: CGImageSource, name: String) throws -> ScanPage {
        guard let size = Self.pixelSize(imageSource) else { throw ImportError.unsupported(name) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            throw ImportError.unsupported(name)
        }
        return try store(Self.onWhite(image), dpi: Self.dpiFittingA4(image))
    }

    /// Durchsichtige Bilder (etwa Skizzen vom iPhone) bekämen als JPEG einen schwarzen Grund.
    private static func onWhite(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let box = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(box)
        context.draw(image, in: box)
        return context.makeImage() ?? image
    }

    /// PDF oder einzelnes Bild? Mehrseitige TIFFs nicht: Beim Bildimport gingen Seiten verloren.
    static func canImport(_ data: Data) -> Bool {
        if data.prefix(1024).range(of: Data("%PDF".utf8)) != nil { return true }
        return CGImageSourceCreateWithData(data as CFData, nil).map { CGImageSourceGetCount($0) == 1 } ?? false
    }

    /// Übernimmt eine Datei aus Paperless als Arbeitskopie. PDF-Seiten bleiben
    /// erhalten, das Bild dient nur der Anzeige. Läuft synchron.
    func importOriginal(_ data: Data, name: String) throws -> [ScanPage] {
        guard data.prefix(1024).range(of: Data("%PDF".utf8)) != nil else {
            // Kein PDF, etwa ein Foto: über den normalen Bildimport.
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            try data.write(to: file)
            return try importFile(file)
        }
        guard let pdf = PDFDocument(data: data) else { throw ImportError.unsupported(name) }
        guard !pdf.isEncrypted else { throw ImportError.protected(name) }
        guard pdf.pageCount > 0 else { throw ImportError.empty(name) }
        let fileName = UUID().uuidString + ".pdf"
        let file = folder.appendingPathComponent(fileName)
        try data.write(to: file)
        var pages: [ScanPage] = []
        do {
            for index in 0..<pdf.pageCount {
                try autoreleasepool {
                    guard let page = pdf.page(at: index) else { throw ImportError.cannotRender }
                    var scan = try store(render(page, dpi: Self.pdfDPI), dpi: Double(Self.pdfDPI))
                    scan.source = PDFSource(fileName: fileName, index: index)
                    pages.append(scan)
                }
            }
        } catch {
            delete(Set(pages.map(\.fileName) + [fileName]))
            throw error
        }
        return pages
    }

    /// Wie `render(_: CGPDFPage)`, aber mit Anmerkungen und Formularinhalten.
    private func render(_ page: PDFPage, dpi: Int) throws -> CGImage {
        let points = PDFBuilder.visibleSize(page)
        let scale = CGFloat(dpi) / 72
        let width = Int((points.width * scale).rounded()), height = Int((points.height * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImportError.cannotRender
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        guard let image = context.makeImage() else { throw ImportError.cannotRender }
        return image
    }

    private static let pdfDPI = 200

    /// Bilder haben oft keine sinnvolle Auflösung (Fotos: 72 dpi). Damit das
    /// PDF eine normale Papiergröße bekommt, passt die Seite auf A4.
    private static func dpiFittingA4(_ image: CGImage) -> Double {
        let long = Double(max(image.width, image.height)), short = Double(min(image.width, image.height))
        return max(long / 11.69, short / 8.27, 72)
    }

    private static func pixelSize(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    /// Zeichnet eine PDF-Seite (inklusive ihrer Drehung) auf weißen Grund.
    private func render(_ page: CGPDFPage, dpi: Int) throws -> CGImage {
        let box = page.getBoxRect(.cropBox)
        let turned = page.rotationAngle % 180 != 0
        let points = turned ? CGSize(width: box.height, height: box.width) : box.size
        let scale = CGFloat(dpi) / 72
        let width = Int((points.width * scale).rounded()), height = Int((points.height * scale).rounded())
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImportError.cannotRender
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: points),
                                                     rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw ImportError.cannotRender }
        return image
    }

    private func store(_ image: CGImage, dpi: Double) throws -> ScanPage {
        let page = ScanPage(fileName: UUID().uuidString + ".jpg", dpi: dpi)
        guard let destination = CGImageDestinationCreateWithURL(url(page) as CFURL, "public.jpeg" as CFString, 1, nil)
        else { throw ImportError.cannotRender }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.cannotRender }
        return page
    }

    enum ImportError: LocalizedError {
        case unsupported(String), empty(String), protected(String), cannotRender

        var errorDescription: String? {
            switch self {
            case .unsupported(let name): return String(localized: "„\(name)“ ist weder PDF noch Bild.")
            case .protected(let name): return String(localized: "„\(name)“ ist geschützt und lässt sich nicht bearbeiten.")
            case .empty(let name): return String(localized: "„\(name)“ enthält keine Seiten.")
            case .cannotRender: return String(localized: "Die Seite konnte nicht übernommen werden.")
            }
        }
    }

    struct UnreadableBatch: LocalizedError {
        let backup: URL
        var errorDescription: String? {
            String(localized: "Er liegt jetzt als „\(backup.lastPathComponent)“ im Ordner \((backup.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath), die Seitenbilder sind dort noch vorhanden. Scanless beginnt einen neuen Stapel.")
        }
    }

    func load() throws -> Batch {
        guard FileManager.default.fileExists(atPath: batchFile.path) else { return Batch() }
        var batch: Batch
        do {
            batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: batchFile))
        } catch {
            // Beiseitelegen, sonst überschriebe die nächste Änderung den alten Stapel.
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let backup = folder.appendingPathComponent("stapel beschädigt \(format.string(from: Date())).json")
            try FileManager.default.moveItem(at: batchFile, to: backup)
            throw UnreadableBatch(backup: backup)
        }
        batch.restore { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        return batch
    }

    func save(_ batch: Batch) throws {
        try JSONEncoder().encode(batch).write(to: batchFile, options: .atomic)
    }

    /// Merkt sich gelöschte Bilder, die nur noch fürs Widerrufen da sind. Nach
    /// einem Absturz räumt `emptyTrash` sie beim nächsten Start weg.
    func saveTrash(_ fileNames: Set<String>) {
        if fileNames.isEmpty {
            try? FileManager.default.removeItem(at: trashFile)
        } else {
            try? JSONEncoder().encode(fileNames.sorted()).write(to: trashFile, options: .atomic)
        }
    }

    func emptyTrash(keeping used: Set<String>) {
        guard let data = try? Data(contentsOf: trashFile),
              let names = try? JSONDecoder().decode(Set<String>.self, from: data) else { return }
        delete(names.subtracting(used))
        saveTrash([])
    }

    func delete(_ fileNames: Set<String>) {
        for name in fileNames { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}

enum PDFBuilderError: LocalizedError {
    case unreadablePage(Int)
    case cannotCreate

    var errorDescription: String? {
        switch self {
        case .unreadablePage(let number): return String(localized: "Seite \(number) lässt sich nicht lesen.")
        case .cannotCreate: return String(localized: "Das PDF konnte nicht erzeugt werden.")
        }
    }
}

enum PDFBuilder {
    /// PDF aus den Seiten eines Dokuments. Seiten aus Paperless werden
    /// unverändert übernommen, nur gescannte entstehen aus Bildern.
    static func build(pages: [ScanPage], in store: PageStore) throws -> Data {
        guard pages.contains(where: { $0.source != nil }) else {
            return try build(pages: pages.map { (url: store.url($0), page: $0) })
        }
        let result = PDFDocument()
        // Die Quellen müssen leben, bis das neue PDF geschrieben ist.
        var sources: [String: PDFDocument] = [:]
        var parts: [PDFDocument] = []
        for (number, page) in pages.enumerated() {
            let new: PDFPage?
            if let source = page.source {
                if sources[source.fileName] == nil {
                    sources[source.fileName] = PDFDocument(url: store.folder.appendingPathComponent(source.fileName))
                }
                guard let copy = sources[source.fileName]?.page(at: source.index)?.copy() as? PDFPage else {
                    throw PDFBuilderError.unreadablePage(number + 1)
                }
                copy.rotation = (copy.rotation + page.rotation) % 360
                if page.stamps.isEmpty {
                    new = copy
                } else {
                    let part = PDFDocument(data: try stamped(copy, page.stamps))
                    part.map { parts.append($0) }
                    new = part?.page(at: 0)
                }
            } else {
                let part = PDFDocument(data: try build(pages: [(url: store.url(page), page: page)]))
                part.map { parts.append($0) }
                new = part?.page(at: 0)
            }
            guard let new else { throw PDFBuilderError.unreadablePage(number + 1) }
            result.insert(new, at: number)
        }
        let data = withExtendedLifetime((sources, parts)) { result.dataRepresentation() }
        // Lieber gar nicht senden als eine Version, der Seiten fehlen.
        guard let data, PDFDocument(data: data)?.pageCount == pages.count else { throw PDFBuilderError.cannotCreate }
        return data
    }

    /// Größe der Seite in Punkt, so wie sie zu sehen ist.
    static func visibleSize(_ page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 != 0 ? CGSize(width: box.height, height: box.width) : box.size
    }

    /// Zeichnet die Seite samt Text in ein neues PDF und legt die Stempel darüber.
    private static func stamped(_ page: PDFPage, _ stamps: [PlacedStamp]) throws -> Data {
        let output = NSMutableData()
        let size = visibleSize(page)
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw PDFBuilderError.cannotCreate }
        context.beginPage(mediaBox: &box)
        context.saveGState()
        page.draw(with: .cropBox, to: context)
        context.restoreGState()
        drawStamps(stamps, in: context, pageWidth: size.width, pageHeight: size.height)
        context.endPage()
        context.closePDF()
        return output as Data
    }

    static func build(pages: [(url: URL, page: ScanPage)]) throws -> Data {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw PDFBuilderError.cannotCreate }

        for (index, entry) in pages.enumerated() {
            try autoreleasepool {
                guard let image = loadImage(entry.url) else { throw PDFBuilderError.unreadablePage(index + 1) }
                let layout = PageLayout(pixelWidth: image.width, pixelHeight: image.height,
                                        dpi: entry.page.dpi, rotation: entry.page.rotation)
                var box = CGRect(x: 0, y: 0, width: layout.pageWidth, height: layout.pageHeight)
                context.beginPage(mediaBox: &box)
                context.saveGState()
                context.translateBy(x: layout.tx, y: layout.ty)
                context.rotate(by: layout.radians)
                context.draw(image, in: CGRect(x: 0, y: 0, width: layout.imageWidth, height: layout.imageHeight))
                context.restoreGState()
                drawStamps(entry.page.stamps, in: context, pageWidth: layout.pageWidth, pageHeight: layout.pageHeight)
                context.endPage()
            }
        }
        context.closePDF()
        return output as Data
    }

    /// Stempel als Bild über die Seite legen. Die Position bezieht sich auf die
    /// sichtbare Seite mit Ursprung oben links, das PDF zählt von unten.
    private static func drawStamps(_ stamps: [PlacedStamp], in context: CGContext, pageWidth: Double, pageHeight: Double) {
        for stamp in stamps {
            guard let image = StampRenderer.image(stamp.face, scale: StampRenderer.pdfScale) else { continue }
            let size = StampRenderer.boundingSize(stamp.face)
            let center = CGPoint(x: stamp.x * pageWidth, y: (1 - stamp.y) * pageHeight)
            context.draw(image, in: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                           width: size.width, height: size.height))
        }
    }

    /// Seitengröße in Punkt, so wie sie im PDF erscheint (mit Drehung).
    static func pageSize(url: URL, page: ScanPage) -> CGSize? {
        guard let pixels = PixelSizes.size(url) else { return nil }
        let layout = PageLayout(pixelWidth: Int(pixels.width), pixelHeight: Int(pixels.height),
                                dpi: page.dpi, rotation: page.rotation)
        return CGSize(width: layout.pageWidth, height: layout.pageHeight)
    }

    /// JPEGs direkt über den JPEG-Provider laden: Quartz kann sie dann
    /// übernehmen, ohne sie unkomprimiert aufzublähen.
    private static func loadImage(_ url: URL) -> CGImage? {
        if ["jpg", "jpeg"].contains(url.pathExtension.lowercased()),
           let provider = CGDataProvider(url: url as CFURL),
           let image = CGImage(jpegDataProviderSource: provider, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) {
            return image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// Pixelmaße der Seitenbilder; nur die Kopfdaten werden gelesen.
enum PixelSizes {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [URL: CGSize] = [:]

    static func size(_ url: URL) -> CGSize? {
        lock.lock()
        let hit = cache[url]
        lock.unlock()
        if let hit { return hit }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let size = CGSize(width: width, height: height)
        lock.lock()
        cache[url] = size
        lock.unlock()
        return size
    }
}

enum Thumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for url: URL, maxPixels: Int) async -> NSImage? {
        let key = "\(url.path)#\(maxPixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let cgImage = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        guard let cgImage else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        cache.setObject(image, forKey: key)
        return image
    }
}
