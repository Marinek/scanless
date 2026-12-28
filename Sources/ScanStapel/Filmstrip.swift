import ScanCore
import SwiftUI
import UniformTypeIdentifiers

/// Seiten des Dokuments als Glasstreifen: anklicken zeigt groß, ziehen verschiebt.
struct Filmstrip: View {
    @ObservedObject var model: AppModel
    let document: ScanDocument
    let selectedPageID: UUID
    let onSelect: (UUID) -> Void

    /// Mausposition auf der Glasfläche, solange eine Seite darüber gezogen wird.
    @State private var dragX: CGFloat?
    /// Zuletzt gezogene Seite. Hält Stempel fern, die ebenfalls als Text gezogen werden.
    @State private var draggedPageID: UUID?
    @State private var viewport = Viewport()

    private struct Viewport: Equatable {
        var offset: CGFloat = 0
        var width: CGFloat = 0
    }

    private static let layout = FilmstripLayout(itemWidth: 88, spacing: 10, inset: 12)
    private static let height: CGFloat = 112
    /// So nah am Rand rollt der Streifen beim Ziehen weiter.
    private static let scrollZone: CGFloat = 44

    private var layout: FilmstripLayout { Self.layout }
    private var count: Int { document.pages.count }
    private var editable: Bool { document.state.isEditable }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: layout.spacing) {
                    ForEach(Array(document.pages.enumerated()), id: \.element.id) { index, page in
                        thumbnail(page, number: index + 1)
                            .id(page.id)
                    }
                }
            }
            .onScrollGeometryChange(for: Viewport.self) {
                Viewport(offset: $0.contentOffset.x, width: $0.containerSize.width)
            } action: { _, new in viewport = new }
            // Der Rand liegt außerhalb des Rollbereichs: Auch angeschnittene Seiten
            // enden so innerhalb der Glasfläche und ragen nie über ihre Ecken.
            .clipShape(.rect(cornerRadius: 10))
            .padding(layout.inset)
            .onChange(of: selectedPageID) { _, id in withAnimation { proxy.scrollTo(id) } }
            .onAppear { proxy.scrollTo(selectedPageID) }
            .task(id: scrollDirection) { await autoscroll(scrollDirection, proxy) }
        }
        .frame(height: Self.height)
        .frame(maxWidth: layout.width(count: count))
        .overlay(alignment: .topLeading) { insertionMark }
        .contentShape(Rectangle())
        .glassEffect(in: .rect(cornerRadius: 22))
        // Ein Ziel für den ganzen Streifen, damit jede Lücke erreichbar ist,
        // auch die vor der ersten und hinter der letzten Seite.
        .onDrop(of: [.text], delegate: PageDropDelegate(isEnabled: editable && draggedPageID != nil,
                                                        x: $dragX, onDrop: drop))
    }

    // MARK: Ziehen

    private var targetGap: Int? {
        dragX.map { layout.gap(at: $0, scrolledBy: viewport.offset, count: count) }
    }

    /// Strich in der Lücke, in der die Seite landen wird.
    @ViewBuilder private var insertionMark: some View {
        if let targetGap {
            Capsule()
                .fill(Color.accentColor)
                .frame(width: 4, height: Self.height - 2 * layout.inset)
                .offset(x: layout.gapCenter(targetGap, scrolledBy: viewport.offset) - 2, y: layout.inset)
                .animation(.snappy(duration: 0.15), value: targetGap)
                .allowsHitTesting(false)
        }
    }

    /// -1 / 1, solange die Maus beim Ziehen am linken / rechten Rand steht.
    private var scrollDirection: Int {
        guard let dragX else { return 0 }
        if dragX < Self.scrollZone { return -1 }
        return dragX > viewport.width + 2 * layout.inset - Self.scrollZone ? 1 : 0
    }

    private func autoscroll(_ direction: Int, _ proxy: ScrollViewProxy) async {
        guard direction != 0 else { return }
        // Kurz warten, damit ein Ablegen am Rand nicht sofort wegrollt.
        try? await Task.sleep(for: .milliseconds(300))
        while !Task.isCancelled {
            if let next = layout.nextHidden(forward: direction > 0, scrolledBy: viewport.offset,
                                            visibleWidth: viewport.width, count: count),
               document.pages.indices.contains(next) {
                withAnimation(.linear(duration: 0.2)) { proxy.scrollTo(document.pages[next].id) }
            }
            try? await Task.sleep(for: .milliseconds(260))
        }
    }

    private func drop(_ provider: NSItemProvider, at x: CGFloat) {
        // Das Ziel sofort festhalten; die ID kommt erst etwas später an.
        let gap = layout.gap(at: x, scrolledBy: viewport.offset, count: count)
        let target = document.pages.indices.contains(gap) ? document.pages[gap].id : nil
        let documentID = document.id, shown = selectedPageID
        draggedPageID = nil
        _ = provider.loadObject(ofClass: String.self) { text, _ in
            guard let pageID = text.flatMap(UUID.init(uuidString:)) else { return }
            Task { @MainActor in
                // Die große Seite bleibt stehen, auch wenn sich die letzte Seite ändert.
                onSelect(shown)
                withAnimation(.smooth(duration: 0.25)) {
                    model.change(undo: String(localized: "Seite verschieben")) { $0.movePage(pageID, to: documentID, before: target) }
                }
            }
        }
    }

    // MARK: Seite

    private func thumbnail(_ page: ScanPage, number: Int) -> some View {
        let isSelected = page.id == selectedPageID
        return PageImage(url: model.imageURL(page), rotation: page.rotation, maxPixels: 300)
            .frame(width: layout.itemWidth - 6, height: layout.itemWidth - 6)
            .overlay(alignment: .bottomTrailing) {
                Text("\(number)")
                    .font(.caption2.bold().monospacedDigit())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .foregroundStyle(.white)
                    .padding(3)
            }
            .padding(3)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? Color.accentColor : .clear, lineWidth: 2.5))
            .contentShape(Rectangle())
            .onTapGesture { onSelect(page.id) }
            .onDrag {
                draggedPageID = page.id
                return NSItemProvider(object: page.id.uuidString as NSString)
            }
            .help("Anklicken: groß ansehen. Ziehen: an jede Stelle verschieben, auch auf ein Dokument links.")
    }
}

/// Meldet die Mausposition laufend, damit der Streifen die Ziellücke zeigen kann.
private struct PageDropDelegate: DropDelegate {
    let isEnabled: Bool
    @Binding var x: CGFloat?
    let onDrop: (NSItemProvider, CGFloat) -> Void

    func validateDrop(info: DropInfo) -> Bool {
        isEnabled && info.hasItemsConforming(to: [.text])
    }

    func dropEntered(info: DropInfo) { x = info.location.x }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        x = info.location.x
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { x = nil }

    func performDrop(info: DropInfo) -> Bool {
        x = nil
        guard let provider = info.itemProviders(for: [.text]).first else { return false }
        onDrop(provider, info.location.x)
        return true
    }
}
