import SwiftUI

struct ResourcePaneLayout: Equatable {
    static let gap: CGFloat = 12
    static let threshold: CGFloat = 700
    static let defaultListWidth: CGFloat = 260
    static let limits: ClosedRange<CGFloat> = 220...420

    let compact: Bool
    let list: CGFloat
    let maximum: CGFloat

    static func normalized(_ preferred: CGFloat) -> CGFloat {
        guard preferred.isFinite, preferred > 0 else { return defaultListWidth }
        return min(limits.upperBound, max(limits.lowerBound, preferred.rounded()))
    }

    init(width: CGFloat, preferred: CGFloat) {
        compact = width < Self.threshold
        let available = compact ? width - 2 * Self.gap : width - 3 * Self.gap - 444
        maximum = max(0, min(Self.limits.upperBound, available))
        list = min(maximum, Self.normalized(preferred))
    }

    func resized(by delta: CGFloat) -> CGFloat {
        min(maximum, max(Self.limits.lowerBound, (list + delta).rounded()))
    }
}

extension ResourceManagementStore {
    var busyEditing: Bool { isSaving || isProcessingImage }
}

private struct ResourceEditingKey: FocusedValueKey {
    typealias Value = ResourceManagementStore
}

extension FocusedValues {
    var resourceEditing: ResourceManagementStore? {
        get { self[ResourceEditingKey.self] }
        set { self[ResourceEditingKey.self] = newValue }
    }
}

struct ResourceManagementView: View {
    let store: ResourceManagementStore
    let browser: ResourceBrowserState
    let preferences: AppPreferences
    let isVisible: Bool
    let openTopic: (TagDisplaySummary) -> Void
    @GestureState private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var l: AppLocalizer { preferences.localizer }

    var body: some View {
        GeometryReader { proxy in
            let layout = ResourcePaneLayout(width: proxy.size.width, preferred: preferences.resourceListWidth)
            let floating = layout.compact && browser.listOpen
            // Keep glass local to each pane. An enclosing glass container also
            // collects the scaled hero and scrolling buttons above their clips.
            HStack(spacing: 0) {
                if !layout.compact {
                    list(width: layout.resized(by: drag), compact: false)
                    resizeHandle(layout)
                }
                editor
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityHidden(floating)
                    .allowsHitTesting(!floating)
            }
            .overlay(alignment: .leading) {
                if floating {
                    ZStack(alignment: .leading) {
                        Color.clear.contentShape(.rect)
                            .onTapGesture { browser.listOpen = false }
                            .accessibilityHidden(true)
                        list(width: layout.list, compact: true)
                            .accessibilityAction(.escape) { browser.listOpen = false }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity))
                }
            }
            .padding(ResourcePaneLayout.gap)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: floating)
            .onChange(of: layout.compact, initial: true) { _, compact in
                browser.listOpen = compact && (store.selectedID == nil || browser.searchExpanded)
            }
            .onChange(of: browser.searchExpanded) { _, searching in
                if searching && layout.compact { browser.listOpen = true }
            }
            .onChange(of: store.errorMessage) { _, error in
                if error != nil { browser.listOpen = false }
            }
            .onChange(of: preferences.resourceGrid) { _, _ in
                if layout.compact { browser.listOpen = true }
            }
            .coordinateSpace(name: "resource-browser")
        }
        .background { if isVisible { ResourceUndoResponder(store: store) } }
        .disabled(!isVisible)
        .onChange(of: isVisible, initial: true) { _, visible in
            if visible { activate() } else { browser.deactivate() }
        }
        .onChange(of: preferences.isTagTranslationEnabled) { _, _ in
            if isVisible { activate() }
        }
        .onChange(of: store.catalog.relationshipRevision) { _, _ in
            store.reloadRelationships()
        }
        .onChange(of: store.catalog.tagSummaryRevision) { _, _ in
            if isVisible { activate() }
        }
        .onDisappear { browser.deactivate() }
    }

    private func activate() {
        store.localizer = l
        store.activate(translatesTags: preferences.isTagTranslationEnabled)
    }

    private func list(width: CGFloat, compact: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return ResourceObjectList(store: store, browser: browser, grid: preferences.resourceGrid,
                                  compact: compact, localizer: l)
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .clipShape(shape)
            .glassEffect(.regular, in: shape)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(l.string(.resourceUIPicker))
    }

    private func resizeHandle(_ layout: ResourcePaneLayout) -> some View {
        Color.clear.frame(width: ResourcePaneLayout.gap)
            .contentShape(.rect)
            .background { LibraryResizeCursor() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("resource-browser"))
                .updating($drag) { value, delta, _ in delta = value.translation.width }
                .onEnded { value in preferences.resourceListWidth = layout.resized(by: value.translation.width) })
    }

    private var editor: some View {
        VStack(spacing: 8) {
            if store.draft != nil {
                ResourceEditorView(store: store, preferences: preferences, openTopic: openTopic)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .disabled(store.busyEditing)
            } else if store.isLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.rows.isEmpty && store.query.isEmpty && store.filter == .all {
                ContentUnavailableView(l.string(.resourceUIEmpty), systemImage: "photo.on.rectangle.angled",
                                       description: Text(l.string(.resourceUIEmptyHint)))
            } else {
                ContentUnavailableView {
                    Label(l.string(store.rows.isEmpty ? .advancedSearchNoResults : .resourceUIPicker),
                          systemImage: store.rows.isEmpty ? "magnifyingglass" : "photo.on.rectangle.angled")
                } actions: {
                    if store.rows.isEmpty {
                        Button(l.string(.resourceUIReset)) { store.query = ""; store.filter = .all }
                    } else if let first = store.rows.first {
                        Button(l.string(.resourceUIPicker)) { store.select(first.id) }
                    }
                }
            }
            ResourceSaveBar(store: store, localizer: l)
        }
    }
}

private struct ResourceSaveBar: View {
    let store: ResourceManagementStore
    let localizer: AppLocalizer
    private var message: String {
        if store.isSaving { return localizer.string(.saving) }
        if store.isProcessingImage { return localizer.string(.resourceUIProcessing) }
        if store.isDirty { return localizer.string(.resourceUIUnsaved) }
        return localizer.string(.resourceUISaved)
    }

    var body: some View {
        VStack(spacing: 7) {
            if let error = store.errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(error).lineLimit(3).help(error).textSelection(.enabled)
                    Spacer(minLength: 0)
                    Button(localizer.string(.close), systemImage: "xmark.circle.fill") { store.errorMessage = nil }
                        .buttonStyle(.plain).labelStyle(.iconOnly)
                }
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.orange.opacity(0.12), in: .rect(cornerRadius: 12))
                .accessibilityIdentifier("resource-error")
            }
            if store.draft != nil {
                if store.isOutsideFilter {
                    Label(localizer.string(.resourceUIOutside), systemImage: "line.3.horizontal.decrease.circle")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { status; Spacer(minLength: 4); controls }
                    VStack(spacing: 8) { status; controls }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .glassEffect(.regular, in: .rect(cornerRadius: 18))
            }
        }
    }

    private var status: some View {
        HStack(spacing: 6) {
            if store.busyEditing {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: store.isDirty ? "circle.fill" : "checkmark.circle")
                    .font(store.isDirty ? .caption2 : .body)
            }
            Text(message)
        }
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(.secondary)
        .font(.callout)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("resource-status")
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button(localizer.string(.resourceUIRevert)) { store.revert() }
                .disabled(!store.isDirty)
                .accessibilityIdentifier("resource-revert")
            Button(localizer.string(.save)) { store.save() }
                .disabled(!store.isDirty)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("resource-save")
            Button(localizer.string(store.isDirty ? .resourceUISaveNext : .resourceUINext)) { store.saveAndNext() }
                .disabled(!store.hasNext)
                .accessibilityIdentifier("resource-save-next")
        }
        .buttonStyle(.bordered)
        .disabled(store.busyEditing)
        .fixedSize()
    }
}

/// Leave text undo to the native editor. Resource undo belongs only to the active root in this window.
private struct ResourceUndoResponder: NSViewRepresentable {
    let store: ResourceManagementStore
    @Environment(\.rootToolbarGlass) private var glass
    func makeNSView(context: Context) -> Host { Host() }
    func updateNSView(_ view: Host, context: Context) {
        view.store = store
        view.glass = glass
    }
    static func dismantleNSView(_ view: Host, coordinator: ()) { view.stop() }

    final class Host: NSView {
        weak var store: ResourceManagementStore?
        weak var glass: RootToolbarGlass?
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window,
                      window.attachedSheet == nil, !self.isHiddenOrHasHiddenAncestor,
                      self.glass?.layout?.group(for: "resource-filter") == .resourceSort,
                      !(window.firstResponder is NSTextView), !event.isARepeat,
                      event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                      event.charactersIgnoringModifiers?.lowercased() == "z",
                      let store = self.store, !store.busyEditing, store.canUndo else { return event }
                store.undo()
                return nil
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }
}
