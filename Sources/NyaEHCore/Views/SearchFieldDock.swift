import AppKit
import SwiftUI

/// All rectangles are in the search column's top-leading coordinate system.
struct SearchFieldDockLayout: Equatable {
    let frame: CGRect
    let glass: CGRect
    let progress: CGFloat

    init(row: CGRect, panel: CGRect, fieldHeight: CGFloat, targetGlass: CGRect, editingAtTop: Bool, reduceMotion: Bool) {
        let travel = max(1, row.height)
        let progress = editingAtTop ? 1 : min(max(-row.minY / travel, 0), 1)
        self.progress = reduceMotion ? (progress >= 1 ? 1 : 0) : progress
        let t = self.progress
        // Once the input reaches the title bar, interpolate from the point of contact.
        // Using the still-scrolling row here would make the field overshoot on a fling.
        let height = min(row.height, fieldHeight)
        let contactOffset = max(0, -row.minY)
        let start = row.offsetBy(dx: 0, dy: contactOffset).insetBy(dx: 0, dy: (row.height - height) / 2)
        let dockHeight = min(22, fieldHeight)
        let inset = min(8, max(0, (targetGlass.width - 1) / 2))
        let target = targetGlass.insetBy(dx: inset, dy: (targetGlass.height - dockHeight) / 2)
        frame = Self.interpolate(start, target, t)
        glass = Self.interpolate(panel.offsetBy(dx: 0, dy: contactOffset), targetGlass, t)
    }

    private static func interpolate(_ start: CGRect, _ end: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: start.minX + t * (end.minX - start.minX), y: start.minY + t * (end.minY - start.minY),
               width: start.width + t * (end.width - start.width), height: start.height + t * (end.height - start.height))
    }
}

@MainActor @Observable
final class SearchDockEditing {
    private(set) var activeVisit: Int?
    var isFocused = false
    var layout: SearchFieldDockLayout?
    var suggestionAnchor: CGRect?
    @ObservationIgnored weak var field: NSSearchField?
    @ObservationIgnored weak var resultsScrollView: NSScrollView?
    @ObservationIgnored private var pendingFocus: Int?
    private let focusUpdate = SearchDeferredAction()

    func activate(_ visit: Int?) {
        guard activeVisit != visit else { return }
        let requested = pendingFocus == visit ? pendingFocus : nil
        blur()
        pendingFocus = requested
        field?.removeFromSuperview()
        field = nil
        isFocused = false
        suggestionAnchor = nil
        layout = nil
        activeVisit = visit
    }

    func attach(_ field: NSSearchField, visit: Int) {
        self.field = field
        if pendingFocus == visit {
            focusUpdate.schedule { [weak self, weak field] in
                guard let self, let field, self.field === field, self.pendingFocus == visit else { return }
                self.focus(visit: visit)
            }
        }
    }

    func focus(visit: Int) {
        guard activeVisit == visit, let field, let window = field.window else { pendingFocus = visit; return }
        pendingFocus = nil
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
    }

    func blur() {
        focusUpdate.cancel()
        pendingFocus = nil
        if let field, field.currentEditor() != nil { field.window?.makeFirstResponder(nil) }
    }
}

/// The field is outside the scrolling content. A wheel over its panel still belongs
/// to this particular results scroll view, including when another pane is open.
struct SearchScrollOwner: NSViewRepresentable {
    let visit: Int
    let editing: SearchDockEditing
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        if editing.activeVisit == visit, let scroll = nsView.enclosingScrollView { editing.resultsScrollView = scroll }
    }
}

/// The row and the title bar belong to separate hosting views. Install one native editor
/// above both in this window and only change its frame. Its field editor and marked text
/// consequently survive scrolling, resizing and live result updates.
struct WindowSearchField: NSViewRepresentable {
    let visit: Int
    let configuration: NativeSearchField
    let row: CGRect?
    let panel: CGRect
    let editing: SearchDockEditing
    let reduceMotion: Bool
    @Environment(\.rootToolbarGlass) private var toolbar

    func makeCoordinator() -> NativeSearchField.Coordinator { configuration.makeCoordinator() }

    func makeNSView(context: Context) -> Host {
        Host(field: configuration.makeSearchField(coordinator: context.coordinator, using: DockQueryField()),
             editing: editing, visit: visit)
    }

    func updateNSView(_ host: Host, context: Context) {
        context.coordinator.synchronize(host.field, parent: configuration)
        host.isActive = configuration.isActive && editing.activeVisit == visit
        (host.field as? DockQueryField)?.editing = editing
        host.row = row
        host.panel = panel
        host.toolbarHeight = toolbar?.shapes[.task]?.height ?? 36
        host.reduceMotion = reduceMotion
        host.toolbarFrames = toolbar?.frames ?? [:]
        host.place()
    }

    static func dismantleNSView(_ host: Host, coordinator: NativeSearchField.Coordinator) {
        NativeSearchField.dismantleNSView(host.field, coordinator: coordinator)
        host.removeEditor()
    }

    private final class DockQueryField: NSSearchField {
        weak var editing: SearchDockEditing?
        override func scrollWheel(with event: NSEvent) {
            guard abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                  let scroll = editing?.resultsScrollView, scroll.window === window
            else { super.scrollWheel(with: event); return }
            scroll.scrollWheel(with: event)
        }
    }

    final class Host: NSView {
        let field: NSSearchField
        let editing: SearchDockEditing
        let visit: Int
        let panelHeight: CGFloat
        var isActive = false
        var row: CGRect?
        var panel: CGRect?
        var toolbarHeight: CGFloat = 36
        var reduceMotion = false
        var toolbarFrames: [String: CGRect] = [:]
        private var editingAtTop = false
        private var wheelMonitor: Any?
        private let anchorUpdate = SearchDeferredAction()
        private var publishedAnchor: CGRect?
        private var publishedLayout: SearchFieldDockLayout?

        init(field: NSSearchField, editing: SearchDockEditing, visit: Int) {
            self.visit = visit
            self.field = field
            // The ordinary SwiftUI search row uses the window’s regular macOS control size.
            field.controlSize = .regular
            panelHeight = field.intrinsicContentSize.height
            self.editing = editing
            super.init(frame: .zero)
            // AppKit draws the editor above the title bar. Keep its single accessibility
            // parent in the search page so VoiceOver can reach it from the same window.
            setAccessibilityElement(true)
            setAccessibilityRole(.group)
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { removeEditor() } else { place() }
        }
        override func layout() { super.layout(); place() }
        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            field.appearance = effectiveAppearance
        }

        // The floating controls are siblings of the results. Preserve native scrolling
        // for a gesture starting on a button, leaving nested tag lists and horizontal
        // filter scrolling to their own scroll views.
        private func forwardPanelWheel(_ event: NSEvent) -> Bool {
            guard let window, window === event.window, window.attachedSheet == nil,
                  editing.field === field, let layout = publishedLayout, layout.progress < 1,
                  abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
                  layout.glass.contains(convert(event.locationInWindow, from: nil)),
                  window.contentLayoutRect.contains(event.locationInWindow),
                  let results = editing.resultsScrollView, results.window === window,
                  let content = window.contentView, let parent = content.superview,
                  let hit = content.hitTest(parent.convert(event.locationInWindow, from: nil))
            else { return false }
            if let owner = (hit as? NSScrollView) ?? hit.enclosingScrollView,
               owner === results || owner.hasVerticalScroller { return false }
            results.scrollWheel(with: event)
            return true
        }

        func place() {
            guard isActive, editing.activeVisit == visit else { removeEditor(); return }
            guard let window, let surface = window.contentView?.superview,
                  bounds.width > 0, let row, row.width > 0, let panel else { return }
            // Use the measured actions in this window (also after native toolbar overflow).
            // The toolbar reader reports top-leading coordinates in the full window.
            let edge = toolbarFrames.values.min { $0.minX < $1.minX }
            let windowSize = window.frame.size
            let columnLeft = convert(bounds, to: nil).minX + 12
            var right = edge.map { $0.minX - 12 } ?? (windowSize.width - 56)
            if let badge = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == "environment-title" })?.view {
                let frame = badge.convert(badge.bounds, to: nil)
                if frame.minX > columnLeft { right = min(right, frame.minX - 8) }
            }
            let dockHeight = toolbarHeight
            let target = convert(CGRect(x: columnLeft, y: windowSize.height - (edge?.midY ?? 26) - dockHeight / 2,
                                        width: max(1, right - columnLeft), height: dockHeight), from: nil)
            if !editing.isFocused { editingAtTop = false }
            if editing.isFocused && -row.minY >= row.height { editingAtTop = true }
            let layout = SearchFieldDockLayout(row: row, panel: panel, fieldHeight: panelHeight, targetGlass: target, editingAtTop: editingAtTop, reduceMotion: reduceMotion)
            if field.superview !== surface {
                surface.addSubview(field, positioned: .above, relativeTo: nil)
                field.appearance = effectiveAppearance
                setAccessibilityChildren([field])
                field.setAccessibilityParent(self)
                editing.attach(field, visit: visit)
                if wheelMonitor == nil {
                    wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                        self?.forwardPanelWheel(event) == true ? nil : event
                    }
                }
            }
            let frame = convert(layout.frame, to: surface)
            if field.frame != frame { field.frame = frame }
            // Keep the field editor's font and input method untouched during composition.
            if field.currentEditor() == nil {
                let size = 16 - 2 * layout.progress
                if field.font?.pointSize != size { field.font = .systemFont(ofSize: size) }
            }
            let anchor = editing.isFocused && layout.progress > 0 ? layout.frame : nil
            if publishedLayout != layout || publishedAnchor != anchor {
                publishedLayout = layout
                publishedAnchor = anchor
                anchorUpdate.schedule(in: [.common]) { [weak self] in
                    guard let self, self.editing.field === self.field else { return }
                    self.editing.layout = layout
                    self.editing.suggestionAnchor = anchor
                }
            }
        }

        func removeEditor() {
            if let wheelMonitor { NSEvent.removeMonitor(wheelMonitor) }
            wheelMonitor = nil
            anchorUpdate.cancel()
            publishedAnchor = nil
            publishedLayout = nil
            editingAtTop = false
            setAccessibilityChildren([])
            field.setAccessibilityParent(nil)
            field.removeFromSuperview()
            if editing.field === field {
                editing.field = nil
                editing.isFocused = false
                editing.suggestionAnchor = nil
                editing.layout = nil
            }
        }
    }
}
