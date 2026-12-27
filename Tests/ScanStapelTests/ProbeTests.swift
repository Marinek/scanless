import AppKit
import XCTest
@testable import ScanStapel

@MainActor final class ProbeTests: XCTestCase {
    func testMenu() {
        NSApplication.shared.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 400, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
        let view = PhoneCameraViewProbe(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(view)
        window.makeKeyAndOrderFront(nil)
        let timer = Timer(timeInterval: 3, repeats: false) { _ in MainActor.assumeIsolated {
            print("PROBE Einträge:", view.menuShown?.items.map { "\($0.title)|\($0.identifier?.rawValue ?? "-")|\($0.isEnabled)" } ?? [])
            view.menuShown?.cancelTracking()
        } }
        RunLoop.main.add(timer, forMode: .common)
        view.showMenu()
        print("PROBE gefragt nach:", view.asked.count, view.asked)
        print("PROBE firstResponder:", window.firstResponder === view)
    }
}
@MainActor class PhoneCameraViewProbe: PhoneCameraView {
    var asked: [String] = []; var menuShown: NSMenu?
    override func makeMenu() -> NSMenu { let m = super.makeMenu(); menuShown = m; return m }
    override func validRequestor(forSendType s: NSPasteboard.PasteboardType?, returnType r: NSPasteboard.PasteboardType?) -> Any? {
        let answer = super.validRequestor(forSendType: s, returnType: r)
        asked.append("\(s?.rawValue ?? "-")>\(r?.rawValue ?? "-")=\(answer != nil)"); return answer
    }
}
