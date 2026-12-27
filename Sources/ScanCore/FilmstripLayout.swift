import Foundation

/// Maße des Seitenstreifens. Alle Seiten sind gleich breit, daher lässt sich aus
/// der Mausposition direkt die Lücke berechnen, in die eine Seite fällt.
public struct FilmstripLayout: Equatable, Sendable {
    public var itemWidth: Double
    public var spacing: Double
    /// Rand zwischen Glasfläche und Seiten.
    public var inset: Double

    public init(itemWidth: Double, spacing: Double, inset: Double) {
        self.itemWidth = itemWidth
        self.spacing = spacing
        self.inset = inset
    }

    private var step: Double { itemWidth + spacing }

    /// Breite der Glasfläche, wenn alle Seiten ohne Scrollen hineinpassen.
    public func width(count: Int) -> Double {
        Double(count) * itemWidth + Double(max(count - 1, 0)) * spacing + 2 * inset
    }

    /// Lücke zur Mausposition: 0 = vor der ersten, `count` = hinter der letzten Seite.
    /// Entscheidend ist, auf welcher Hälfte einer Seite die Maus steht.
    public func gap(at x: Double, scrolledBy offset: Double, count: Int) -> Int {
        let position = (x - inset + offset + spacing / 2) / step
        return min(max(Int(position.rounded()), 0), count)
    }

    /// Mitte einer Lücke, gemessen ab dem linken Rand der Glasfläche.
    public func gapCenter(_ gap: Int, scrolledBy offset: Double) -> Double {
        inset + Double(gap) * step - spacing / 2 - offset
    }

    /// Die Seite, die beim Ziehen an den Rand als nächste ins Bild rücken soll;
    /// nil, wenn es dort nicht weitergeht.
    public func nextHidden(forward: Bool, scrolledBy offset: Double, visibleWidth: Double, count: Int) -> Int? {
        let tolerance = 1.0
        if forward {
            return (0..<count).first { Double($0) * step + itemWidth > offset + visibleWidth + tolerance }
        }
        return (0..<count).last { Double($0) * step < offset - tolerance }
    }
}
