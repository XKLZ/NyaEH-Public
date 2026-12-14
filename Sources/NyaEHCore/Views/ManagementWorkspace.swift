import SwiftUI

/// Keep the two panes independent so an overlay never participates in the
/// center column's layout or writes a temporary width to AppPreferences.
struct ManagementWorkspace<Left: View, Center: View, Right: View>: View {
    let browser: ManagementBrowserState
    @ViewBuilder let left: () -> Left
    @ViewBuilder let center: () -> Center
    @ViewBuilder let right: () -> Right

    @GestureState private var leftDrag: CGFloat = 0
    @GestureState private var rightDrag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let layout = browser.layout
        let overlay = browser.overlay
        HStack(spacing: 0) {
            if layout.leftPinned {
                panel(.left, width: width(.left, delta: leftDrag), content: left)
                handle(.left, drag: $leftDrag)
            }
            center()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .simultaneousGesture(TapGesture().onEnded { browser.lastSide = nil })
            if layout.rightPinned {
                handle(.right, drag: $rightDrag)
                panel(.right, width: width(.right, delta: rightDrag), content: right)
            }
        }
        .accessibilityHidden(overlay != nil)
        .allowsHitTesting(overlay == nil)
        .overlay(alignment: overlay == .left ? .leading : .trailing) {
            if let overlay {
                Color.clear.contentShape(.rect)
                    .onTapGesture { browser.overlay = nil }
                    .accessibilityHidden(true)
                Group {
                    if overlay == .left {
                        panel(.left, width: layout.left, content: left)
                    } else {
                        panel(.right, width: layout.right, content: right)
                    }
                }
                .frame(maxWidth: .infinity, alignment: overlay == .left ? .leading : .trailing)
                .onExitCommand { browser.overlay = nil }
                .accessibilityAction(.escape) { browser.overlay = nil }
                .transition(reduceMotion ? .opacity : .move(edge: overlay == .left ? .leading : .trailing).combined(with: .opacity))
            }
        }
        .padding(12)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: overlay)
        .coordinateSpace(name: "management-panes")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { browser.width = $0 }
    }

    private func panel<Content: View>(_ side: ManagementSide, width: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return content()
            .frame(width: max(0, width))
            .frame(maxHeight: .infinity)
            .clipShape(shape)
            .background(reduceTransparency ? Color(nsColor: .controlBackgroundColor) : .clear, in: shape)
            .glassEffect(reduceTransparency ? .identity : .regular, in: shape)
            .overlay {
                if contrast == .increased || reduceTransparency {
                    shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.55 : 0.14), lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(TapGesture().onEnded { browser.lastSide = side })
    }

    private func width(_ side: ManagementSide, delta: CGFloat) -> CGFloat {
        let layout = browser.layout
        let range = side == .left ? layout.leftWidthRange : layout.rightWidthRange
        let candidate = side == .left ? layout.left + delta : layout.right - delta
        return min(range.upperBound, max(range.lowerBound, candidate.rounded()))
    }

    private func handle(_ side: ManagementSide, drag: GestureState<CGFloat>) -> some View {
        Color.clear.frame(width: 12).contentShape(.rect)
            .background { LibraryResizeCursor() }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("management-panes"))
                .updating(drag) { value, delta, _ in delta = value.translation.width }
                .onEnded { value in browser.resize(side, to: width(side, delta: value.translation.width)) })
    }
}

@Observable @MainActor
final class ManagementPanelState {
    var showingSuggestions = false
    let regular = ManagementPanelResults()
    let suggestions = ManagementPanelResults()
    var current: ManagementPanelResults { showingSuggestions ? suggestions : regular }
    var page = 1

    func clearPosition() {
        page = 1
        regular.anchor = nil
        regular.cursor = nil
        suggestions.anchor = nil
        suggestions.cursor = nil
    }
}

/// A keyboard cursor is provisional. Filtering never commits a group selection.
@Observable @MainActor
final class ManagementPanelResults {
    var query = "" { didSet { if query != oldValue { cursor = nil } } }
    var anchor: String?
    var cursor: String?

    func move(_ direction: SearchSuggestionSelection.Direction, among ids: [String]) -> Bool {
        guard !ids.isEmpty else { return false }
        let forward = direction == .next
        if let cursor, let index = ids.firstIndex(of: cursor) {
            self.cursor = ids[min(ids.count - 1, max(0, index + (forward ? 1 : -1)))]
        } else {
            cursor = forward ? ids.first : ids.last
        }
        anchor = cursor
        return true
    }

    func selection(in ids: [String]) -> String? {
        if let cursor, ids.contains(cursor) { return cursor }
        return ids.first
    }
}

struct ManagementPanelHeader: View {
    let browser: ManagementBrowserState
    let side: ManagementSide
    @Bindable var state: ManagementPanelState
    let localizer: AppLocalizer
    let title: L10nKey
    let tabs: (L10nKey, L10nKey)
    let counts: (Int, Int)
    let prompt: L10nKey
    let ids: [String]
    let onSubmit: (String) -> Void
    @State private var focus: UUID?

    var body: some View {
        ManagementPaneTabs(
            selection: $state.showingSuggestions,
            title: localizer.string(title),
            first: (false, localizer.string(tabs.0), counts.0),
            second: (true, localizer.string(tabs.1), counts.1)
        )
        ManagementPanelSearch(
            text: Bindable(state.current).query,
            placeholder: localizer.string(state.showingSuggestions ? .managementSearchSuggestions : prompt),
            side: side,
            focus: focus,
            onBegin: { browser.lastSide = side },
            onEnd: { focus = nil; state.current.cursor = nil },
            onMove: { state.current.move($0, among: ids) },
            onCommit: {
                if let id = state.current.selection(in: ids) { onSubmit(id) }
            },
            onExit: { browser.overlay = nil }
        )
        .id(state.showingSuggestions)
        .onChange(of: browser.overlay, initial: true) { _, overlay in
            guard overlay == side, browser.searchRequest == nil else { return }
            browser.lastSide = side
            focus = UUID()
        }
        .onChange(of: browser.searchRequest, initial: true) { _, request in
            guard let request, request.side == side else { return }
            if side == .right, request.showCandidates { state.showingSuggestions = false }
            focus = UUID()
            browser.searchRequest = nil
        }
    }
}

/// Reuse the app's field editor for marked text, arrow movement and Return.
/// Only the editor delegate commits a row. Clicking NSSearchField's clear
/// button must never select the first result or open a book.
private struct ManagementPanelSearch: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let side: ManagementSide
    let focus: UUID?
    let onBegin: () -> Void
    let onEnd: () -> Void
    let onMove: (SearchSuggestionSelection.Direction) -> Bool
    let onCommit: () -> Void
    let onExit: () -> Void

    private func input(_ field: NSSearchField?) -> NativeSearchField {
        NativeSearchField(text: $text, placeholder: placeholder, activeTokenRange: .constant(nil), isActive: true,
                          onEditingChanged: { _, editing in if editing { onBegin() } else { onEnd() } },
                          onCommit: onCommit, onMoveSuggestion: onMove, onDismissSuggestions: { [weak field] in
            if text.isEmpty {
                field?.window?.makeFirstResponder(nil)
                onExit()
            } else {
                field?.currentEditor()?.string = ""
                field?.stringValue = ""
                text = ""
            }
            return true
        })
    }

    func makeCoordinator() -> NativeSearchField.Coordinator { input(nil).makeCoordinator() }

    func makeNSView(context: Context) -> NativeToolbarSearchField.Field {
        let field = NativeToolbarSearchField.Field()
        _ = input(field).makeSearchField(coordinator: context.coordinator, using: field)
        field.action = nil
        field.controlSize = .regular
        field.cell?.controlSize = .regular
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.setAccessibilityIdentifier(side == .left ? "management-group-search" : "management-candidate-search")
        return field
    }

    func updateNSView(_ field: NativeToolbarSearchField.Field, context: Context) {
        context.coordinator.synchronize(field, parent: input(field))
        if field.request != focus {
            field.request = focus
            field.scheduleFocus()
        }
    }

    static func dismantleNSView(_ field: NativeToolbarSearchField.Field, coordinator: NativeSearchField.Coordinator) {
        field.request = nil
        NativeSearchField.dismantleNSView(field, coordinator: coordinator)
    }
}

func managementSearchToken(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
        .replacingOccurrences(of: #"[\p{P}\p{S}\s]+"#, with: "", options: .regularExpression)
}

func managementMatchesTitle(_ book: LibraryBook, mode: BookTitleDisplayMode, token: String) -> Bool {
    token.isEmpty || [book.title, book.titleJpn ?? "", BookTitleFormatter.displayTitle(for: book, mode: mode)]
        .contains { managementSearchToken($0).contains(token) }
}

extension ManagementBrowserState {
    func orderedGroups<Group>(
        _ groups: [Group], title: (Group) -> String, count: (Group) -> Int, recommendations: (Group) -> Int
    ) -> [Group] {
        let ordered: [Group]
        switch sort {
        case .original:
            ordered = descending ? Array(groups.reversed()) : groups
        case .name:
            ordered = groups.sorted {
                title($0).localizedStandardCompare(title($1)) == (descending ? .orderedDescending : .orderedAscending)
            }
        case .count:
            let counted = groups.map { ($0, count($0)) }
            ordered = counted.sorted { descending ? $0.1 > $1.1 : $0.1 < $1.1 }.map(\.0)
        }
        return pinRecommended ? ManagementRecommendationOrdering.prioritized(ordered, pendingCount: recommendations) : ordered
    }
}

struct ManagementGroupPanel<Rows: View, Suggestions: View>: View {
    let browser: ManagementBrowserState
    let state: ManagementPanelState
    let series: Bool
    let localizer: AppLocalizer
    let ids: [String]
    let total: Int
    let suggestionIDs: [String]
    let totalSuggestions: Int
    let selectedID: String?
    let onSelect: (String) -> Void
    let onSuggestion: (String) -> Void
    @ViewBuilder let row: (String) -> Rows
    @ViewBuilder let suggestions: () -> Suggestions

    var body: some View {
        ManagementColumn {
            ManagementPanelHeader(
                browser: browser, side: .left, state: state, localizer: localizer,
                title: series ? .collectionManagement : .versionManagement,
                tabs: (series ? .managementCollectionTab : .managementVersionTab, .managementNewRecommendationsTab),
                counts: (total, totalSuggestions), prompt: series ? .searchCollections : .searchVersionGroups,
                ids: state.showingSuggestions ? suggestionIDs : ids,
                onSubmit: { id in
                    if state.showingSuggestions { onSuggestion(id) }
                    else { choose(id) }
                }
            )
            if state.showingSuggestions {
                if suggestionIDs.isEmpty {
                    ManagementUnavailableView(
                        title: localizer.string(totalSuggestions == 0 ? .managementNoRecommendations : .managementNoResults),
                        systemImage: "sparkles", description: ""
                    )
                } else {
                    suggestions()
                }
            } else {
                if let selectedID, !ids.contains(selectedID) {
                    Button {
                        state.regular.query = ""
                        state.regular.anchor = selectedID
                    } label: {
                        Label(localizer.string(.managementLocateCurrent), systemImage: "scope")
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                }
                if ids.isEmpty {
                    ManagementUnavailableView(
                        title: localizer.string(total == 0 ? (series ? .selectCollection : .selectVersionGroup) : .managementNoResults),
                        systemImage: series ? "rectangle.stack" : "square.2.layers.3d",
                        description: total == 0 ? localizer.string(series ? .collectionManagementDescription : .versionManagementDescription) : ""
                    )
                } else {
                    groupRows
                }
            }
        }
    }

    private var groupRows: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(ids, id: \.self) { id in
                    Button { choose(id) } label: { row(id) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedID == id ? .isSelected : [])
                        .overlay { ManagementCursorMark(active: state.regular.cursor == id) }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: Bindable(state.regular).anchor)
        .onAppear { if state.regular.anchor == nil { state.regular.anchor = selectedID } }
        .onChange(of: selectedID) { _, id in
            if let id, ids.contains(id) { state.regular.anchor = id }
        }
    }

    private func choose(_ id: String) {
        state.regular.cursor = nil
        onSelect(id)
        browser.overlay = nil
    }
}

struct ManagementCursorMark: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    let active: Bool
    var body: some View {
        if active {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(accentColor, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }
}
