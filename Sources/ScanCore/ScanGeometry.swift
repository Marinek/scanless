import Foundation

/// Gewünschte Scanquelle. Gespeichert wird der rawValue pro Scanner.
public enum ScanSource: String, CaseIterable, Identifiable, Sendable {
    case auto, feeder, flatbed
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .auto: return String(localized: "Automatisch")
        case .feeder: return String(localized: "Einzug")
        case .flatbed: return String(localized: "Glasplatte")
        }
    }
}

/// Reine Rechenregeln für die Scannersteuerung, ohne ImageCaptureCore, damit sie testbar sind.
public enum ScanGeometry {
    /// Werte von `ICScannerFunctionalUnitType`.
    public static let flatbedUnit: UInt = 0
    public static let feederUnit: UInt = 3

    /// Welche Einheit gewählt wird. `available` sind die vom Gerät gemeldeten Typen,
    /// leer = noch unbekannt. Automatisch: Einzug, falls vorhanden, sonst das
    /// erste Gerät (bei unbekannt: Einzug). Fehlt die gewünschte Quelle, gilt Automatisch.
    public static func unit(for source: ScanSource, available: [UInt]) -> UInt {
        switch source {
        case .feeder where available.contains(feederUnit): return feederUnit
        case .flatbed where available.contains(flatbedUnit): return flatbedUnit
        default:
            return available.contains(feederUnit) || available.isEmpty ? feederUnit : available[0]
        }
    }

    /// Papiermaße in Millimetern (Hochformat).
    public enum Paper: Sendable {
        case a4, a5, a6
        public var millimeters: (width: Double, height: Double) {
            switch self {
            case .a4: return (210, 297)
            case .a5: return (148, 210)
            case .a6: return (105, 148)
            }
        }
    }

    /// Rechteck in der Maßeinheit des Scanners, Ursprung oben links.
    public struct Area: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double = 0, y: Double = 0, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
    }

    public enum Unit: Sendable {
        case inches, centimeters
        var perMillimeter: Double { self == .inches ? 1 / 25.4 : 0.1 }
    }

    /// Scanfläche oben links auf der Glasplatte. `paper == nil` = ganze Fläche.
    /// Das Papier wird auf `physicalSize` begrenzt. Meldet der Treiber keine
    /// brauchbare Größe (0 oder negativ), gilt das Papiermaß ungekürzt.
    public static func scanArea(paper: Paper?, physicalWidth: Double, physicalHeight: Double, unit: Unit) -> Area {
        guard let paper else {
            return Area(width: max(physicalWidth, 0), height: max(physicalHeight, 0))
        }
        let mm = paper.millimeters
        var width = mm.width * unit.perMillimeter
        var height = mm.height * unit.perMillimeter
        if physicalWidth > 0 { width = min(width, physicalWidth) }
        if physicalHeight > 0 { height = min(height, physicalHeight) }
        return Area(width: width, height: height)
    }
}
