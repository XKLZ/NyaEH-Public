import SwiftUI
import UniformTypeIdentifiers

/// Rows use their shared SwiftUI space, including inside glass panels. Only
/// breadcrumbs live in separate hosts and need conversion through the window.
@Observable @MainActor
final class LibraryFileDragSession {
    struct Target: Equatable {
        let path: String
        let frame: CGRect
    }

    @ObservationIgnored weak var origin: LibraryDropAnchor?
    @ObservationIgnored var breadcrumbs = [UUID: LibraryDropAnchor]()
    @ObservationIgnored var targets = [UUID: Target]()
    var highlight: UUID?

    func destination(at point: CGPoint) -> (id: UUID, path: String)? {
        if let origin, let window = origin.window {
            let cursor = origin.convert(point, to: nil)
            for (id, view) in breadcrumbs where view.window === window && !view.isHiddenOrHasHiddenAncestor {
                if let path = view.path, view.visibleRect.contains(view.convert(cursor, from: nil)) {
                    return (id, path)
                }
            }
            guard origin.bounds.contains(point) else { return nil }
        }
        // A folder row wins over the enclosing browser.
        let hit = targets.filter { $0.value.frame.contains(point) }.min {
            $0.value.frame.width * $0.value.frame.height < $1.value.frame.width * $1.value.frame.height
        }
        return hit.map { ($0.key, $0.value.path) }
    }
}

final class LibraryDropAnchor: NSView {
    weak var session: LibraryFileDragSession?
    var path: String?
    var id = UUID()
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func unregister() {
        if session?.origin === self { session?.origin = nil }
        if session?.breadcrumbs[id] === self { session?.breadcrumbs[id] = nil }
        session = nil
    }
}

struct LibraryDropGeometry: NSViewRepresentable {
    @Environment(LibraryFileDragSession.self) private var session
    var path: String?
    var id: UUID?

    func makeNSView(context: Context) -> LibraryDropAnchor { LibraryDropAnchor() }
    func updateNSView(_ view: LibraryDropAnchor, context: Context) {
        view.path = path
        if view.session !== session {
            view.unregister()
            if let id { view.id = id }
            view.session = session
            if path == nil { session.origin = view } else { session.breadcrumbs[view.id] = view }
        }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LibraryDropAnchor, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
    static func dismantleNSView(_ view: LibraryDropAnchor, coordinator: ()) { view.unregister() }
}

struct FileDrag: ViewModifier {
    let store: LibraryFileStore
    let item: LibraryFileEntry
    @Environment(LibraryFileDragSession.self) private var drag
    @GestureState private var moving = false

    @ViewBuilder func body(content: Content) -> some View {
        if store.canEdit && item.mutable {
            content
                .opacity(moving ? 0.58 : 1)
                .highPriorityGesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("library-files"))
                    .updating($moving) { _, active, _ in active = true }
                    .onChanged { value in
                        if !store.selection.contains(item.id) { store.selection = [item.id] }
                        drag.highlight = drag.destination(at: value.location)?.id
                    }
                    .onEnded { value in
                        defer { drag.highlight = nil }
                        guard store.canEdit, let target = drag.destination(at: value.location)?.path else { return }
                        let nodes = store.selection.contains(item.id) ? store.selected : [item]
                        guard !nodes.contains(where: { $0.path == target }) else { return }
                        store.move(nodes, to: target)
                    })
                .onChange(of: moving) { _, active in if !active { drag.highlight = nil } }
                .modifier(FileDrop(store: store, destination: item.isFolder ? item.path : nil))
        } else { content }
    }
}

struct FileDrop: ViewModifier {
    let store: LibraryFileStore
    let destination: String?
    var breadcrumb = false
    @Environment(LibraryFileDragSession.self) private var drag
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    @State private var targeted = false

    @ViewBuilder func body(content: Content) -> some View {
        if let destination {
            content
                .background {
                    if breadcrumb {
                        LibraryDropGeometry(path: destination, id: id)
                    } else {
                        Color.clear
                            .onGeometryChange(for: CGRect.self) { proxy in
                                let frame = proxy.frame(in: .named("library-files"))
                                return proxy.bounds(of: .scrollView).map {
                                    frame.intersection($0.offsetBy(dx: frame.minX, dy: frame.minY))
                                } ?? frame
                            } action: { rect in
                                frame = rect
                                drag.targets[id] = .init(path: destination, frame: rect)
                            }
                            .onAppear { drag.targets[id] = .init(path: destination, frame: frame) }
                            .onChange(of: destination) { _, path in
                                drag.targets[id] = .init(path: path, frame: frame)
                            }
                            .onDisappear { drag.targets[id] = nil }
                    }
                }
                .overlay {
                    if store.canEdit && (targeted || drag.highlight == id) {
                        RoundedRectangle(cornerRadius: 6).stroke(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    guard store.canEdit, !providers.isEmpty else { return false }
                    let batch = LibraryDropBatch(store: store, destination: destination, count: providers.count)
                    for (index, provider) in providers.enumerated() {
                        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                            let url = data.flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                            Task { @MainActor in batch.receive(url, index: index) }
                        }
                    }
                    return true
                }
        } else { content }
    }
}

@MainActor private final class LibraryDropBatch {
    let store: LibraryFileStore
    let destination: String
    private var urls: [URL?]
    private var remaining: Int

    init(store: LibraryFileStore, destination: String, count: Int) {
        self.store = store
        self.destination = destination
        urls = Array(repeating: nil, count: count)
        remaining = count
    }

    func receive(_ url: URL?, index: Int) {
        urls[index] = url
        remaining -= 1
        guard remaining == 0 else { return }
        let files = urls.compactMap { $0 }
        guard files.count == urls.count else { store.report(LibraryFileIssue.access); return }
        store.add(files, to: destination)
    }
}
