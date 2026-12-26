import AppKit
import ImageIO
import ScanCore
import UniformTypeIdentifiers

/// Bewahrt Seitenbilder und den Stapel auf der Platte auf, damit bei einem
/// Absturz oder Neustart nichts verloren geht.
struct PageStore {
    let folder: URL
    private var batchFile: URL { folder.appendingPathComponent("stapel.json") }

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

        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              let size = Self.pixelSize(imageSource) else {
            throw ImportError.unsupported(source.lastPathComponent)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            throw ImportError.unsupported(source.lastPathComponent)
        }
        return [try store(image, dpi: Self.dpiFittingA4(image))]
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
        case unsupported(String), empty(String), cannotRender

        var errorDescription: String? {
            switch self {
            case .unsupported(let name): return "„\(name)“ ist weder PDF noch Bild."
            case .empty(let name): return "„\(name)“ enthält keine Seiten."
            case .cannotRender: return "Die Seite konnte nicht übernommen werden."
            }
        }
    }

    func load() throws -> Batch {
        guard FileManager.default.fileExists(atPath: batchFile.path) else { return Batch() }
        var batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: batchFile))
        batch.restore { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
        return batch
    }

    func save(_ batch: Batch) throws {
        try JSONEncoder().encode(batch).write(to: batchFile, options: .atomic)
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
        case .unreadablePage(let number): return "Seite \(number) lässt sich nicht lesen."
        case .cannotCreate: return "Das PDF konnte nicht erzeugt werden."
        }
    }
}

enum PDFBuilder {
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
