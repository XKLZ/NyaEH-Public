import SwiftUI

enum LibraryFilePane {
    case tree, inspector

    var limits: ClosedRange<CGFloat> { self == .tree ? 144...320 : 196...400 }

    func normalized(_ width: CGFloat) -> CGFloat {
        guard width.isFinite, width > 0 else { return self == .tree ? 206 : 245 }
        return min(max(limits.lowerBound, width.rounded()), limits.upperBound)
    }
}

struct LibraryFilePanelLayout: Equatable {
    static let gap: CGFloat = 12
    static let minimumBrowser: CGFloat = 270
    let tree: CGFloat
    let inspector: CGFloat
    let budget: CGFloat

    init(width: CGFloat, tree: CGFloat, inspector: CGFloat, showsInspector: Bool) {
        budget = max(0, width - Self.minimumBrowser - Self.gap * (showsInspector ? 4 : 3))
        let minimumInspector = showsInspector ? LibraryFilePane.inspector.limits.lowerBound : 0
        self.tree = min(LibraryFilePane.tree.normalized(tree), max(0, budget - minimumInspector))
        self.inspector = showsInspector ? min(LibraryFilePane.inspector.normalized(inspector), budget - self.tree) : 0
    }

    func resized(_ pane: LibraryFilePane, by delta: CGFloat) -> CGFloat {
        let start = pane == .tree ? tree : inspector
        let proposed = start + (pane == .tree ? delta : -delta)
        let maximum = budget - (pane == .tree ? inspector : tree)
        return min(maximum, min(pane.limits.upperBound, max(pane.limits.lowerBound, proposed.rounded())))
    }
}

struct LibraryFilePanels<Tree: View, Browser: View, Inspector: View, Status: View>: View {
    let preferences: AppPreferences
    let files: LibraryFileStore
    let width: CGFloat
    @ViewBuilder let tree: () -> Tree
    @ViewBuilder let browser: () -> Browser
    @ViewBuilder let inspector: () -> Inspector
    @ViewBuilder let status: () -> Status
    @State private var statusHeight: CGFloat = 36

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var treeDrag: CGFloat = 0
    @GestureState private var inspectorDrag: CGFloat = 0
    private var compact: Bool { width < LibraryToolbarSpace.inspectorThreshold }

    var body: some View {
        let pinned = !compact && preferences.libraryFileInspectorVisible
        let floating = compact && files.compactInspectorOpen
        let layout = LibraryFilePanelLayout(width: width, tree: preferences.libraryFileTreeWidth,
                                            inspector: preferences.libraryFileInspectorWidth, showsInspector: pinned)
        let gap = LibraryFilePanelLayout.gap
        GlassEffectContainer(spacing: 2) {
            HStack(spacing: 0) {
                panel(tree(), width: layout.resized(.tree, by: treeDrag), title: .filesDirectories)
                edge(.tree, layout: layout, drag: $treeDrag)
                browser()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .safeAreaInset(edge: .bottom, spacing: 8) {
                        status()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { statusHeight = $0 }
                    }
                    .accessibilityHidden(floating)
                if pinned {
                    edge(.inspector, layout: layout, drag: $inspectorDrag)
                    panel(inspector(), width: layout.resized(.inspector, by: inspectorDrag), title: .filesInspector)
                }
            }
            .overlay {
                if floating {
                    Color.clear.contentShape(.rect)
                        .onTapGesture { files.compactInspectorOpen = false }
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .trailing) {
                if floating {
                    let available = max(0, width - layout.tree - 3 * gap)
                    panel(inspector(), width: min(320, available), title: .filesInspector)
                        .padding(.bottom, statusHeight + gap)
                        .accessibilityAction(.escape) { files.compactInspectorOpen = false }
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                }
            }
            .padding(gap)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: floating)
        }
    }

    private func panel(_ content: some View, width: CGFloat, title: L10nKey) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return content
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(preferences.localizer.string(title))
    }

    private func edge(_ pane: LibraryFilePane, layout: LibraryFilePanelLayout, drag: GestureState<CGFloat>) -> some View {
        Color.clear.frame(width: LibraryFilePanelLayout.gap)
            .contentShape(.rect)
            .background { LibraryResizeCursor() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("library-files"))
                .updating(drag) { value, delta, _ in delta = value.translation.width }
                .onEnded { value in
                    let width = layout.resized(pane, by: value.translation.width)
                    if pane == .tree { preferences.libraryFileTreeWidth = width }
                    else { preferences.libraryFileInspectorWidth = width }
                })
    }
}

private struct LibraryResizeCursor: NSViewRepresentable {
    func makeNSView(context: Context) -> CursorView { CursorView() }
    func updateNSView(_ nsView: CursorView, context: Context) {}

    final class CursorView: NSView {
        override func resetCursorRects() {
            addCursorRect(visibleRect, cursor: .columnResize)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
