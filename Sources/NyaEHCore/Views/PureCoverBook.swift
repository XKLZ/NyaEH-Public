import SwiftUI

/// The thumbnail determines the size of both faces. The outer grid slot never turns.
struct PureCoverBook: View {
    let book: LibraryBook
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let metrics: BookCardMetrics
    var coverHeight: CGFloat?
    var cornerRadius: CGFloat = 4
    var accessibilityPrefix = "search.cover.book."
    var selection: BookCardSelection?
    var collectionFocus: FocusState<SearchCollectionPopoverFocus?>.Binding?
    var beforeGroupNavigation: (() -> Void)?
    let action: (LibraryBook) -> Void

    @Environment(\.bookCardCatalog) private var catalog
    @Environment(\.bookCardFields) private var fields
    @Environment(\.bookCardsShowUserHidden) private var showsUserHidden
    @Environment(\.bookCardAggregatesVersions) private var aggregatesVersions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(FocusAppearanceManager.self) private var focusAppearance: FocusAppearanceManager?
    @State private var artworkSize = CGSize.zero
    @State private var showsInfo = false
    @State private var settledOnBack = false
    @State private var hovered = false
    @State private var deckRequest = 0
    @State private var deckPresented = false
    @FocusState private var deckFocus: BookCardControl?
    @AccessibilityFocusState private var assistiveFocus: SearchCollectionPopoverFocus?
    @FocusState private var localFocus: SearchCollectionPopoverFocus?

    private var turning: Bool { showsInfo != settledOnBack }
    private var focus: FocusState<SearchCollectionPopoverFocus?>.Binding { collectionFocus ?? $localFocus }
    private var flipLabel: String { localizer.string(settledOnBack ? .showCoverFront : .showCoverInfo) }

    var body: some View {
        let current = catalog?.bookForCard(book) ?? book
        let title = BookTitleFormatter.displayTitle(for: current, mode: titleDisplayMode)
        let height = coverHeight ?? metrics.coverHeight
        let alternatives = (showsInfo || settledOnBack) && aggregatesVersions
            ? catalog?.cardVersionAlternatives(to: current, showsUserHidden: showsUserHidden) ?? [] : []
        let stack = BookCardEditionStack(current: current, visibleAlternatives: alternatives, aggregatesVersions: aggregatesVersions)
        let hasDeck = stack.depth > 1 && !fields.isDisjoint(with: .metadata)
        let fitted = BookCardMetrics(width: Int(artworkSize.width), appearance: metrics.appearance)
        let outline = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let angle: Double = showsInfo ? 180 : 0
        let revealsControls = shouldRevealControls(for: current)
        let face = Button { if !turning { action(current) } } label: {
            BookCoverThumbnail(book: current, width: metrics.cardWidth, height: height,
                               cornerRadius: cornerRadius, fitsEntireImage: true, showsFitBackground: false, reservesCanvas: false)
                .clipShape(outline)
                .modifier(CoverRotation(angle: angle, back: false))
                .accessibilityHidden(showsInfo)
                .overlay {
                    Color.clear.overlay {
                        if showsInfo || settledOnBack {
                            PureCoverInformation(book: current, title: title, titleDisplayMode: titleDisplayMode, stack: stack,
                                                 metrics: fitted, localizer: localizer,
                                                 showsEditionStack: hasDeck, deckPresented: deckPresented)
                        }
                    }
                    .clipShape(outline)
                    .modifier(CoverRotation(angle: angle, back: true))
                }
                .contentShape(outline)
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit)
        .focused(focus, equals: .member(current.id))
        .onKeyPress(.tab, phases: .down) { press in
            guard collectionFocus == nil, press.modifiers.isEmpty else { return .ignored }
            focus.wrappedValue = .flip(current.id)
            return .handled
        }
        .onKeyPress(.return) { if !turning { action(current) }; return .handled }
        .onKeyPress(.space) { flip(); return .handled }
        .onKeyPress("v") {
            guard hasDeck, settledOnBack, !turning else { return .ignored }
            deckRequest += 1
            return .handled
        }
        .help(title)
        .accessibilityFocused($assistiveFocus, equals: .member(current.id))
        .accessibilityLabel(title, isEnabled: !settledOnBack)
        .accessibilityIdentifier(accessibilityPrefix + current.id)
        .accessibilityAction(named: Text(flipLabel)) { flip() }

        Group {
            if let selection {
                face.searchBatchSelection(isSelected: selection.isSelected, localizer: localizer,
                                          commandClickOnly: true, onToggle: selection.toggle)
            } else {
                face
            }
        }
        .overlay {
            cornerButtons(current, reveal: revealsControls)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .clipShape(outline)
                .modifier(CoverRotation(angle: angle, back: settledOnBack))
                .allowsHitTesting(!turning)
                .accessibilityHidden(turning || !revealsControls)
        }
        .modifier(PureCoverHover(tilts: !turning, hoverChanged: { hovered = $0 }) {
            if settledOnBack && !turning && hasDeck && fitted.contentWidth > 0 {
                BookCardMetadataStack(stack: stack, fields: fields, metrics: fitted, titleDisplayMode: titleDisplayMode,
                                      localizer: localizer, focus: $deckFocus, collectionFocus: focus, openRequest: deckRequest,
                                      drawsLabel: false, presentationChanged: { deckPresented = $0 })
                    .id(current.id)
                    .accessibilityIdentifier("cover.versions." + current.id)
                    .padding(.bottom, fitted.bottomInset)
                    .preference(key: CoverDeckMembers.self, value: [current.id])
            }
        })
        .onGeometryChange(for: CGSize.self) { $0.size } action: { artworkSize = $0 }
        .contextMenu {
            BookCardMenu(book: current, titleDisplayMode: titleDisplayMode, localizer: localizer,
                         selection: selection, beforeNavigation: beforeGroupNavigation, showDetail: action)
        }
        .frame(width: metrics.cardWidth, height: height)
    }

    private func shouldRevealControls(for current: LibraryBook) -> Bool {
        if hovered { return true }
        guard let focusAppearance else { return false }
        let settings = focusAppearance.accessibilitySettings
        if settings.requiresPersistentFocusEffect && assistiveFocus?.memberID == current.id { return true }
        return focus.wrappedValue?.memberID == current.id && focusAppearance.state.revealsFocusedControls(accessibility: settings)
    }

    private func cornerButtons(_ current: LibraryBook, reveal: Bool) -> some View {
        return HStack(alignment: .top, spacing: 0) {
            Button(action: flip) {
                Image(systemName: "arrow.2.squarepath")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 27, height: 26)
                    .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: cornerRadius, bottomTrailingRadius: 10))
            }
            .buttonStyle(.plain)
            .focusable(true, interactions: .edit)
            .focused(focus, equals: .flip(current.id))
            .accessibilityFocused($assistiveFocus, equals: .flip(current.id))
            .onKeyPress(keys: [.return, .space]) { _ in flip(); return .handled }
            .help(flipLabel)
            .accessibilityLabel(flipLabel)
            .accessibilityIdentifier("search.cover.flip." + current.id)
            .opacity(reveal ? 1 : 0)
            .allowsHitTesting(reveal)
            .accessibilityHidden(!reveal)
            Spacer(minLength: 0)
            BookCardFavoriteButton(book: current, localizer: localizer, outerCornerRadius: cornerRadius)
                .focusable(true, interactions: .edit)
                .focused(focus, equals: .favorite(current.id))
                .accessibilityFocused($assistiveFocus, equals: .favorite(current.id))
                .onKeyPress(keys: [.return, .space]) { _ in
                    if !turning { catalog?.setCardMarked(!current.mark, book: current) }
                    return .handled
                }
                .accessibilityIdentifier("search.cover.favorite." + current.id)
                .opacity(reveal ? 1 : 0)
                .allowsHitTesting(reveal)
                .accessibilityHidden(!reveal)
                .overlay {
                    if current.mark && !reveal {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.red)
                            .shadow(color: .black.opacity(0.25), radius: 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    private func flip() {
        guard !turning else { return }
        let target = !showsInfo
        if reduceMotion {
            showsInfo = target
            settledOnBack = target
        } else {
            withAnimation(.easeInOut(duration: 0.3), completionCriteria: .removed) {
                showsInfo = target
            } completion: {
                settledOnBack = target
            }
        }
    }
}

/// The outgoing controls use the same full-size rotation plane as the artwork.
private struct CoverRotation: ViewModifier, Animatable {
    nonisolated var angle: Double
    let back: Bool

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(back ? angle - 180 : angle), axis: (x: 0, y: 1, z: 0))
            .opacity((angle >= 90) == back ? 1 : 0)
    }
}

private struct PureCoverInformation: View {
    let book: LibraryBook
    let title: String
    let titleDisplayMode: BookTitleDisplayMode
    let stack: BookCardEditionStack
    let metrics: BookCardMetrics
    let localizer: AppLocalizer
    let showsEditionStack: Bool
    let deckPresented: Bool

    @Environment(\.bookCardFields) private var fields
    @Environment(\.bookCardCatalog) private var catalog

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                if fields.contains(.rating), let best = stack.highestRating, let rating = best.rating {
                    BookCardRating(rating: rating, localizer: localizer,
                                   sourceTitle: stack.depth > 1 ? stack.versionDescription(at: stack.index(for: best.id), titleDisplayMode: titleDisplayMode) : nil)
                }
            }
            .padding(.horizontal, 27)
            .frame(height: 26)
            ViewThatFits(in: .vertical) {
                summary.fixedSize(horizontal: false, vertical: true)
                ScrollView { summary }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, metrics.contentInset)
            if !fields.isDisjoint(with: .metadata) {
                BookCardMetadataStackLabel(metadata: .init(book: book), depth: showsEditionStack ? stack.depth : 1,
                                           fields: fields, localizer: localizer, metrics: metrics)
                    .frame(height: metrics.metadataHeight)
                    .opacity(deckPresented ? 0 : 1)
                    .accessibilityHidden(showsEditionStack)
                    .padding(.horizontal, metrics.contentInset)
                    .padding(.bottom, metrics.bottomInset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .accessibilityElement(children: .combine)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout.weight(.semibold))
            if !fields.isDisjoint(with: .reading) {
                BookCardReadingRow(reading: .init(state: catalog?.readingState(for: book), openCount: book.readCount),
                                   fields: fields, localizer: localizer)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CoverDeckMembers: PreferenceKey {
    static let defaultValue: Set<LibraryBook.ID> = []
    static func reduce(value: inout Set<LibraryBook.ID>, nextValue: () -> Set<LibraryBook.ID>) {
        value.formUnion(nextValue())
    }
}

private struct PureCoverHover<Controls: View>: ViewModifier {
    var tilts = true
    var hoverChanged: ((Bool) -> Void)?
    @ViewBuilder var stationaryControls: () -> Controls
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.searchScrollActivity) private var scrollActivity
    @State private var size = CGSize.zero
    @State private var pointer: CGPoint?
    @State private var gate = SearchScrollHoverGate()

    func body(content: Content) -> some View {
        let active = tilts && !reduceMotion && pointer != nil
        let x = active ? min(1, max(-1, (pointer?.x ?? 0) * 2 / max(1, size.width) - 1)) : 0
        let y = active ? min(1, max(-1, (pointer?.y ?? 0) * 2 / max(1, size.height) - 1)) : 0
        ZStack {
            content
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13)) { surface in
                    surface
                        .rotation3DEffect(.degrees(3 * min(1, hypot(x, y))),
                                          axis: (x: -y, y: x == 0 && y == 0 ? 1 : x, z: 0), perspective: 0.35)
                        .offset(y: active ? -2 : 0)
                }
        }
        .overlay(alignment: .bottom, content: stationaryControls)
        .contentShape(Rectangle())
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                if gate.pointerBecameActive(at: location, isScrolling: scrollActivity.isScrolling) {
                    if pointer == nil { hoverChanged?(true) }
                    if !reduceMotion || pointer == nil { pointer = location }
                }
            case .ended:
                gate.pointerEnded()
                endHover()
            }
        }
        .onChange(of: scrollActivity.isScrolling) { _, scrolling in
            gate.scrollActivityChanged(isScrolling: scrolling)
            if scrolling { endHover() }
        }
    }

    private func endHover() {
        if pointer != nil { pointer = nil; hoverChanged?(false) }
    }
}

struct SearchSeriesCover: View {
    let collection: BookCollectionDisplayItem
    let metrics: BookCardMetrics

    var body: some View {
        if let first = collection.representativeBook {
            BookCoverThumbnail(book: first, width: metrics.cardWidth, height: metrics.coverHeight,
                               cornerRadius: 4, fitsEntireImage: true, showsFitBackground: false, reservesCanvas: false)
                .background {
                    let layers = min(2, collection.books.count - 1)
                    ForEach((0..<layers).reversed(), id: \.self) { index in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(.background)
                            .strokeBorder(.secondary.opacity(0.45))
                            .offset(x: CGFloat(index + 1) * 3, y: -CGFloat(index + 1) * 3)
                    }
                }
                .modifier(PureCoverHover { EmptyView() })
                .frame(width: metrics.cardWidth, height: metrics.coverHeight)
                .contentShape(Rectangle())
        }
    }
}
