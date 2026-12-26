// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ScanStapel",
    platforms: [.macOS("26.0")],
    targets: [
        // Reine Logik ohne Mac-Frameworks: Stapel, Paperless-API. Hier leben die Tests.
        .target(name: "ScanCore"),
        // Die eigentliche Mac-App: Scanner, PDF, Oberfläche.
        .executableTarget(name: "ScanStapel", dependencies: ["ScanCore"]),
        .testTarget(name: "ScanCoreTests", dependencies: ["ScanCore"]),
        .testTarget(name: "ScanStapelTests", dependencies: ["ScanStapel", "ScanCore"]),
    ]
)
