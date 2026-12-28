import Combine
import AppKit
import Foundation
import ImageCaptureCore
import os
import ScanCore

/// Protokoll für die Fehlersuche: `log stream --predicate 'subsystem == "local.scanstapel"'`
private let log = Logger(subsystem: "local.scanstapel", category: "scanner")

struct ScanSettings: Equatable {
    enum ColorMode: String, CaseIterable, Identifiable {
        case color, gray, blackWhite
        var id: String { rawValue }
        var label: String {
            switch self {
            case .color: return String(localized: "Farbe")
            case .gray: return String(localized: "Graustufen")
            case .blackWhite: return String(localized: "Schwarzweiß")
            }
        }
    }
    enum Paper: String, CaseIterable, Identifiable {
        case auto, a4, a5, a6, full
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: return String(localized: "Automatisch erkennen")
            case .a4: return "A4"
            case .a5: return "A5"
            case .a6: return "A6"
            case .full: return String(localized: "Volle Scanfläche")
            }
        }
        /// Feste Größe für die Glasplatte; nil = ganze Fläche bzw. automatisch.
        var fixedSize: ScanGeometry.Paper? {
            switch self {
            case .a4: return .a4
            case .a5: return .a5
            case .a6: return .a6
            case .auto, .full: return nil
            }
        }
    }
    var dpi = 300
    var color = ColorMode.color
    var paper = Paper.auto
}

/// Steuert den Scanner über Apples ImageCaptureCore. Alle Aufrufe und
/// Rückmeldungen laufen auf dem Hauptthread.
///
/// Ablauf: Sitzung öffnen → Gerät bereit → Einheit (Einzug oder Glasplatte) wählen → scannen.
/// Die Sitzung bleibt danach offen, damit das nächste Blatt sofort startet.
final class ScannerService: NSObject, ObservableObject {
    enum State: Equatable {
        case searching, ready, connecting, scanning
        case problem(String)
    }

    struct Result {
        let files: [URL]
        let dpi: Int
    }

    @Published private(set) var scanners: [ICScannerDevice] = []
    @Published private(set) var selected: ICScannerDevice?
    @Published private(set) var state: State = .searching
    /// Quelle und Beidseitig gelten pro Scanner und werden unter seinem Namen gespeichert.
    @Published private(set) var source: ScanSource = .auto
    @Published private(set) var duplex = false
    /// Was der gewählte Scanner kann. Steht erst nach dem Öffnen der Sitzung
    /// sicher fest und wird deshalb pro Scanner gemerkt.
    @Published private(set) var unitTypes: [UInt] = []
    @Published private(set) var supportsDuplex = false

    /// Liefert fertige Seiten, auch wenn der Scan danach mit einem Fehler endete.
    var onPages: ((Result) -> Void)?
    /// Wird gerufen, wenn ein Blatt in den Einzug gelegt wird (nur mit `autoScan`).
    var onPaperInserted: (() -> Void)?
    var settings = ScanSettings()
    /// Hält die Sitzung offen und meldet eingelegtes Papier. Die Scan-Taste
    /// des Geräts lässt sich nicht nutzen: Der Epson-Treiber meldet sie nicht.
    var autoScan = false

    private let browser = ICDeviceBrowser()
    private let preferredKey = "scannerName"
    private var unitReady = false
    private var wantsScan = false
    private var scannedFiles: [URL] = []
    private var actualDPI = 300
    private var watchdog: DispatchWorkItem?
    private var paperTimer: Timer?
    /// Letzter bekannter Papierstand; nil = unbekannt (z. B. Sitzung frisch).
    private var lastPaperLoaded: Bool?
    /// Nach einem fehlgeschlagenen Scan erst wieder automatisch scannen, wenn
    /// das Blatt einmal herausgenommen wurde – sonst entstünde eine Schleife.
    private var requirePaperRemoval = false
    private var lastScanEnd = Date.distantPast
    /// Seit wann der Einzug bereit ist. Die ersten Sekunden danach meldet der
    /// Treiber noch keinen echten Papierstand.
    private var unitReadySince = Date.distantFuture
    private var lastOpenAttempt = Date.distantPast
    /// Sitzung wurde im Hintergrund geöffnet; Fehler dabei nicht anzeigen.
    private var silentOpen = false
    /// Zuletzt angeforderte Einheit; verhindert endloses Nachfordern, falls der
    /// Treiber eine andere Einheit meldet.
    private var requestedUnit: UInt?

    /// Quelle nur anbieten, wenn der Scanner Einzug und Glasplatte hat.
    var hasFeederAndFlatbed: Bool {
        unitTypes.contains(ScanGeometry.feederUnit) && unitTypes.contains(ScanGeometry.flatbedUnit)
    }
    /// Einheit, die beim nächsten Scan benutzt wird.
    var targetUnit: UInt { ScanGeometry.unit(for: source, available: unitTypes) }
    var usesFlatbed: Bool { targetUnit == ScanGeometry.flatbedUnit }

    var isBusy: Bool { state == .connecting || state == .scanning }

    /// Blendet eine Fehlermeldung aus; der nächste Scan verbindet bei Bedarf neu.
    func dismissProblem() {
        guard case .problem = state else { return }
        state = selected == nil ? .searching : .ready
    }

    func start() {
        browser.delegate = self
        let mask = ICDeviceTypeMask.scanner.rawValue
            | ICDeviceLocationTypeMask.local.rawValue
            | ICDeviceLocationTypeMask.shared.rawValue
            | ICDeviceLocationTypeMask.bonjour.rawValue
        if let typeMask = ICDeviceTypeMask(rawValue: mask) { browser.browsedDeviceTypeMask = typeMask }
        browser.start()
        paperTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.watchPaper()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.shutdown()
        }
    }

    /// Beim Beenden Scan abbrechen und Sitzung schließen. Sonst hält der
    /// Scanner die alte Sitzung fest und lehnt neue Verbindungen ab, bis er
    /// aus- und wieder eingeschaltet wird.
    private func shutdown() {
        paperTimer?.invalidate()
        guard let scanner = selected, scanner.hasOpenSession else { return }
        log.info("Beende: schließe Sitzung (scannt: \(self.state == .scanning))")
        if state == .scanning { scanner.cancelScan() }
        scanner.requestCloseSession()
        // Kurz warten, damit die Anfragen den Treiber noch erreichen.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }

    // MARK: Automatisch scannen beim Einlegen

    /// Der Treiber aktualisiert `documentLoaded` etwa alle 3 Sekunden. Ein
    /// Wechsel von leer zu belegt startet einen Scan. Liegt beim Verbinden
    /// schon Papier im Einzug, passiert nichts – erst das nächste Einlegen zählt.
    private func watchPaper() {
        let situation = paperSituation()
        if situation != lastSituation {
            log.info("Papierwächter: \(situation, privacy: .public)")
            lastSituation = situation
        }
        guard autoScan, let scanner = selected else {
            lastPaperLoaded = nil
            return
        }
        guard scanner.hasOpenSession else {
            lastPaperLoaded = nil
            // Sitzung im Hintergrund öffnen, damit der Papierstand gemeldet wird.
            if !isBusy, Date().timeIntervalSince(lastOpenAttempt) > 3 {
                lastOpenAttempt = Date()
                silentOpen = true
                log.info("Öffne Sitzung im Hintergrund")
                scanner.requestOpenSession()
            }
            return
        }
        guard unitReady, Date().timeIntervalSince(unitReadySince) > 4,
              let feeder = currentUnit(scanner) as? ICScannerFunctionalUnitDocumentFeeder else {
            lastPaperLoaded = nil
            return
        }
        let loaded = feeder.documentLoaded
        defer { lastPaperLoaded = loaded }
        if !loaded { requirePaperRemoval = false }
        // Auch ein Blatt, das schon beim Verbinden im Einzug liegt (nil → true), zählt.
        guard loaded, lastPaperLoaded != true, !requirePaperRemoval, !isBusy,
              Date().timeIntervalSince(lastScanEnd) > 2 else { return }
        log.info("Blatt eingelegt, starte Scan")
        onPaperInserted?()
    }

    private var lastSituation = ""

    /// Kurzbeschreibung des Zustands, nur für das Protokoll.
    private func paperSituation() -> String {
        guard let scanner = selected else { return "kein Scanner (autoScan=\(autoScan))" }
        let feeder = currentUnit(scanner) as? ICScannerFunctionalUnitDocumentFeeder
        return "autoScan=\(autoScan) state=\(state) session=\(scanner.hasOpenSession) unitReady=\(unitReady) "
            + "silentOpen=\(silentOpen) papier=\(feeder.map { String($0.documentLoaded) } ?? "?")"
    }

    func select(_ scanner: ICScannerDevice, remember: Bool = true) {
        guard scanner !== selected, !isBusy else { return }
        if let old = selected {
            old.delegate = nil
            if old.hasOpenSession { old.requestCloseSession() }
        }
        scanner.delegate = self
        selected = scanner
        loadDeviceSettings(scanner)
        unitReady = false
        requestedUnit = nil
        lastPaperLoaded = nil
        lastOpenAttempt = .distantPast // Papierwächter verbindet beim nächsten Takt
        state = .ready
        if remember { UserDefaults.standard.set(scanner.name, forKey: preferredKey) }
    }

    // MARK: Quelle und Beidseitig (pro Scanner)

    /// Neue Quelle. Bei offener Sitzung wird die Einheit sofort neu gewählt;
    /// bis die Bestätigung da ist, gilt der Scanner als nicht bereit.
    func setSource(_ new: ScanSource) {
        guard new != source, !isBusy, let scanner = selected else { return }
        source = new
        UserDefaults.standard.set(new.rawValue, forKey: deviceKey("source", scanner))
        unitReady = false
        lastPaperLoaded = nil
        if scanner.hasOpenSession { selectUnit(scanner) }
    }

    func setDuplex(_ on: Bool) {
        guard on != duplex, !isBusy, let scanner = selected else { return }
        duplex = on
        UserDefaults.standard.set(on, forKey: deviceKey("duplex", scanner))
    }

    private func deviceKey(_ name: String, _ scanner: ICScannerDevice) -> String {
        "\(name).\(scanner.name ?? "Scanner")"
    }

    private func loadDeviceSettings(_ scanner: ICScannerDevice) {
        let defaults = UserDefaults.standard
        source = ScanSource(rawValue: defaults.string(forKey: deviceKey("source", scanner)) ?? "") ?? .auto
        duplex = defaults.bool(forKey: deviceKey("duplex", scanner))
        unitTypes = (defaults.array(forKey: deviceKey("unitTypes", scanner)) as? [Int] ?? []).map { UInt($0) }
        supportsDuplex = defaults.bool(forKey: deviceKey("supportsDuplex", scanner))
    }

    /// Übernimmt, was das Gerät bei offener Sitzung meldet, und merkt es sich.
    private func refreshCapabilities(_ scanner: ICScannerDevice) {
        guard scanner.hasOpenSession else { return }
        let defaults = UserDefaults.standard
        // Über KVC: Manche Treiber liefern hier nil, obwohl Apple ein Array zusagt.
        let types = (scanner.value(forKey: "availableFunctionalUnitTypes") as? [NSNumber] ?? []).map(\.uintValue)
        if !types.isEmpty, types != unitTypes {
            unitTypes = types
            defaults.set(types.map { Int($0) }, forKey: deviceKey("unitTypes", scanner))
        }
        if let feeder = currentUnit(scanner) as? ICScannerFunctionalUnitDocumentFeeder,
           feeder.supportsDuplexScanning != supportsDuplex {
            supportsDuplex = feeder.supportsDuplexScanning
            defaults.set(supportsDuplex, forKey: deviceKey("supportsDuplex", scanner))
        }
    }

    /// Passt die gewählte Einheit zur Quelle? Kennt das Gerät die Zieleinheit
    /// nicht, gibt es nichts Besseres – dann passt es.
    private func unitMatches(_ scanner: ICScannerDevice) -> Bool {
        guard unitTypes.contains(targetUnit) else { return true }
        return currentUnit(scanner).map { UInt($0.type.rawValue) == targetUnit } ?? false
    }

    func scan() {
        guard !isBusy else { return }
        guard let scanner = selected else {
            state = .searching
            return
        }
        wantsScan = true
        if scanner.hasOpenSession && unitReady && unitMatches(scanner) {
            beginScan()
        } else {
            state = .connecting
            startWatchdog(.connecting, seconds: 30, message: String(localized: "Der Scanner antwortet nicht. Ist er eingeschaltet und verbunden?"))
            if scanner.hasOpenSession {
                selectUnit(scanner)
            } else if silentOpen {
                // Hintergrund-Öffnung läuft schon; deren Antwort startet den Scan.
            } else {
                silentOpen = false
                scanner.requestOpenSession()
            }
        }
    }

    func cancel() {
        guard let scanner = selected else { return }
        if state == .scanning {
            scanner.cancelScan()
            startWatchdog(.scanning, seconds: 10, message: String(localized: "Der Scanner hat den Abbruch nicht bestätigt."))
        } else if state == .connecting {
            reset(to: .ready)
        }
    }

    // MARK: Ablauf

    private func selectUnit(_ scanner: ICScannerDevice) {
        refreshCapabilities(scanner)
        // Automatisch: Einzug, falls vorhanden, sonst das erste Gerät – wie bisher.
        let wanted = targetUnit
        requestedUnit = wanted
        log.info("Wähle Einheit \(wanted) (Quelle \(self.source.rawValue, privacy: .public), Typen \(self.unitTypes, privacy: .public))")
        scanner.requestSelect(ICScannerFunctionalUnitType(rawValue: wanted) ?? .documentFeeder)
    }

    /// Apple deklariert `selectedFunctionalUnit` als immer vorhanden, manche
    /// Treiber liefern trotzdem nil. Über KVC fällt das kontrolliert auf.
    private func currentUnit(_ scanner: ICScannerDevice) -> ICScannerFunctionalUnit? {
        scanner.value(forKey: "selectedFunctionalUnit") as? ICScannerFunctionalUnit
    }

    private func beginScan() {
        log.info("beginScan")
        stopWatchdog()
        guard let scanner = selected, let unit = currentUnit(scanner) else {
            fail(String(localized: "Der Scanner hat keine Scaneinheit gemeldet."))
            return
        }
        wantsScan = false
        scannedFiles = []

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScanStapel-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            fail(String(localized: "Zwischenordner lässt sich nicht anlegen: \(error.localizedDescription)"))
            return
        }

        configure(unit)
        scanner.transferMode = .fileBased
        scanner.downloadsDirectory = folder
        scanner.documentName = "Seite"
        scanner.documentUTI = settings.color == .blackWhite ? "public.tiff" : "public.jpeg"
        state = .scanning
        scanner.requestScan()
    }

    private func configure(_ unit: ICScannerFunctionalUnit) {
        let resolutions = unit.supportedResolutions
        if let dpi = resolutions.integerGreaterThanOrEqualTo(settings.dpi) ?? resolutions.last {
            unit.resolution = dpi
        }
        actualDPI = Int(unit.resolution)

        switch settings.color {
        case .color:
            unit.pixelDataType = .RGB
            unit.bitDepth = .depth8Bits
        case .gray:
            unit.pixelDataType = .gray
            unit.bitDepth = .depth8Bits
        case .blackWhite:
            unit.pixelDataType = .BW
            unit.bitDepth = .depth1Bit
        }

        // Epson-Treiber: Größe des Blatts selbst erkennen und zuschneiden.
        // Ohne diese Funktion (andere Scanner) wird wie A4 gescannt.
        let autoCrop = setVendorOption("VF_AUTOCROP", to: settings.paper == .auto ? 1 : 0, on: unit)
            && settings.paper == .auto

        if let flatbed = unit as? ICScannerFunctionalUnitFlatbed {
            configureFlatbed(flatbed, autoCrop: autoCrop)
            return
        }

        if let feeder = unit as? ICScannerFunctionalUnitDocumentFeeder {
            // Ausdrücklich setzen, damit kein Zustand vom letzten Scan stehen bleibt.
            if feeder.supportsDuplexScanning { feeder.duplexScanningEnabled = duplex }
            let type: ICScannerDocumentType?
            switch settings.paper {
            case .auto: type = .typeA4 // Obergrenze; mit autoCrop schneidet der Treiber zu
            case .a4: type = .typeA4
            case .a5: type = .typeA5
            case .a6: type = .typeA6
            case .full: type = nil
            }
            if let type, feeder.supportedDocumentTypes.contains(Int(type.rawValue)) {
                feeder.documentType = type
                return
            }
        }
        unit.measurementUnit = .inches
        let size = unit.physicalSize
        unit.scanArea = NSRect(x: 0, y: 0, width: size.width, height: size.height)
    }

    /// Glasplatte: A4/A5/A6 als Dokumenttyp, falls angeboten, und immer auch als
    /// Scanfläche – die Doku sagt nicht zu, dass der Typ die Fläche begrenzt.
    /// Volle Fläche bleibt voll; Automatisch nutzt die Zuschnitt-Funktion des
    /// Treibers (dann volle Fläche), sonst A4.
    private func configureFlatbed(_ flatbed: ICScannerFunctionalUnitFlatbed, autoCrop: Bool) {
        let paper: ScanGeometry.Paper?
        switch settings.paper {
        case .full: paper = nil
        case .auto: paper = autoCrop ? nil : .a4
        default: paper = settings.paper.fixedSize
        }
        let type: ICScannerDocumentType? = switch paper {
        case .a4: .typeA4
        case .a5: .typeA5
        case .a6: .typeA6
        case nil: nil
        }
        if let type, flatbed.supportedDocumentTypes.contains(Int(type.rawValue)) {
            flatbed.documentType = type
        }
        flatbed.measurementUnit = .inches
        let unit: ScanGeometry.Unit = flatbed.measurementUnit == .centimeters ? .centimeters : .inches
        let size = flatbed.physicalSize
        let area = ScanGeometry.scanArea(paper: paper, physicalWidth: size.width, physicalHeight: size.height, unit: unit)
        flatbed.scanArea = NSRect(x: area.x, y: area.y, width: area.width, height: area.height)
        log.info("Glasplatte: Fläche \(String(describing: flatbed.scanArea), privacy: .public)")
    }

    /// Setzt eine herstellerspezifische Auswahl-Option, falls der Treiber sie
    /// anbietet. Gibt zurück, ob es sie gibt.
    @discardableResult
    private func setVendorOption(_ name: String, to value: Int, on unit: ICScannerFunctionalUnit) -> Bool {
        guard let feature = unit.vendorFeatures?
                .compactMap({ $0 as? ICScannerFeatureEnumeration })
                .first(where: { $0.internalName == name }),
              feature.values.contains(NSNumber(value: value)) else { return false }
        feature.currentValue = NSNumber(value: value)
        return true
    }

    private func fail(_ message: String) {
        // Sitzung schließen, damit der nächste Versuch sauber neu verbindet.
        if let scanner = selected, scanner.hasOpenSession { scanner.requestCloseSession() }
        reset(to: .problem(message))
    }

    private func reset(to newState: State) {
        stopWatchdog()
        wantsScan = false
        unitReady = false
        requestedUnit = nil
        silentOpen = false
        state = newState
    }

    private func startWatchdog(_ watched: State, seconds: Double, message: String) {
        stopWatchdog()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.state == watched else { return }
            self.deliverPages()
            self.fail(message)
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func stopWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    private func deliverPages() {
        guard !scannedFiles.isEmpty else { return }
        let result = Result(files: scannedFiles, dpi: actualDPI)
        scannedFiles = []
        onPages?(result)
    }
}

extension ScannerService: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let scanner = device as? ICScannerDevice, !scanners.contains(where: { $0 === scanner }) else { return }
        scanners.append(scanner)
        let preferred = UserDefaults.standard.string(forKey: preferredKey)
        if selected == nil || (scanner.name == preferred && selected?.name != preferred) {
            select(scanner, remember: false)
        }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        forget(device)
    }

    private func forget(_ device: ICDevice) {
        scanners.removeAll { $0 === device }
        guard device === selected else { return }
        deliverPages() // bereits übertragene Seiten nicht verlieren
        selected = nil
        reset(to: .searching)
        if let next = scanners.first { select(next, remember: false) }
    }
}

extension ScannerService: ICScannerDeviceDelegate {
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        log.info("Sitzung geöffnet, Fehler: \(String(describing: error), privacy: .public)")
        guard device === selected else { return }
        let silent = silentOpen && !wantsScan
        silentOpen = false
        guard let error, !silent else { return }
        if (error as NSError).code == -9921 {
            fail(String(localized: "Der Scanner nimmt keine Verbindung an. Bitte kurz aus- und wieder einschalten."))
        } else {
            fail(String(localized: "Verbindung fehlgeschlagen: \(error.localizedDescription)"))
        }
    }

    func deviceDidBecomeReady(_ device: ICDevice) {
        guard device === selected, let scanner = selected else { return }
        selectUnit(scanner)
    }

    func scannerDevice(_ scanner: ICScannerDevice, didSelect functionalUnit: ICScannerFunctionalUnit, error: Error?) {
        guard scanner === selected else { return }
        if let error {
            fail(String(localized: "Scanquelle nicht verfügbar: \(error.localizedDescription)"))
            return
        }
        guard currentUnit(scanner) != nil else { return } // Treiber meldet sich noch einmal
        refreshCapabilities(scanner)
        // Der Treiber wählt beim Öffnen selbst eine Einheit. Passt sie nicht zur
        // Quelle, einmal die richtige anfordern.
        if !unitMatches(scanner), requestedUnit != targetUnit {
            selectUnit(scanner)
            return
        }
        if !unitReady { unitReadySince = Date() }
        unitReady = true
        if wantsScan { beginScan() }
    }

    func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        guard scanner === selected else { return }
        scannedFiles.append(url)
    }

    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: Error?) {
        log.info("Scan beendet, Seiten: \(self.scannedFiles.count), Fehler: \(String(describing: error), privacy: .public)")
        guard scanner === selected else { return }
        stopWatchdog()
        lastScanEnd = Date()
        let gotPages = !scannedFiles.isEmpty
        let onFlatbed = currentUnit(scanner) is ICScannerFunctionalUnitFlatbed
        // Schutz vor Endlosschleifen gilt nur für den Einzug.
        if (error != nil || !gotPages) && !onFlatbed { requirePaperRemoval = true }
        deliverPages()
        if let error {
            fail(String(localized: "Scan abgebrochen: \(error.localizedDescription)"))
        } else if gotPages {
            state = .ready
        } else {
            state = .problem(onFlatbed
                ? String(localized: "Es kam keine Seite an. Liegt die Vorlage auf der Glasplatte?")
                : String(localized: "Es kam keine Seite an. Liegt ein Blatt im Einzug?"))
        }
    }

    func device(_ device: ICDevice, didEncounterError error: Error?) {
        guard device === selected, state == .connecting else { return }
        fail(error?.localizedDescription ?? String(localized: "Unbekannter Scannerfehler"))
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        guard device === selected else { return }
        unitReady = false
        if state == .scanning {
            deliverPages()
            reset(to: .problem(String(localized: "Die Verbindung zum Scanner wurde getrennt.")))
        }
    }

    func didRemove(_ device: ICDevice) {
        forget(device)
    }
}
