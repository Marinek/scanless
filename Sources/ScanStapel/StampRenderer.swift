import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import ScanCore

/// Zeichnet Stempel. Dasselbe Bild dient für die Vorschau und das PDF, damit
/// beides gleich aussieht. Im PDF landet der Stempel als Bild und nicht als
/// Text: Sonst hielte Paperless die Seite für bereits erkannt und ließe die
/// Texterkennung für den gescannten Inhalt aus.
enum StampRenderer {
    /// Auflösung, mit der Stempel ins PDF gehen.
    static let pdfScale: CGFloat = 300.0 / 72

    // MARK: Maße

    private struct Layout {
        var size: CGSize
        var lines: [(line: CTLine, origin: CGPoint)]
        var qrRect: CGRect?
    }

    private static func font(size: Double, bold: Bool) -> CTFont {
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        return font as CTFont
    }

    private static func makeLine(_ text: String, font: CTFont, color: CGColor) -> (CTLine, width: CGFloat, ascent: CGFloat, descent: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return (line, width, ascent, descent)
    }

    static func cgColor(_ color: StampColor, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: alpha)
    }

    /// Ordnet den Inhalt an; Koordinaten mit Ursprung unten links (wie im PDF).
    private static func layout(_ face: StampFace) -> Layout {
        let style = face.style
        let color = cgColor(style.color)
        let pad = CGFloat(max(style.padding, 0))
        let frame = style.border == .none ? 0 : CGFloat(style.borderWidth) * (style.border == .double ? 3 : 1)
        let inset = pad + frame
        let lineGap = CGFloat(style.fontSize) * 0.15

        switch style.kind {
        case .text:
            let font = font(size: style.fontSize, bold: style.bold)
            let lines = face.lines.map { makeLine($0.isEmpty ? " " : $0, font: font, color: color) }
            let width = lines.map(\.width).max() ?? 0
            let height = lines.reduce(0) { $0 + $1.ascent + $1.descent } + lineGap * CGFloat(max(lines.count - 1, 0))
            let size = CGSize(width: ceil(width + inset * 2), height: ceil(height + inset * 2))
            var y = size.height - inset
            var placed: [(CTLine, CGPoint)] = []
            for entry in lines {
                y -= entry.ascent
                placed.append((entry.0, CGPoint(x: (size.width - entry.width) / 2, y: y)))
                y -= entry.descent + lineGap
            }
            return Layout(size: size, lines: placed, qrRect: nil)

        case .asn:
            let codeFont = font(size: style.fontSize * 1.6, bold: true)
            let textFont = font(size: style.fontSize, bold: style.bold)
            var lines = [makeLine(face.code ?? "", font: codeFont, color: color)]
            lines += face.lines.filter { !$0.isEmpty }.map { makeLine($0, font: textFont, color: color) }
            let textWidth = lines.map(\.width).max() ?? 0
            let textHeight = lines.reduce(0) { $0 + $1.ascent + $1.descent } + lineGap * CGFloat(max(lines.count - 1, 0))
            // Der QR-Code ist mindestens 12 mm groß, damit Paperless ihn sicher liest.
            let side = max(textHeight, 34)
            let gap = CGFloat(style.fontSize) * 0.6
            let size = CGSize(width: ceil(side + gap + textWidth + inset * 2), height: ceil(side + inset * 2))
            var y = size.height - inset - (side - textHeight) / 2
            var placed: [(CTLine, CGPoint)] = []
            for entry in lines {
                y -= entry.ascent
                placed.append((entry.0, CGPoint(x: inset + side + gap, y: y)))
                y -= entry.descent + lineGap
            }
            return Layout(size: size, lines: placed, qrRect: CGRect(x: inset, y: inset, width: side, height: side))
        }
    }

    /// Größe ohne Neigung, in Punkt.
    static func contentSize(_ face: StampFace) -> CGSize { layout(face).size }

    /// Größe des geneigten Stempels, in Punkt. So groß ist auch das Bild.
    static func boundingSize(_ face: StampFace) -> CGSize {
        let size = contentSize(face)
        let angle = CGFloat(face.style.rotation) * .pi / 180
        let c = abs(cos(angle)), s = abs(sin(angle))
        return CGSize(width: ceil(size.width * c + size.height * s), height: ceil(size.width * s + size.height * c))
    }

    // MARK: Zeichnen

    /// Rendert den Stempel samt Neigung als Bild mit transparentem Hintergrund.
    static func image(_ face: StampFace, scale: CGFloat) -> CGImage? {
        let layout = layout(face)
        let bounds = boundingSize(face)
        let width = Int((bounds.width * scale).rounded(.up)), height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: bounds.width / 2, y: bounds.height / 2)
        context.rotate(by: CGFloat(face.style.rotation) * .pi / 180)
        context.translateBy(x: -layout.size.width / 2, y: -layout.size.height / 2)
        draw(face, layout: layout, in: context)
        return context.makeImage()
    }

    private static func draw(_ face: StampFace, layout: Layout, in context: CGContext) {
        let style = face.style
        let color = cgColor(style.color)
        let rect = CGRect(origin: .zero, size: layout.size)

        // Etiketten sind weiß, damit der QR-Code auch auf grauem Papier lesbar bleibt.
        if style.kind == .asn {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(rect)
        }

        let lineWidth = CGFloat(style.borderWidth)
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        switch style.border {
        case .none:
            break
        case .single:
            context.stroke(rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
        case .double:
            context.stroke(rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2))
            context.stroke(rect.insetBy(dx: lineWidth * 2.5, dy: lineWidth * 2.5))
        case .rounded:
            let inner = rect.insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let radius = min(inner.height / 2, CGFloat(style.fontSize) * 0.8)
            context.addPath(CGPath(roundedRect: inner, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.strokePath()
        }

        if let qrRect = layout.qrRect, let code = face.code, let qr = qrCode(code) {
            context.interpolationQuality = .none
            context.draw(qr, in: qrRect)
        }

        for (line, origin) in layout.lines {
            context.textPosition = origin
            CTLineDraw(line, context)
        }
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// QR-Code ohne Glättung; die Module bleiben scharf.
    private static func qrCode(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        return ciContext.createCGImage(output, from: output.extent)
    }
}

/// Stempelbilder für die Anzeige, nach Aussehen zwischengespeichert. Beim
/// Verschieben ändert sich nur die Position, das Bild bleibt dasselbe.
@MainActor
enum StampImages {
    private static var cache: [StampFace: NSImage] = [:]

    static func image(_ face: StampFace) -> NSImage? {
        if let hit = cache[face] { return hit }
        guard let cgImage = StampRenderer.image(face, scale: 4) else { return nil }
        let image = NSImage(cgImage: cgImage, size: StampRenderer.boundingSize(face))
        if cache.count > 200 { cache.removeAll() }
        cache[face] = image
        return image
    }
}
